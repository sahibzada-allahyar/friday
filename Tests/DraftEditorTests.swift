import AppKit

/// Apply real replacements to an unattached Cocoa editor. No desktop input,
/// live accessibility queries or network requests. External AX delivery is separate.
@MainActor func checkDraftEdits() async {
    checkEditDeadline()
    do { try await checkNativeSelectAllDispatch() }
    catch { preconditionFailure("Select All dispatch: \(error)") }
    let editor = NSTextView(frame: CGRect(x: 0, y: 0, width: 500, height: 200))
    editor.isAutomaticTextReplacementEnabled = false
    editor.isAutomaticQuoteSubstitutionEnabled = false
    editor.isAutomaticDashSubstitutionEnabled = false
    editor.isContinuousSpellCheckingEnabled = false
    let target = KeyboardTarget(window: nil, field: nil, secure: false)
    // A document may reuse identical text, selection and AX handles. Check
    // the field attributes returned alongside the final insertion point.
    let entry = AX.Editor(keyboard: target, role: kAXTextAreaRole, label: "Notes", named: nil)
    func error(_ status: AXError) -> AXValue {
        var code = status
        return AXValueCreate(.axError, &code)!
    }
    func matches(_ title: String, _ description: AnyObject, role: String = kAXTextAreaRole,
                 subrole: AnyObject = NSNull()) -> Bool {
        let fields: [AnyObject] = [role as NSString, subrole, title as NSString, description]
        return entry.matchesIdentity(fields[...])
    }
    precondition(matches("Notes", error(.attributeUnsupported)))
    precondition(matches(" ", "Notes" as NSString, subrole: error(.noValue)))
    precondition(!matches("Address", "Notes" as NSString))
    precondition(!matches("", "Address" as NSString))
    precondition(!matches("Notes", NSNull(), role: kAXTextFieldRole))
    precondition(!matches("Notes", NSNull(), subrole: kAXSecureTextFieldSubrole as NSString))
    precondition(!matches("Notes", NSNull(), subrole: error(.cannotComplete)))
    precondition(!matches("Notes", NSNull(), subrole: NSNumber(value: 2)))
    // AXDescription may be advertised yet consistently return .failure.
    // Only that same observation on an unnamed native editor may match.
    let unnamed = try! AX.Editor.identityLabel(role: kAXTextAreaRole) { key in
        (key == kAXTitleAttribute ? .attributeUnsupported : .failure, nil)
    }
    precondition(unnamed.0.isEmpty && unnamed.1)
    let field = AX.Editor(keyboard: target, role: kAXTextAreaRole, label: unnamed.0, named: nil,
                          descriptionFailed: unnamed.1)
    let unsupported = error(.attributeUnsupported)
    let batch: [AnyObject] = [kAXTextAreaRole as NSString, unsupported, unsupported, error(.failure)]
    precondition(field.matchesIdentity(batch[...]))
    let plain = AX.Editor(keyboard: target, role: kAXTextAreaRole, label: "", named: nil)
    precondition(!plain.matchesIdentity(batch[...]) && !entry.matchesIdentity(batch[...]))
    for (index, value) in [(0, kAXTextFieldRole as NSString), (1, kAXSecureTextFieldSubrole as NSString),
                           (2, "Recipient" as NSString), (3, "Address" as NSString),
                           (1, error(.failure)), (2, error(.failure)), (3, error(.noValue)),
                           (3, error(.cannotComplete)), (3, NSNull())] as [(Int, AnyObject)] {
        var changed = batch
        changed[index] = value
        precondition(!field.matchesIdentity(changed[...]))
    }
    for key in [kAXTitleAttribute, kAXDescriptionAttribute] {
        let timeout = try? AX.Editor.identityLabel(role: kAXTextAreaRole) { name in
            (name == key ? .cannotComplete : .attributeUnsupported, nil)
        }
        precondition(timeout == nil)
    }
    checkSelectAll(in: editor, editor: entry)
    let marker = NSAttributedString.Key("Unchanged ending")
    var cases = 0, receipts = 0
    var oldCount = 0, newCount = 0
    let changes = [("red", "blue"), ("nine", "nineteen"), ("fire fly", "fly"),
                   ("", "insert"), ("remove", ""), ("🔭", "🛰️"), ("川", "海"),
                   ("טקסט", "אותיות"), ("A\nB\n", "B\nA\n"), ("Cafe\u{301}", "café"),
                   ("one two", "one"), ("👩🏽‍💻", "👨‍👩‍👧"), ("yष", "क् ष"), ("red awful blue", "red blue"),
                   ("x🇫🇷", "\u{1F1E6}!🇫🇷")] // A partial insertion can regroup the retained flag.
    for pace in Pace.allCases {
        for heading in ["", "Résumé\n", "列 2 — "] {
            for suffix in ["", "\nFollow-up", " · " + String(repeating: "café 🌐 ", count: 25)] {
                for (from, to) in changes {
                    let old = heading + from + suffix, new = heading + to + suffix
                    guard !new.isEmpty, !old.isEmpty, old != new else { continue }
                    let edit = DraftRevision.edit(visible: old, replacement: new)
                    let range = edit.range(in: old)!
                    precondition(!edit.body.isEmpty && edit.text == new)
                    precondition(replacingSelection(range, in: old, with: edit.body) == new)
                    let normalized = old.decomposedStringWithCanonicalMapping
                    precondition(replacingSelection(edit.range(in: normalized)!, in: normalized, with: edit.body) == new)
                    let originalPrefix = zip(old, new.dropLast()).prefix { $0 == $1 }.count
                    var previous = new.dropFirst(originalPrefix)
                    while !previous.isEmpty { _ = pace.takeText(&previous); oldCount += 1 }
                    editor.string = old
                    if !edit.suffix.isEmpty {
                        editor.textStorage!.addAttribute(marker, value: 7,
                            range: NSRange(location: old.utf16.count - 1, length: 1))
                    }
                    editor.setSelectedRange(range)
                    var receipt = EditProgress(EditCursor(old, selection: range)!)
                    var draft = Draft(pid: 0, original: edit.text, target: target,
                                      sentPrefix: edit.header, retainedSuffix: edit.suffix,
                                      pendingSelection: (old, EditCursor(old, selection: range)!))
                    // A second correction can arrive while the outgoing write
                    // still has a selection and has not posted its first key.
                    precondition(draft.delivered == editor.string)
                    precondition(draft.insertion == EditCursor(editor.string, selection: editor.selectedRange()))
                    var remaining = edit.body[...]
                    while !remaining.isEmpty {
                        let before = EditCursor(editor.string, selection: editor.selectedRange())
                        precondition(receipt.receipt(before) == .ready)
                        let chunk = pace.takeText(&remaining)
                        editor.insertText(chunk, replacementRange: editor.selectedRange())
                        draft.posted(chunk)
                        receipt.posted(chunk)
                        let after = EditCursor(editor.string, selection: editor.selectedRange())
                        precondition(receipt.receipt(after) == .ready && after == draft.insertion)
                        precondition(editor.string == draft.delivered)
                        precondition(draftBodyRange(in: draft.delivered, original: edit.text, header: edit.header,
                                                    inFlight: true, retained: edit.suffix) != nil)
                        precondition(receipt.receipt(EditCursor(editor.string + "!", selection: editor.selectedRange())) == .changed)
                        precondition(receipt.receipt(nil) == .changed)
                        newCount += 1
                        receipts += 1
                    }
                    precondition(editor.string == new)
                    if !edit.suffix.isEmpty {
                        let last = editor.string.utf16.count - 1
                        precondition(editor.textStorage!.attribute(marker, at: last, effectiveRange: nil) as? Int == 7)
                        let moved = EditCursor(editor.string, selection: NSRange(location: last + 1, length: 0))
                        precondition(receipt.receipt(moved) == .changed)
                        let ready = EditCursor(editor.string, selection: editor.selectedRange())
                        precondition(receipt.receipt(ready, recheck: { moved }) == .changed)
                        precondition(receipt.receipt(ready, recheck: { nil }) == .changed)
                        precondition(receipt.receipt(ready, recheck: { ready }) == .ready)
                    }
                    cases += 1
                }
            }
        }
    }
    precondition(newCount < oldCount && editor.window == nil)
    let deletion = DraftRevision.edit(visible: "red awful blue", replacement: "red blue")
    precondition(deletion.body == " " && deletion.suffix == "blue")
    let protected = DraftRevision.edit(visible: "red awful blue", replacement: "red blue", preserving: "red ")
    precondition(protected.header == "red " && protected.body == "b")
    let first = DraftRevision.edit(visible: "A red coat", replacement: "A violet coat")
    let interrupted = Draft(pid: 0, original: first.text, target: target,
                            sentPrefix: first.header + "vio", retainedSuffix: first.suffix)
    precondition(interrupted.delivered == "A vio coat")
    let next = DraftRevision.edit(visible: interrupted.delivered, replacement: "A navy coat")
    precondition(next.body == "navy" && next.suffix == " coat")
    precondition(interrupted.insertion == EditCursor(interrupted.delivered, selection: NSRange(location: 5, length: 0)))
    // Reverse a formatting request before the first replacement key. A
    // following manual keystroke must append, not replace the old selection.
    let bullets = "Schedule\n• Morning\n• Afternoon"
    let numbered = "Schedule\n1. Morning\n2. Afternoon"
    let proposed = DraftRevision.edit(visible: bullets, replacement: numbered)
    let range = proposed.range(in: bullets)!
    let selected = EditCursor(bullets, selection: range)!
    let pending = Draft(pid: 0, original: numbered, target: target, sentPrefix: proposed.header,
                        retainedSuffix: proposed.suffix, pendingSelection: (bullets, selected), localFormatting: true)
    editor.string = bullets
    editor.setSelectedRange(range)
    let restored = try! await pending.completed(in: editor.string, at: selected) { end in
        editor.setSelectedRange(end)
        return EditCursor(editor.string, selection: editor.selectedRange())!
    }
    // An in-flight caret restoration can finish after Stop. Its late
    // response must not establish a fresh draft for the next correction.
    let stale = Task {
        try await pending.completed(in: bullets, at: selected) { end in
            withUnsafeCurrentTask { $0?.cancel() }
            return EditCursor(bullets, selection: end)!
        }
    }
    do {
        _ = try await stale.value
        preconditionFailure("cancelled restoration must not commit")
    } catch is CancellationError {} catch { preconditionFailure("unexpected restoration failure") }

    // This target deliberately has no field. A pending spoken interruption
    // must hold even the first editor read until the decision or cancellation.
    let drive = Drive()
    var observed = false
    drive.possibleStop = { observed = true; return true }
    let waiting = Task { try await pending.select(range, in: bullets, expecting: selected, on: drive) }
    for _ in 0..<100 where !observed { try? await delay(5) }
    precondition(observed)
    waiting.cancel()
    do {
        _ = try await waiting.value
        preconditionFailure("cancelled selection must not resume")
    } catch is CancellationError {} catch { preconditionFailure("unexpected selection failure") }
    precondition(!restored.inFlight && restored.original == bullets && restored.localFormatting)
    precondition(restored.insertion == EditCursor(editor.string, selection: editor.selectedRange()))
    editor.insertText("X", replacementRange: editor.selectedRange())
    precondition(editor.string == bullets + "X")
    let moved = EditCursor(bullets, selection: NSRange(location: 0, length: 0))!
    for (text, cursor) in [(bullets + "!", selected), (bullets, moved)] {
        let refused = try? await pending.completed(in: text, at: cursor) { _ in preconditionFailure("moved caret") }
        precondition(refused == nil)
    }
    precondition(draftBodyRange(in: "a WRONG", original: "abc tail", header: "a", inFlight: true, retained: " tail") == nil)
    precondition(draftBodyRange(in: "a tail", original: "abc tail", header: "a", inFlight: false, retained: " tail") == nil)
    print("Draft editor: \(cases) changes, \(receipts) verified chunks, previous \(oldCount), revised \(newCount)")
    checkInsertionBoundaries(in: editor)
}

// Changing pace can split a replacement at different positions next to
// regional indicators, combining marks, joiners and script-specific clusters.
@MainActor private func checkInsertionBoundaries(in editor: NSTextView) {
    let starts = [
        "🇦", "🇦🇫", "🇦🇧🇨", "🇦🇧🇨🇩", "🇩\u{fe0f}", "🏳️‍", "🏳️", "👩🏽‍",
        "😀‍", "🏩", "\u{1100}", "\u{1161}", "\u{11a8}", "क्", "क्‍", "क",
        "e\u{301}", "e", "🐱", "\u{0600}", "\n", "\n\u{301}", "\u{301}", "\u{200d}",
        "1", "👨\u{fe0f}\u{200d}", "🚵\u{1f3fb}", "𝒜", "क़्", "ক্", "অ", "\u{E0030}",
    ]
    let ends = [
        "🇫", "🇫🇷", "🇫🇷🇮", "🇫🇷🇮🇸", "🇫🇷\u{301}", "🇫\u{301}", "🇫🇷\u{fe0f}", "🌈",
        "🌈‍🔥", "🔭", "🏭", "\u{1100}", "\u{1161}", "\u{11a8}", "ष", "ষ",
        "\u{301}", "\u{200d}", "x", "\n", "1️⃣", "🏩", "👨🏽‍💻", "𝒩",
    ]
    var cases = 0, chunks = 0
    let heading = "Notes\n"
    for start in starts {
        for end in ends {
            let old = heading + "old!" + end + " Note"
            for pad in ["", "12", "123456", "1234567890123456"] {
                let new = heading + pad + start + " written?" + end + " Note"
                let edit = DraftRevision.edit(visible: old, replacement: new, preserving: heading)
                let range = edit.range(in: old)!
                let original = EditCursor(old, selection: range)!
                precondition(original.replacing(with: edit.body) == new)
                for pace in Pace.allCases {
                    editor.string = old
                    editor.setSelectedRange(range)
                    var progress = EditProgress(original)
                    var remaining = edit.body[...]
                    while !remaining.isEmpty {
                        let chunk = pace.takeText(&remaining)
                        editor.insertText(chunk, replacementRange: editor.selectedRange())
                        progress.posted(chunk)
                        let current = EditCursor(editor.string, selection: editor.selectedRange())
                        precondition(progress.receipt(current) == .ready, "Caret moved at a chunk boundary")
                        chunks += 1
                    }
                    precondition(editor.string == new)
                    cases += 1
                }
            }
        }
    }
    print("Native insertion boundaries: \(cases) edits, \(chunks) verified chunks")
}

// A confirmed full range authorizes one exact replacement. Compare both
// receipts from a real text view, including edits made in the same field.
@MainActor private func checkSelectAll(in view: NSTextView, editor: AX.Editor) {
    for writable in [false, true] {
        for explicitShortcut in [false, true] {
            for verifiedWeb in [false, true] {
                precondition(Draft.Selection.usesRangeSetter(writable: writable, preferShortcut: explicitShortcut,
                                                            verifiedWeb: verifiedWeb)
                    == (writable && (!explicitShortcut || !verifiedWeb)))
            }
        }
    }
    for chord in ["cmd+a", "Command a", "CMD + A", "⌘+a"] { precondition(KeyStroke.selectsAll(chord)) }
    for chord in ["cmd+shift+a", "ctrl+a", "a", "cmd++a"] { precondition(!KeyStroke.selectsAll(chord)) }
    for text in ["", "Café and Montréal", "👩🏽‍💻 notes", "שם\nمراجعة"] {
        view.string = text
        view.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
        func live() -> EditCursor { EditCursor(view.string, selection: view.selectedRange())! }
        let start = live()
        let proof = Draft.Selection(pid: 0, editor: editor, before: start, usesRangeSetter: false)
        precondition((try? proof.state(nil)) == .unavailable && (try? proof.require(nil)) == nil)
        if !text.isEmpty {
            precondition((try? proof.state(start)) == .unchanged && (try? proof.require(start)) == nil)
            view.setSelectedRange(NSRange(location: 0, length: 0))
            precondition((try? proof.state(live())) == nil)
        }
        view.selectAll(nil)
        precondition((try? proof.require(live())) != nil)
        view.string += "!"
        view.selectAll(nil)
        precondition((try? proof.state(live())) == nil)
    }
    let original = EditCursor("é", selection: NSRange(location: 0, length: 1))!
    let normalized = EditCursor("e\u{301}", selection: NSRange(location: 0, length: 2))!
    precondition(original == normalized && !original.identical(to: normalized))
    precondition(EditProgress(original, exact: true).receipt(normalized) == .changed)
    precondition(EditProgress(original).receipt(normalized) == .ready)
    precondition(EditProgress(original).receipt(original, recheck: { normalized }) == .changed)
}

@MainActor private func checkNativeSelectAllDispatch() async throws {
    for status in [AXError.success, .cannotComplete, .failure] {
        try await Draft.Selection.setOnce(authorize: { try Task.checkCancellation() }, write: { status })
    }
    do {
        try await Draft.Selection.setOnce(authorize: {}, write: { .attributeUnsupported })
        preconditionFailure("A rejected setter reached the readback stage")
    } catch is Problem {}
    do {
        try await Draft.Selection.setOnce(authorize: { throw CancellationError() }, write: {
            preconditionFailure("Stop allowed a selection write")
        })
        preconditionFailure("Completed selection after Stop")
    } catch is CancellationError {}

    let (events, started) = AsyncStream<Void>.makeStream()
    let release = DispatchSemaphore(value: 0)
    let pending = Task {
        defer { started.finish() }
        try await Draft.Selection.setOnce(authorize: { try Task.checkCancellation() }, write: {
            started.yield(())
            precondition(release.wait(timeout: .now() + 2) == .success)
            return .cannotComplete
        })
    }
    var reads = events.makeAsyncIterator()
    guard await reads.next() != nil else { preconditionFailure("No selection request") }
    pending.cancel()
    release.signal()
    do {
        try await pending.value
        preconditionFailure("A late selection reply survived Stop")
    } catch is CancellationError {}
}

// Synthetic identities only. A late success must never authorize a key itself.
private func checkEditDeadline() {
    let window = AXUIElementCreateApplication(123), field = AXUIElementCreateApplication(456)
    let target = KeyboardTarget(window: window, field: field, secure: false)
    var late = Drive.EditCheck(at: 0)
    precondition((try? late.fresh(at: 180, target: target, editor: target)) == false)
    var retry = late
    precondition((try? retry.fresh(at: 359, target: target, editor: target)) == true)
    precondition((try? late.fresh(at: 360, target: target, editor: target)) == nil)
    precondition(!retry.pending(at: 359.5))
    var waiting = Drive.EditCheck(at: 0)
    precondition(waiting.pending(at: 179))
    waiting.resume(at: 180)
    precondition(!waiting.pending(at: 180))
    precondition((try? waiting.fresh(at: 181, target: target, editor: target, stopping: true)) == nil)
    for other in [nil, target.targeting(window)] {
        var changed = Drive.EditCheck(at: 0)
        precondition((try? changed.fresh(at: 181, target: target, editor: other)) == nil)
    }
}
