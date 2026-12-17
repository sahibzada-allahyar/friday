import Carbon
import Cocoa

/// A bounded text selection in screen coordinates. Nothing here creates a mouse event.
/// Query full composed characters and verify both insertion edges with the receiver.
struct TextGesture: Equatable {
    enum Failure: Error { case changed, unconfirmed }
    enum Access { case enabled, focusedEditable }
    struct Edge: Equatable {
        let offset: Int
        let glyph, before, after: CGRect
        let neighbors: [CGRect]
    }
    let start: Edge
    let end: Edge?
    let scope: CGRect
    let access: Access
    private let bytes: [UInt8]
    let current, desired: NSRange

    init?(text: String, selection: NSRange, scope: CGRect, from a: CGPoint, to b: CGPoint?,
          access: Access = .enabled, character: (CGPoint) -> NSRange?, bounds: (NSRange) -> CGRect?) {
        func finite(_ rect: CGRect) -> Bool {
            [rect.minX, rect.maxX, rect.minY, rect.maxY].allSatisfy(\.isFinite)
                && rect.size.width >= 0 && rect.size.height > 0 && !rect.isInfinite
        }
        guard !text.isEmpty, text.utf8.count <= 5000, checkedSelection(selection, in: text) != nil,
              finite(scope), !scope.isEmpty else { return nil }
        func edge(_ p: CGPoint) -> Edge? {
            guard p.x.isFinite, p.y.isFinite, scope.contains(p),
                let r = character(p), let indices = checkedSelection(r, in: text), text[indices].count == 1,
                let glyph = bounds(r), finite(glyph), glyph.width > 2,
                scope.contains(glyph), glyph.contains(p),
                let before = bounds(NSRange(location: r.location, length: 0)),
                let after = bounds(NSRange(location: NSMaxRange(r), length: 0)) else { return nil }
            func row(_ x: CGRect, _ y: CGRect) -> Bool {
                abs(x.minY - y.minY) <= 1 && abs(x.maxY - y.maxY) <= 1
            }
            func aligns(_ caret: CGRect, with x: CGFloat) -> Bool {
                finite(caret) && caret.width <= 2 && abs(caret.midX - x) <= 1
                    && abs(caret.height - glyph.height) <= 1
            }
            let forward = aligns(before, with: glyph.minX) && aligns(after, with: glyph.maxX)
            guard row(before, after), forward ||
                (aligns(after, with: glyph.minX) && aligns(before, with: glyph.maxX)) else { return nil }
            var neighbors = [CGRect]()
            if !row(before, glyph) || !row(after, glyph) || access == .focusedEditable {
                // A zero-length range can have a different vertical reference.
                // Establish the line independently from three full characters.
                // Require both neighbors to touch the intended character, in
                // the same order as the caret stops. Never adjust coordinates.
                guard indices.lowerBound != text.startIndex, indices.upperBound != text.endIndex,
                      character(CGPoint(x: glyph.midX, y: glyph.midY)) == r else { return nil }
                let prior = text.index(before: indices.lowerBound)..<indices.lowerBound
                let next = indices.upperBound..<text.index(after: indices.upperBound)
                for (range, left) in [(prior, forward), (next, !forward)] {
                    let adjacent = NSRange(range, in: text)
                    guard !text[range].contains(where: { $0.isNewline || $0 == "\t" }),
                        let cell = bounds(adjacent), finite(cell), cell.width > 2, scope.contains(cell),
                        row(cell, glyph), (left ? cell.midX < glyph.minX : cell.midX > glyph.maxX),
                        abs(left ? cell.maxX - glyph.minX : glyph.maxX - cell.minX) <= 1,
                        character(CGPoint(x: cell.midX, y: cell.midY)) == adjacent else { return nil }
                    neighbors.append(cell)
                }
            }
            let d1 = abs(before.midX - p.x), d2 = abs(after.midX - p.x)
            // A caret can be a one-point wide rectangle with its origin at the
            // insertion index. Its midpoint can bias an otherwise tied hit.
            // Require the character cell and the caret geometry to agree.
            guard abs(d1 - d2) > 1, abs(p.x - glyph.midX) > 0.5,
                  (p.x < glyph.midX) == (p.x < (before.midX + after.midX) / 2) else { return nil }
            return Edge(offset: d1 < d2 ? r.location : NSMaxRange(r), glyph: glyph, before: before, after: after, neighbors: neighbors)
        }
        guard let start = edge(a) else { return nil }
        self.start = start
        if let b {
            guard let stop = edge(b), start.offset != stop.offset else { return nil }
            end = stop
            desired = NSRange(location: min(start.offset, stop.offset), length: abs(stop.offset - start.offset))
        } else {
            end = nil
            desired = NSRange(location: start.offset, length: 0)
        }
        guard checkedSelection(desired, in: text) != nil else { return nil }
        self.scope = scope
        self.access = access
        bytes = Array(text.utf8)
        current = selection
    }

    /// Only a caret may precede a selection drag. Dragging highlighted text
    /// may mean moving it. A successful write alone cannot confirm a result.
    func apply(read: () throws -> TextGesture, authorize: () async throws -> Void,
               set: (NSRange) -> Bool) async throws {
        try Task.checkCancellation()
        guard current.length == 0, current != desired, try read() == self else { throw Failure.changed }
        try await authorize()
        try Task.checkCancellation()
        guard set(desired) else { throw Failure.unconfirmed }
        try Task.checkCancellation()
        guard let after = try? read(), confirms(after) else { throw Failure.unconfirmed }
    }
    func confirms(_ after: Self) -> Bool {
        after.bytes == bytes && after.scope == scope && after.access == access &&
            after.start == start && after.end == end && after.current == desired
    }
    func matches(_ cursor: EditCursor?) -> Bool {
        cursor?.matches(bytes: bytes, range: desired) == true
    }
}

enum SelectionValues {
    static func range(_ value: CFTypeRef?) -> NSRange? {
        var r = CFRange()
        guard let value, CFGetTypeID(value) == AXValueGetTypeID(),
            AXValueGetType(value as! AXValue) == .cfRange,
            AXValueGetValue(value as! AXValue, .cfRange, &r), r.location >= 0, r.length >= 0,
            r.length <= Int.max - r.location else { return nil }
        return NSRange(location: r.location, length: r.length)
    }
    static func value(_ range: NSRange) -> AXValue? {
        var r = CFRange(location: range.location, length: range.length)
        return AXValueCreate(.cfRange, &r)
    }

    static func decode(_ raw: CFArray?, scope: CGRect, from a: CGPoint, to b: CGPoint?,
                       access: TextGesture.Access = .enabled, query: (String, AXValue) -> CFTypeRef?) -> TextGesture? {
        guard let list = raw as? [AnyObject], list.count == 3,
            let text = list[0] as? String, let selection = range(list[1]) else { return nil }
        if let selections = list[2] as? [AnyObject] {
            guard selections.count == 1, range(selections[0]) == selection else { return nil }
        } else {
            // Accept only an explicit signal that multi-selection isn't supported.
            guard access == .enabled else { return nil }
            var code: AXError = .success
            guard CFGetTypeID(list[2]) == AXValueGetTypeID(),
                  AXValueGetType(list[2] as! AXValue) == .axError,
                  AXValueGetValue(list[2] as! AXValue, .axError, &code),
                  code == .attributeUnsupported else { return nil }
        }
        return TextGesture(text: text, selection: selection, scope: scope, from: a, to: b, access: access, character: { p in
            var input = p
            guard let argument = AXValueCreate(.cgPoint, &input) else { return nil }
            return range(query(kAXRangeForPositionParameterizedAttribute, argument))
        }, bounds: { r in
            var rect = CGRect.zero
            guard let argument = value(r), let raw = query(kAXBoundsForRangeParameterizedAttribute, argument),
                CFGetTypeID(raw) == AXValueGetTypeID(), AXValueGetType(raw as! AXValue) == .cgRect,
                AXValueGetValue(raw as! AXValue, .cgRect, &rect) else { return nil }
            return rect
        })
    }
}

/// A separate, reviewed text selection operation. No mouse event, no retries.
/// Create before review and discard on cancellation. Keep document text local.
private struct SelectionBridge {
    let pid: pid_t
    let target: AX.PointerTarget
    let keyboard: KeyboardTarget
    let from: CGPoint
    let to: CGPoint?
    let scope, display: CGRect
    let protectedPID: pid_t?
    let protectedWindow: CGWindowID?
    let protectedRect, displayBounds: CGRect?
    let id: Int
    let app: NSRunningApplication
    private var points: [CGPoint] { [from] + (to.map { [$0] } ?? []) }

    @MainActor
    private static func display(_ drive: Drive, window: CGRect) -> CGRect? {
        let protected = drive.protectedRect
        if protected != nil || drive.protectedWindow != nil || drive.protectedPID != nil {
            guard protected != nil, let id = drive.protectedWindow, id > 0,
                  drive.protectedPID == drive.activePID else { return nil }
        }
        return TextSelection.display(for: window, selected: drive.displayBounds, protected: protected,
                                     screens: NSScreen.screens.map(screenRect), main: CGDisplayBounds(CGMainDisplayID()))
    }

    @MainActor
    init(_ drive: Drive, target: AX.PointerTarget, from: CGPoint, to: CGPoint?, matching expected: KeyboardTarget?) async throws {
        let pid = drive.activePID
        try drive.check(from)
        if let to { try drive.check(to) }
        guard target.textEntry, let frame = target.windowBounds, let display = Self.display(drive, window: frame),
            let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { throw TextGesture.Failure.changed }
        self.pid = pid
        self.app = app
        self.from = from
        self.to = to
        self.target = target
        self.display = display
        protectedPID = drive.protectedPID
        protectedWindow = drive.protectedWindow
        protectedRect = drive.protectedRect
        displayBounds = drive.displayBounds
        id = WindowPointer.number(at: from)
        scope = frame.intersection(target.bounds).intersection(display).intersection(drive.protectedRect ?? display)
        keyboard = try await drive.focus(matching: expected)
        try check(drive)
    }

    @MainActor
    func check(_ drive: Drive) throws {
        try Task.checkCancellation()
        guard !app.isTerminated, app.processIdentifier == pid, drive.activePID == pid,
            !drive.possibleStop(), !IsSecureEventInputEnabled(), !keyboard.secure,
            drive.protectedPID == protectedPID, drive.protectedWindow == protectedWindow,
            drive.protectedRect == protectedRect, drive.displayBounds == displayBounds,
            CGPreflightScreenCaptureAccess(), let field = keyboard.field, CFEqual(field, target.element),
            let window = keyboard.window, CFEqual(window, target.window),
            let frame = target.windowBounds, Self.display(drive, window: frame) == display,
            frame.intersection(target.bounds).intersection(display).intersection(drive.protectedRect ?? display) == scope,
            !scope.isEmpty, let wid = CGWindowID(exactly: id), wid > 0,
            drive.protectedWindow == nil || drive.protectedWindow == wid,
            WindowPointer.owns(id, pid: pid, frame: frame) else { throw TextGesture.Failure.changed }
        for p in points {
            try drive.check(p)
            guard scope.contains(p), WindowPointer.number(at: p) == id else { throw TextGesture.Failure.changed }
        }
    }

    enum Refusal: Error { case writability, capabilities, unavailable, geometry, selectedText }

    // Caller runs AX I/O off the main actor and forwards cancellation.
    func read() throws -> TextGesture {
        let changed = TextGesture.Failure.changed
        let deadline = clockMS() + 240
        try Task.checkCancellation()
        let field = target.element
        let current = KeyboardTarget.read(pid)
        func writable(_ name: String) -> Bool {
            var allowed: DarwinBoolean = false
            return AXUIElementIsAttributeSettable(field, name as CFString, &allowed) == .success && allowed.boolValue
        }
        var actions: CFArray?
        guard keyboard.permits(current), target.textEntry, target.subrole != kAXSecureTextFieldSubrole,
            AXUIElementCopyActionNames(field, &actions) == .success,
            let names = actions as? [String], !names.contains(kAXPressAction), AX.acceptsText(field),
            AX.value(target.window, kAXModalAttribute) as? Bool == false,
            let focused = AX.value(field, kAXFocusedAttribute), CFGetTypeID(focused) == CFBooleanGetTypeID(),
            focused as? Bool == true else { throw changed }
        guard writable(kAXValueAttribute), writable(kAXSelectedTextRangeAttribute) else { throw Refusal.writability }
        var enabled: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(field, kAXEnabledAttribute as CFString, &enabled)
        let access: TextGesture.Access
        if status == .attributeUnsupported && enabled == nil {
            // Some editable text areas explicitly omit this attribute. Require
            // independent agreement on the capability list, focus, writability
            // and each neighboring character. Errors never imply eligibility.
            var available: CFArray?
            guard AXUIElementCopyAttributeNames(field, &available) == .success,
                let list = available as? [String], !list.contains(kAXEnabledAttribute),
                [kAXValueAttribute, kAXFocusedAttribute, kAXSelectedTextRangeAttribute,
                 kAXSelectedTextAttribute, kAXSelectedTextRangesAttribute].allSatisfy(list.contains) else { throw Refusal.capabilities }
            access = .focusedEditable
        } else {
            guard status == .success, let enabled, CFGetTypeID(enabled) == CFBooleanGetTypeID(),
                  enabled as? Bool == true else { throw changed }
            access = .enabled
        }
        for p in points {
            try Task.checkCancellation()
            guard target.matches(try AX.pointerTarget(at: p, pid: pid)) else { throw changed }
        }
        var values: CFArray?
        let attributes = [kAXValueAttribute, kAXSelectedTextRangeAttribute, kAXSelectedTextRangesAttribute] as CFArray
        guard !Task.isCancelled, clockMS() < deadline,
            AXUIElementCopyMultipleAttributeValues(field, attributes, [], &values) == .success else { throw Refusal.unavailable }
        let sample = SelectionValues.decode(values, scope: scope, from: from, to: to, access: access) { name, argument in
            var result: CFTypeRef?
            guard !Task.isCancelled, clockMS() < deadline,
                AXUIElementCopyParameterizedAttributeValue(field, name as CFString, argument, &result) == .success
            else { return nil }
            return result
        }
        guard let sample, !Task.isCancelled, clockMS() < deadline else { throw Refusal.geometry }
        if sample.current.length > 0 {
            guard let list = values as? [AnyObject], let text = list.first as? String,
                let range = Range(sample.current, in: text),
                let selected = AX.value(field, kAXSelectedTextAttribute) as? String,
                selected.utf8.elementsEqual(text[range].utf8) else { throw Refusal.selectedText }
        }
        guard keyboard.permits(KeyboardTarget.read(pid)), clockMS() < deadline else { throw changed }
        return sample
    }

    /// Permit only this exact foreground field and action. The caller supplies
    /// the normal one-time review and live capture check in beforeWrite.
    @MainActor
    func apply(_ plan: TextGesture, drive: Drive,
               beforeWrite: @escaping @MainActor () throws -> Void) async throws {
        try check(drive)
        let operation = Task.detached(priority: .userInitiated) {
            try await plan.apply(read: read, authorize: {
                try await MainActor.run {
                    try check(drive)
                    try beforeWrite()
                    try drive.checkInputDispatch()
                }
            }, set: { range in
                guard let value = SelectionValues.value(range), !Task.isCancelled else { return false }
                return AXUIElementSetAttributeValue(target.element, kAXSelectedTextRangeAttribute as CFString, value) == .success
            })
        }
        try await withTaskCancellationHandler {
            try await operation.value
        } onCancel: { operation.cancel() }
        try check(drive)
    }
}

/// Bind the exact editor and endpoint geometry before review. Keep the bytes
/// local to this action, then check them again after overlay travel.
@MainActor struct TextSelection {
    private let bridge: SelectionBridge
    private let plan: TextGesture
    var isRange: Bool { bridge.to != nil }

    // A single display and a window-scoped capture have no explicit display
    // restriction on Drive. Always require a unique, live display owner.
    static func display(for window: CGRect, selected: CGRect?, protected: CGRect?,
                        screens: [CGRect], main: CGRect) -> CGRect? {
        guard let index = DisplayRequest.owner(of: window, in: screens) else { return nil }
        let owner = screens[index]
        if let selected, selected != owner { return nil }
        if let protected {
            guard !protected.isEmpty, window.contains(protected), owner.contains(protected) else { return nil }
            return owner
        }
        return selected != nil || (screens.count == 1 && owner == main) ? owner : nil
    }

    static func eligible(_ op: String, role: String, frame: CGRect?) -> Bool {
        guard op == "click" || op == "drag", AX.textRole(role),
              let frame, !frame.isEmpty, !frame.isInfinite else { return false }
        return frame.origin != .zero
    }

    static func prepare(_ op: String, on drive: Drive, target: AX.PointerTarget?,
                        from: CGPoint, to: CGPoint, matching expected: KeyboardTarget?) async throws -> Self? {
        guard let target, eligible(op, role: target.role, frame: target.windowBounds) else { return nil }
        // Preserve the existing action on an advertised native button.
        if op == "click", await Task.detached(priority: .userInitiated, operation: { target.pressable() }).value {
            try Task.checkCancellation()
            return nil
        }
        let mismatch = Problem("I couldn’t verify the text position in this editor. No input sent.")
        do {
            let bridge = try await SelectionBridge(drive, target: target, from: from, to: op == "drag" ? to : nil,
                                                   matching: expected)
            let read = Task.detached(priority: .userInitiated) { try bridge.read() }
            let plan = try await withTaskCancellationHandler {
                try await read.value
            } onCancel: { read.cancel() }
            try bridge.check(drive)
            guard plan.current.length == 0, plan.current != plan.desired else { throw mismatch }
            return Self(bridge: bridge, plan: plan)
        } catch let error as Problem { throw error }
        catch {
            try Task.checkCancellation()
            throw mismatch
        }
    }

    // A receipt only exists after exact readback. Keep the field bytes local
    // to the active task. Re-read the range and scope before the next key.
    @MainActor struct Receipt {
        fileprivate let selection: TextSelection
        var keyboard: KeyboardTarget { selection.bridge.keyboard }

        func require(_ cursor: EditCursor?) throws {
            guard selection.plan.matches(cursor) else {
                throw Problem("Text or selection changed. Check the editor before continuing.")
            }
        }

        func verify(on drive: Drive) async throws {
            let bridge = selection.bridge
            do {
                try bridge.check(drive)
                let task = Task.detached(priority: .userInitiated) { try bridge.read() }
                let current = try await withTaskCancellationHandler {
                    try await task.value
                } onCancel: { task.cancel() }
                try bridge.check(drive)
                guard selection.plan.confirms(current) else { throw TextGesture.Failure.changed }
            } catch {
                try Task.checkCancellation()
                throw Problem("Text or selection changed. Check the editor before continuing.")
            }
        }
    }

    func apply(on drive: Drive, beforeWrite: @escaping @MainActor () throws -> Void) async throws -> Receipt {
        do {
            try bridge.check(drive)
            try await drive.move(bridge.from)
            if let to = bridge.to { try await drive.move(to) }
            try await bridge.apply(plan, drive: drive) {
                try beforeWrite()
                drive.recordSelectionDispatch()
            }
            try Task.checkCancellation()
            drive.onPointer(bridge.to ?? bridge.from, true)
            drive.log("selection_verified", ["range": isRange])
            return Receipt(selection: self)
        } catch let error as Problem { throw error }
        catch {
            try Task.checkCancellation()
            throw Problem("I couldn’t confirm the selection. Check the editor before continuing.")
        }
    }
}
