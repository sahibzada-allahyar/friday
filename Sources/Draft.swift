import AppKit

/// The revision path only sends intended text after an explicit request.
/// Revisions never apply to an unrelated editor or to text the user changed.
struct Draft {
    let pid: pid_t
    let original: String
    let target: KeyboardTarget
    // Retain the verified control and the actual prefix sent so far.
    // A shorter matching prefix can also result from a user deletion.
    var editor: AX.Editor? = nil
    var sentPrefix: String? = nil
    var retainedSuffix = ""
    // Until the first chunk is posted, the selection still contains the old text.
    var pendingSelection: (text: String, cursor: EditCursor)?
    mutating func posted(_ chunk: String) {
        pendingSelection = nil
        sentPrefix?.append(chunk)
    }
    var inFlight: Bool { sentPrefix != nil }
    var delivered: String { pendingSelection?.text ?? sentPrefix.map { $0 + retainedSuffix } ?? original }
    var insertion: EditCursor? {
        if let pendingSelection { return pendingSelection.cursor }
        let before = sentPrefix ?? original
        guard original.hasPrefix(before), original.hasSuffix(retainedSuffix),
              before.count + retainedSuffix.count <= original.count else { return nil }
        return EditCursor(delivered, selection: NSRange(location: before.utf16.count, length: 0))
    }
    var role: String = kAXTextAreaRole
    var localFormatting = false

    // A correction can restore the existing text before the first key.
    // The selected old range is still ours only while its receipt matches.
    @MainActor func completed(in visible: String, at cursor: EditCursor,
                              restore: (NSRange) async throws -> EditCursor) async throws -> Draft {
        guard visible == delivered, insertion == cursor else {
            throw Problem("The draft or selection changed. Check the editor before continuing.")
        }
        if !cursor.isAtEnd(of: visible) {
            let end = try await restore(NSRange(location: visible.utf16.count, length: 0))
            try Task.checkCancellation()
            guard end.isAtEnd(of: visible) else { throw Problem("Could not verify the revised draft.") }
        }
        return Draft(pid: pid, original: visible, target: target, editor: editor, role: role,
                     localFormatting: localFormatting)
    }

    private static func focused(_ pid: pid_t, matching target: KeyboardTarget, role: String = kAXTextAreaRole) -> AXUIElement? {
        guard AX.textRole(role), target.permits(KeyboardTarget.read(pid)), let field = target.field,
              AX.value(field, kAXRoleAttribute) as? String == role,
              AX.value(field, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole
        else { return nil }
        return field
    }
    // A delayed shortcut may leave the previous range visible. A new
    // caret or partial selection is never permission to select over it.
    struct Selection {
        let pid: pid_t
        let editor: AX.Editor
        let before: EditCursor
        let usesRangeSetter: Bool
        var page: WebDocument? = nil
        enum State { case unchanged, unavailable, confirmed }

        static func usesRangeSetter(writable: Bool, preferShortcut: Bool, verifiedWeb: Bool) -> Bool {
            writable && !(preferShortcut && verifiedWeb)
        }

        func state(_ cursor: EditCursor?) throws -> State {
            guard let cursor else { return .unavailable }
            if cursor.covers(before.content) { return .confirmed }
            guard cursor.identical(to: before) else {
                throw Problem("Text or selection changed during Select All. Stopped.")
            }
            return .unchanged
        }

        func require(_ cursor: EditCursor?) throws {
            guard try state(cursor) == .confirmed else {
                throw Problem("Could not verify Select All. No further keys sent.")
            }
        }

        func verifyPage() throws {
            guard let page else { return }
            guard WebDocument.read(editor.keyboard, pid: pid) == page else {
                throw Problem("The web editor changed. No further keys sent.")
            }
        }

        func verifyBeforeDispatch() throws {
            try verifyPage()
            guard let field = editor.keyboard.field,
                  try editor.verifiedCursor(field, pid: pid).identical(to: before) else {
                throw Problem("Text or selection changed. No selection sent.")
            }
            try editor.keyboard.verifyEditor(KeyboardTarget.read(pid))
        }

        // An Accessibility reply can time out after the app received the
        // write. Wait for the normal exact selection receipt in that case.
        @concurrent static func setOnce(authorize: @MainActor () throws -> Void,
                                        write: () -> AXError) async throws {
            try await authorize()
            try Task.checkCancellation()
            let status = write()
            try Task.checkCancellation()
            guard status == .success || status == .cannotComplete || status == .failure else {
                throw Problem("Could not confirm Select All. Check the selection.")
            }
        }

        @concurrent func apply(on drive: Drive, deadline: Double?) async throws {
            var range = CFRange(location: 0, length: before.content.utf16.count)
            guard let field = editor.keyboard.field, let value = AXValueCreate(.cfRange, &range),
                  AXUIElementSetMessagingTimeout(field, 0.08) == .success else {
                throw Problem("Could not prepare Select All. No selection sent.")
            }
            try verifyBeforeDispatch()
            try await Self.setOnce(authorize: {
                try drive.check()
                guard drive.activePID == pid, deadline.map({ clockMS() < $0 }) != false else {
                    throw Problem("Selection target changed. No selection sent.")
                }
                try drive.checkInputDispatch()
                drive.recordSelectionDispatch()
            }, write: {
                AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, value)
            })
        }
        func check() throws -> State {
            let target = editor.keyboard
            guard let field = target.field,
                  try editor.matches(AX.Editor.read(target, named: editor.named, pid: pid)) else {
                throw Problem("The editor changed during Select All. No further keys sent.")
            }
            try target.verifyEditor(KeyboardTarget.read(pid))
            let result = try state(AX.Editor.cursor(field, verifying: editor))
            // Only the complete selection can authorize a dependent key.
            // Check it again across a live window and document read.
            if result == .confirmed { try require(editor.verifiedCursor(field, pid: pid)) }
            if page != nil {
                try verifyPage()
                try target.verifyEditor(KeyboardTarget.read(pid))
            }
            return result
        }
    }

    // A web editor can advertise a writable AX range while ignoring writes
    // to its DOM selection. Use one shortcut when the focused web editor is
    // bound to the current local instruction or the model's original view.
    static func selectedEditor(_ pid: pid_t, matching target: KeyboardTarget, named: AX.PointerTarget?,
                               preferWebShortcut: Bool = false, expectedPage: WebDocument? = nil) throws -> Selection? {
        guard let field = target.field else { return nil }
        guard let role = AX.value(field, kAXRoleAttribute) as? String else {
            throw Problem("Could not identify the focused control. No keys sent.")
        }
        guard AX.textRole(role) else { return nil }
        let editor = try AX.Editor.read(target, named: named, pid: pid)
        guard editor.role == role else { throw Problem("The editor changed. No keys sent.") }
        var writable: DarwinBoolean = false
        let status = AXUIElementIsAttributeSettable(field, kAXSelectedTextRangeAttribute as CFString, &writable)
        guard status == .success || status == .attributeUnsupported else {
            throw Problem("Could not check selection support. No keys sent.")
        }
        var page: WebDocument?
        var verifiedWeb = false
        if (preferWebShortcut || expectedPage != nil), let window = target.window {
            let scope = WebDocument.scope(from: field, in: window, pid: pid)
            page = scope.document
            verifiedWeb = page != nil || (scope.inWeb && target.document.identified && expectedPage == nil)
        }
        guard expectedPage.map({ page == $0 }) != false else {
            throw Problem("The web editor changed. No selection sent.")
        }
        let cursor = try editor.verifiedCursor(field, pid: pid)
        return Selection(pid: pid, editor: editor, before: cursor,
            usesRangeSetter: Selection.usesRangeSetter(writable: status == .success && writable.boolValue,
                                                       preferShortcut: preferWebShortcut, verifiedWeb: verifiedWeb),
            page: page)
    }
    /// Predict an exact, bounded field edit only when the editor exposes its selection.
    /// Keep the prediction in memory until we can read back the result. Never retype on timeout.
    static func expectation(pid: pid_t, target: KeyboardTarget, role: String, text: String) throws -> (draft: Draft, cursor: EditCursor)? {
        guard AX.textRole(role) else { return nil }
        guard let editor = focused(pid, matching: target, role: role) else {
            throw Problem("Focus or document changed before typing.")
        }
        guard let cursor = try AX.Editor.cursor(editor) else { return nil }
        let result = cursor.replacing(with: text)
        guard result.utf8.count <= 5000 else { return nil }
        return (Draft(pid: pid, original: result, target: target, role: role), cursor)
    }

    func content() -> String? {
        guard let current = Self.focused(pid, matching: target, role: role),
            let s = AX.value(current, kAXValueAttribute) as? String, s.utf8.count <= 5000
        else { return nil }
        return s
    }
    // Read and verify AX state away from the bar. Keep this in the same
    // cancellable task, including while checking the last point of dispatch.
    @concurrent func select(_ body: NSRange, in visible: String, expecting: EditCursor,
                            on drive: Drive) async throws -> EditCursor {
        try await drive.waitForStopDecision()
        guard let editor = target.field, let current = content(),
              current.utf8.elementsEqual(visible.utf8), let cursor = EditCursor(current, selection: body) else {
            throw Problem("The draft or focus changed. Check the editor before continuing.")
        }
        try Task.checkCancellation()
        guard let original = self.editor, try AX.Editor.cursor(editor) == expecting,
              try original.matches(AX.Editor.read(target, named: original.named, pid: pid)) else {
            throw Problem("Draft selection changed. Check the editor before continuing.")
        }
        // A window can change while the editor supplies its metadata.
        try target.verifyEditor(KeyboardTarget.read(pid))
        guard try original.verifiedCursor(editor, pid: pid) == expecting else {
            throw Problem("Draft selection changed. Check the editor before continuing.")
        }
        var range = CFRange(location: body.location, length: body.length)
        guard let selection = AXValueCreate(.cfRange, &range) else { throw Problem("Invalid draft selection.") }
        try await MainActor.run {
            try drive.check()
            guard drive.activePID == pid else { throw Problem("The draft target changed.") }
            try drive.checkInputDispatch()
            drive.recordSelectionDispatch()
        }
        try Task.checkCancellation()
        guard AXUIElementSetAttributeValue(editor, kAXSelectedTextRangeAttribute as CFString, selection)
                == .success,
            let result = AX.value(editor, kAXSelectedTextRangeAttribute),
            CFGetTypeID(result) == AXValueGetTypeID()
        else { throw Problem("The editor did not allow a selection.") }
        var actual = CFRange()
        guard AXValueGetValue(result as! AXValue, .cfRange, &actual),
            actual.location == range.location, actual.length == range.length,
            try AX.Editor.cursor(editor) == cursor, target.permits(KeyboardTarget.read(pid))
        else { throw Problem("Selection changed. Stopped.") }
        try Task.checkCancellation()
        return cursor
    }
}
