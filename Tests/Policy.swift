import ApplicationServices
import Foundation

@main struct Checks {
    static var count = 0
    static func expect(_ assertion: @autoclosure () throws -> Bool, _ name: String) rethrows {
        count += 1
        if try !assertion() {
            print("FAIL", name)
            exit(1)
        }
        print("ok", count, name)
    }
    static func main() throws {
        let scroll = try Step.parse("SCROLL 400 725 -260")
        expect(scroll == Step("scroll", "", [400, 725, -260]) && scroll.positionedPointer && scroll.writes,
               "scroll at a visible point")
        try expect(!Step.parse("SCROLL -260").positionedPointer, "legacy distance-only scroll")
        expect(!WorkArea.permits(scroll), "pointed scroll preserves scoped work permissions")
        for raw in ["SCROLL 500 6", "SCROLL -1 300 60", "SCROLL 500 1001 6", "SCROLL 500 300 -1501",
                    "SCROLL 500 300 700 30", "SCROLL 500 300 30 extra"] {
            expect((try? Step.parse(raw)) == nil, "reject malformed positioned scroll")
        }
        let byPixels = Local.explicitScroll("Could you scroll down by two hundred forty pixels inside the “Items” pane?")
        expect(byPixels?.pixels == -240 && byPixels?.needsPoint == true, "bind a spoken exact distance and preserve the pane")
        try expect(Local.applyExplicitScroll(Step("scroll", "", [400, 725, 120]), request: byPixels) ==
                   Step("scroll", "", [400, 725, -240]),
                   "the user’s distance wins without replacing the model’s point")
        expect((try? Local.applyExplicitScroll(Step("scroll", "", [-240]), request: byPixels)) == nil,
               "a named pane requires a verified point")
        expect((try? Local.applyExplicitScroll(Step("key", "down"), request: byPixels)) == nil,
               "a key press cannot stand in for an exact scroll")
        expect(Local.explicitScroll("Scroll up 72 pixels. Do not touch the next panel.")?.pixels == 72,
               "keep one measured action with a separate constraint")
        for text in ["Scroll down 240 pixels then scroll up 80 pixels", "Scroll up about 240 pixels",
                     "Explain “scroll down by 240 pixels”", "Scroll down 5000 pixels"] {
            expect(Local.explicitScroll(text) == nil, "do not infer a single bounded distance")
        }
        do {
            let window = CGRect(x: -900, y: -303, width: 600, height: 300)
            for (side, fraction, box) in [
                ("top", "half", CGRect(x: -900, y: -303, width: 600, height: 150)),
                ("bottom", "half", CGRect(x: -900, y: -153, width: 600, height: 150)),
                ("left", "half", CGRect(x: -900, y: -303, width: 300, height: 300)),
                ("right", "half", CGRect(x: -600, y: -303, width: 300, height: 300)),
                ("top", "third", CGRect(x: -900, y: -303, width: 600, height: 100)),
                ("bottom", "third", CGRect(x: -900, y: -103, width: 600, height: 100)),
                ("left", "third", CGRect(x: -900, y: -303, width: 200, height: 300)),
                ("right", "third", CGRect(x: -500, y: -303, width: 200, height: 300))
            ] {
                let label = side + " " + fraction
                for text in ["/work-in \(label) Click Play", "Work in the \(label) of this window, Click Play"] {
                    let command = try WorkArea(text)
                    expect(WorkArea.claims(text) && command?.goal == "Click Play" && command?.label == label &&
                           command?.area(in: window) == box, "work area \(label)")
                }
            }
            for goal in ["describe what is visible", "only show me the button", "please only explain this panel"] {
                try expect(WorkArea("/work-in top half " + goal)?.readOnly == true, "request permits guidance only")
            }
            let crop = try WorkArea("/work-in right third Click next")!
            expect(crop.area(in: CGRect(x: -401, y: 4, width: 401, height: 20)) ==
                   CGRect(x: -133, y: 4, width: 133, height: 20), "round work area inward")
            expect(crop.area(in: CGRect(x: -2560, y: -100, width: 2560, height: 1440)) ==
                   CGRect(x: -853, y: -100, width: 853, height: 1440), "keep the outer edge of a fractional third")
            for rect in [CGRect.null, .zero, .infinite, CGRect(x: 0, y: 0, width: 2, height: 42),
                         CGRect(x: 10, y: 10, width: -10, height: 4)] {
                expect(crop.area(in: rect) == nil, "reject malformed work area")
            }
            for text in ["/work-in", "/work-in bottom half", "/work-in middle third click",
                         "/work-inx top half click", "/work in top third click", "/work-in top half click\u{202e} here",
                         "Work in the bottom half of this window", "Work in the middle half of this window, click",
                         "/work-in left half click\nKEY up", "/work-in bottom third ask about my password",
                         "/work-in right half click locally", "/work-in top half send the message",
                         "/work-in top half click then stop", "/work-in top half /steer 8 advance",
                         "/work-in top half click and stop listening", "/work-in top half click and stop",
                         "Please /work-in top half click Next", "FRIDAY, /work-in left half click",
                         "Could you work in the right third of this window and click play?",
                         "Hey, Friday, work in the right third of this window, click Play"] {
                let parsed = try? WorkArea(text)
                expect(WorkArea.claims(text) && parsed == nil, "reserved work-area request rejected")
                do { _ = try WorkArea(text); expect(false, "reserved command must throw") } catch {}
            }
            for text in ["Work in Pages", "Click the left tab", "/steer 8 advance"] {
                try expect(!WorkArea.claims(text) && WorkArea(text) == nil, "unrelated task unaffected")
            }
            for text in ["CLICK 0 1000", "DOUBLE 0 1", "RIGHT 8 9", "MOVE 4 3", "DRAG 2 4 10 30",
                         "LOOK", "SAY Found it", "DONE"] {
                try expect(WorkArea.permits(Step.parse(text)), "allowed scoped operation")
            }
            for step in [Step("click", "", [-1, 5]), Step("move", "", [5, 1001]), Step("drag", "", [1, 2]),
                         Step("click", "extra", [0, 0]), Step("say", "text\nCLICK 0 0"), Step("look", "extra"),
                         Step("key", "up"), Step("hit", "Save"), Step("scroll", "", [40]), Step("open", "Pages")] {
                expect(!WorkArea.permits(step), "reject out-of-scope operation")
            }
            for text in ["Please do this offline", "On-device only", "Keep this on my Mac",
                         "Do not call DeepSeek", "No uploads", "no screen sharing", "no screenshots", "Never use the cloud", "Don't share the answer",
                         "Read this locally", "Try without sending anything", "without contacting OpenRouter",
                         "Use my API key for this", "What was the recovery code?"] {
                expect((try? Local.checkSharing(text)) == nil, "restricted instruction")
            }
            for text in ["Show the local time", "How is cloud cover calculated?", "Use my key points",
                         "Create a table without using color", "Check the status of this network"] {
                expect((try? Local.checkSharing(text)) != nil, "ordinary instruction")
            }
            // A revision has one explicit owner and never yields an action stream.
            let example = "Camp ⛺️\nWear boots\nFill bottles"
            for prefix in ["/revise ", "Revise my draft, ", "Rewrite this draft: ", "Please revise the draft. "] {
                guard let task = DraftRevision(prefix + "make it concise") else { exit(1) }
                let prompt = try JSONDecoder().decode([String:String].self, from: Data(task.prompt(example).utf8))
                expect(prompt == ["draft": example, "request": "make it concise"], "bounded two-field draft prompt")
            }
            for s in ["type /revise flowers", "/revised text", "rewrite a draft", "show the draft", "preview a diagram"] {
                expect(DraftRevision(s) == nil, "other commands stay separate")
            }
            for text in ["Revise draft.md", "/revise.txt", "Rewrite my draft.pages with friendlier language",
                         "Please,  revise the  draft locally", "Rewrite that\tdraft.pages more clearly",
                         "Revise this draft without sharing it", "Rewrite this draft offline",
                         "/revise keep this on-device", "Revise draft. Never upload the original"] {
                let scoped = DraftRevision(text)
                expect(scoped != nil && (try? scoped?.prompt(example)) == nil,
                       "blocked requests cannot fall through to desktop planning or share the draft")
            }
            for request in ["without using clichés", "do not use contractions", "use no sharp language"] {
                let task = DraftRevision("Revise this draft, " + request)
                expect((try? task?.prompt(example)) != nil, "ordinary style requests remain eligible")
            }
            let request = DraftRevision("Revise this draft, keep the title")!
            for invalid in ["", "\tHi", " ", "private key", "a\u{202E}bc", String(repeating: "ø", count: 2501)] {
                expect((try? request.prompt(invalid)) == nil, "reject invalid original")
            }
            for bad in ["/revise", "/revise stop", "/revise insert password", "/revise mute yourself"] {
                expect((try? DraftRevision(bad)!.prompt("test")) == nil, "no incomplete or blocked prompts")
            }
            let approved = Step("say", #"["Camp ⛺️\nStay warm."]"#)
            let end = Step("done")
            let replacement = try DraftRevision.replacement([approved, end])
            expect(replacement == "Camp ⛺️\nStay warm.", "read literal revision")
            for batch in [[], [approved], [Step("type","x"), end], [approved, approved, end], [approved, end, end]] {
                expect((try? DraftRevision.replacement(batch)) == nil, "exactly one text result")
            }
            for bad in [#"["\u0001"]"#, #"[" "]"#, #"["empty","other"]"#, "[]", #"["password"]"#, "true", #"["\t"]"#] {
                expect((try? DraftRevision.replacement([Step("say",bad), end])) == nil, "reject invalid draft result")
            }
            let samples = ["éclair", "e\u{301}cole", "🏝️\nsea", "耳", "אבג", "👨‍👩‍👦", "café", "café\ntrain"]
            for old in samples {
                for new in samples {
                    let edit = DraftRevision.edit(visible: old, replacement: new)
                    expect(!edit.body.isEmpty && old.hasPrefix(edit.header) && edit.text == new, "preserve matching prefix")
                }
            }
            let emptyDraft = EditCursor("", selection: NSRange(location: 0, length: 0))!
            expect(emptyDraft.startsEmpty && emptyDraft.isAtEnd(of: ""), "start from empty editor")
            let selected = EditCursor("abc", selection: NSRange(location: 0, length: 3))!
            expect(!selected.startsEmpty && !selected.isAtEnd(of: "abc"), "selection cannot establish a draft")
            let caret = EditCursor("abc", selection: NSRange(location: 3, length: 0))!
            expect(!caret.startsEmpty && caret.isAtEnd(of: "abc") && !caret.isAtEnd(of: "ab"), "exact end evidence")
        }
        // Synthetic handles only. No calls to another application.
        let first = AXUIElementCreateApplication(123), second = AXUIElementCreateApplication(456)
        let destination = KeyboardTarget(window: first, field: second, secure: false)
        expect(destination.permits(destination), "stable keyboard destination")
        expect(!destination.permits(.init(window: second, field: second, secure: false)), "window swap")
        expect(!destination.permits(.init(window: first, field: first, secure: false)), "same app field change")
        expect(!destination.permits(.init(window: first, field: nil, secure: false)), "lost editor")
        expect(!destination.permits(.init(window: first, field: second, secure: true)), "became secure")
        // Different documents can reuse both AX objects and identical visible text.
        func document(_ status: AXError, _ raw: CFTypeRef?) -> KeyboardTarget {
            KeyboardTarget(window: first, field: second, secure: false, document: .init(status, raw))
        }
        let file = document(.success, "file:///tmp/A.txt" as CFString)
        let otherFile = document(.success, "file:///tmp/B.txt" as CFString)
        let failed = document(.cannotComplete, nil)
        expect(file.permits(file), "stable document")
        expect(file.mismatch(otherFile) == .document, "two known document identities differ")
        expect(file.mismatch(document(.noValue, nil)) == .identity, "missing metadata is inconclusive")
        expect(file.mismatch(failed) == .identity, "failure is not a confirmed change")
        expect(file.mismatch(otherFile.targeting(first)) == .focus, "field move takes priority")
        let repurposed = KeyboardTarget(window: first, field: second, secure: false,
                                        document: file.document, fieldSubrole: "Different editor")
        expect((try? file.verifyEditor(file)) != nil, "same editor after metadata reads")
        for changed in [otherFile, failed, repurposed, destination, file.targeting(first)] {
            expect((try? file.verifyEditor(changed)) == nil, "editor changed during metadata reads")
        }
        // A stored field may still report the same text and caret after a switch.
        let end = EditCursor("note", selection: NSRange(location: 4, length: 0))!
        for live in [file, otherFile, failed, destination, file.targeting(first), repurposed] {
            var events = [String]()
            let result = try? file.verifiedCursor(focus: { events.append("focus"); return live }) {
                events.append("field")
                return end
            }
            let same = live.permits(file) && live.fieldSubrole == file.fieldSubrole
            expect(result == (same ? end : nil), "verify the active document, not the stored window")
            expect(events == (same ? ["field", "focus", "field"] : ["field", "focus"]), "bound the receipt reads")
        }
        var currentCursor: EditCursor? = end
        let stale = try? file.verifiedCursor(focus: {
            currentCursor = EditCursor("note", selection: NSRange(location: 0, length: 0))
            return file
        }) { currentCursor }
        expect(stale == nil, "caret changed while checking the active window")
        expect(!file.permits(otherFile), "new document reusing editor")
        expect(!file.permits(destination) && !destination.permits(file), "document lost or gained")
        expect(!failed.permits(failed) && !failed.permits(file), "failed read never proves a match")
        expect(!destination.permits(document(.success, 17 as NSNumber)), "malformed document")
        let unsupported = document(.attributeUnsupported, nil)
        let untitled = document(.noValue, nil)
        expect(unsupported.permits(unsupported), "ordinary input in a stable documentless control")
        expect(!unsupported.permits(untitled) && !untitled.permits(unsupported), "changed document support")
        expect(destination.permits(untitled), "untitled editor")
        for eligible in [file, untitled] {
            expect((try? eligible.requireDraftWindow()) != nil, "draft in a document-aware window")
        }
        for unverified in [unsupported, failed, KeyboardTarget(window: nil, field: second, secure: false)] {
            expect((try? unverified.requireDraftWindow()) == nil, "cannot resume an unidentified draft")
        }
        expect(!file.targeting(first).permits(otherFile.targeting(first)), "field change retained identity")
        let pending = KeyboardTarget(window: first, field: nil, secure: false, document: file.document)
        expect(pending.sameUnresolvedWindow(as: file), "first field arrives in same document")
        expect(!pending.sameUnresolvedWindow(as: otherFile), "document changed during first-field wait")
        let empty = KeyboardTarget(window: nil, field: nil, secure: false)
        expect(!empty.permits(empty), "unavailable AX destination")
        for operation in ["type", "open", "hold", "key", "move", "click", "look", "watch", "done", "say"] {
            var plan = PlanBoundary()
            try plan.accept(Step(operation, "sample"))
            let completed = (try? plan.finish(cleanStop: true)) != nil
            expect(completed == (operation == "say"), "only a lone, complete answer may omit DONE")
            let terminal = ["look", "watch", "done"].contains(operation)
            expect(plan.terminal == terminal, "terminal state for " + operation)
            if !terminal {
                do {
                    _ = try plan.finish(cleanStop: false)
                    expect(false, "premature EOF")
                } catch { expect(true, "reject interrupted output") }
            }
        }
        var mixed = PlanBoundary()
        try mixed.accept(Step("type", "sample"))
        try mixed.accept(Step("say", "finished"))
        do {
            _ = try mixed.finish(cleanStop: true)
            expect(false, "no implicit completion after a write")
        } catch { expect(true, "no implicit completion after a write") }
        for (text, pace) in [("While you work, could you slow down?", Pace.deliberate),
                             ("Keep working. Friday, go faster.", .fast),
                             ("Back to normal speed and keep going", .balanced),
                             ("Keep working at normal speed", .balanced),
                             ("Please slow down and keep going.", .deliberate),
                             ("Speed up while you're doing that, please", .fast)] {
            expect(Local.steering(text, active: true) == .pace(pace), "compose pace and continuation")
            expect(Local.steering(text, active: false) == nil, "continuation requires work")
            for other in ["Type " + text, text + " Then open a file.", "“" + text + "”"] {
                expect(Local.steering(other, active: true) == nil, "preserve literal text and mixed requests")
            }
        }
        for text in ["normal speed", "Back to balanced speed", "Friday, use normal action speed.",
                     "please go back to normal speed", "Use balanced speed please"] {
            expect(Local.steering(text, active: false) == .pace(.balanced), "return to the middle pace")
        }
        for text in ["normal mode", "type normal speed", "use normal playback speed", "balanced",
                     "the song should play at normal speed", "don't go back to normal speed"] {
            expect(Local.steering(text, active: true) == nil, "preserve modes, literals and media")
        }
        for text in ["Do not stop yet.", "Keep going. Don’t stop.", "While you're working, do not stop now.",
                     "FRIDAY, continue and don't stop working.", "While you work, never stop."] {
            expect(Local.steering(text, active: true) == .proceed, "negation preserves current work")
            for mixed in ["type " + text, "“" + text + "”", text + " Open Calendar."] {
                expect(Local.steering(mixed, active: true) == nil, "literal or additional action stays separate")
            }
        }
        for text in ["Keep going. Stop now.", "Keep going, don't stop the video.", "While you work, don't stop listening."] {
            expect(Local.steering(text, active: true) == nil, "keep interruptions and named action scope distinct")
        }
        var remainder = "abcdefghijklmnopqrstuv\n👩🏽‍🔬\tE\u{301}!"[...]
        expect(Pace.deliberate.takeText(&remainder) == "ab", "start at deliberate pace")
        expect(Pace.fast.takeText(&remainder) == "cdefghijklmnopqrst", "speed up a draft in progress")
        expect(Pace.deliberate.takeText(&remainder) == "uv", "slow down the same draft")
        expect(Pace.fast.takeText(&remainder) == "\n", "isolate newline")
        expect(Pace.deliberate.takeText(&remainder) == "👩🏽‍🔬", "preserve an oversized grapheme")
        expect(Pace.fast.takeText(&remainder) == "\t", "isolate tab")
        expect(Pace.deliberate.takeText(&remainder) == "É" && remainder == "!", "count UTF-16 units")
        for text in ["", "a\r\nb", "e\u{301}!", "👩🏽‍🔬🇵🇰", "क्‍ष", "각"] {
            let stops = Set(text.indices.map { $0.utf16Offset(in: text) } + [text.utf16.count])
            for start in 0...text.utf16.count {
                for end in start...text.utf16.count {
                    let range = NSRange(location: start, length: end - start)
                    let valid = checkedSelection(range, in: text) != nil
                    expect(valid == (stops.contains(start) && stops.contains(end)), "whole graphemes only")
                }
            }
        }
        let sample = "a😀bc"
        expect(replacingSelection(NSRange(location: 1, length: 2), in: sample, with: "🌕") == "a🌕bc",
               "UTF16 selection replacement")
        expect(replacingSelection(NSRange(location: 0, length: 5), in: sample, with: "Café") == "Café",
               "whole editor replacement")
        expect(replacingSelection(NSRange(location: 5, length: 0), in: sample, with: "!") == sample + "!",
               "caret at end")
        for range in [NSRange(location: 2, length: 1), NSRange(location: 1, length: Int.max),
                      NSRange(location: -1, length: 0), NSRange(location: NSNotFound, length: 0)] {
            expect(replacingSelection(range, in: sample, with: "x") == nil, "reject stale or partial range")
        }
        let point = EditCursor(sample, selection: NSRange(location: 1, length: 2))!
        var progress = EditProgress(point)
        expect(progress.receipt(point) == .ready, "first editor state")
        expect(progress.receipt(nil) == .changed, "missing editor state")
        expect(progress.receipt(EditCursor(sample, selection: NSRange(location: 1, length: 0))) == .changed,
               "same text, different selection")
        progress.posted("é")
        expect(progress.receipt(point) == .pending, "previous chunk outstanding")
        let received = EditCursor("ae\u{301}bc", selection: NSRange(location: 3, length: 0))!
        expect(progress.receipt(received) == .ready, "normalized editor text")
        expect(progress.receipt(EditCursor("aébx", selection: NSRange(location: 2, length: 0))) == .changed,
               "unrelated edit after caret")
        expect(progress.receipt(EditCursor("aébc", selection: NSRange(location: 1, length: 0))) == .changed,
               "same field, moved caret")
        progress.posted("🌕")
        expect(progress.receipt(received) == .pending && progress.receipt(point) == .changed, "only latest may be pending")
        expect(progress.receipt(EditCursor("aé🌕bc", selection: NSRange(location: 4, length: 0))) == .ready,
               "confirmed exact insertion")
        expect(EditCursor(sample, selection: NSRange(location: 2, length: 0)) == nil, "invalid cursor")
        for mask in 0..<8 {
            let access = DesktopAccess(screen: mask & 1 != 0, accessibility: mask & 2 != 0, input: mask & 4 != 0)
            expect(access.control == (mask >= 6), "requires Accessibility and input")
            expect(access.complete == (mask == 7), "independent screen preflight")
            expect(access.setupHint(frameAvailable: false) != nil, "a grant alone cannot verify capture")
            expect((access.setupHint(frameAvailable: true) == nil) == (mask == 7), "only fully ready after a frame")
            expect(access.summary(microphone: "optional").contains("Control ✓") == (mask >= 6), "control indicator")
        }
        for phrase in [
            "Stop", "STOP!", "stop now", "please stop", "Takeoff, cancel", "FRIDAY, cancel", "Hey Friday, stop!", "Pause", "Halt.", "never mind",
            "Stop the task", "abort", "Could you please stop?", "Actually, pause.",
            "Takeoff, can you stop now?", "Please, could you abort the task?",
            "Would you cancel that?", "Please Takeoff, halt.", "Hey, Takeoff, stop!",
        ] {
            expect(Local.stop(phrase), "stop " + phrase)
        }
        for phrase in [
            "Don’t stop", "do not stop", "type stop", "write a bus stop sign", "please don't stop",
            "stopping by", "unstoppable", "Could you pause the video?", "Actually, don't stop.",
            "Can you type stop?", "Would you stop at the next column?", "Could you cancel my booking?",
        ] {
            expect(!Local.stop(phrase), "negation or literal " + phrase)
        }
        expect(Local.stop("TAKEOFF! Please stop!"), "spoken punctuation")
        expect(!Local.mute("can you mute", final: false), "wait for a mute object")
        expect(Local.mute("can you mute", final: true), "bare mute at endpoint")
        expect(!Local.mute("mute", final: false), "bare partial mute may still name a target")
        expect(Local.mute("Stop listening immediately"), "urgent microphone-only instruction")
        expect(Local.mute("hang up", final: false), "disconnect early")
        expect(Local.stop("Takeoff, could you please stop?", exact: true), "whole-clip request")
        expect(!Local.stop("Stop listening", exact: true), "do not shorten mic-only intent")
        expect(!Local.stop("Please stop the action", exact: true), "do not shorten whole clip")
        for phrase in ["Could you stop listening?", "Mute", "Please hang up", "Takeoff, disconnect voice"] {
            expect(Local.mute(phrase), "mute without canceling " + phrase)
        }
        for phrase in ["Could you mute the video?", "Type stop listening", "Mute notifications", "Stop now"] {
            expect(!Local.mute(phrase), "avoid muting " + phrase)
        }
        for bad in [
            "CLICK 17 -1", "CLICK 1001 0", "CLICK nan 4", "CLICK 20 20 extra", "CLICK 24", "TYPE",
            "HOLD 80000 w", "SCROLL 1501", "unknown", "open", "style", "WAIT 200000", "WATCH 0",
            "DONE extra", "TYPE \"\"", "TYPE \"\\u0000\"", "DRAG 5 5 5 inf", "TYPE \"unfinished", "TRACK 999 red",
            "TYPE " + String(repeating: "x", count: 5001),
        ] {
            expect((try? Step.parse(bad)) == nil, "reject " + String(bad.prefix(35)))
        }
        try expect(Step.parse("TYPE \"a\\nb ☕\"") == Step("type", "a\nb ☕"), "JSON multiline Unicode")
        try expect(Step.parse("DRAG 0 0 1000 1000").nums == [0, 0, 1000, 1000], "valid corners")
        expect(
            Local.commands("press cmd+a then type Café ∆") == [Step("key", "cmd+a"), Step("type", "Café ∆")],
            "compound edit")
        expect(Local.commands("Select all then type Ω") == [Step("key", "cmd+a"), Step("type", "Ω")],
               "select all leads a replacement")
        expect(Local.commands("Type select all") == [Step("type", "select all")], "literal command words")
        expect(Guidance.asksQuestion("Do you see the target?"), "visible-state question beginning with do")
        expect(!Guidance.asksQuestion("Do these steps"), "imperative do does not open question route")
        for (text, chord) in [
            ("press cmd+/", "cmd+/"), ("Press Command slash", "cmd+/"),
            ("use Command plus forward slash please.", "cmd+/"), ("hit cmd and shift plus slash", "cmd+shift+/"),
            ("press Control + ]", "control+]"), ("press Option minus", "option+-"),
            ("press ⌘+", "⌘+"), ("press cmd++/", "cmd++/"), ("press cmd + semicolon.", "cmd+;"),
            ("press cmd period", "cmd+."), ("press cmd+backslash", "cmd+\\"),
            ("Press Command comma", "cmd+,"), ("⌘,", "cmd+,"), ("press cmd,", "cmd+,"),
            ("command,", "cmd+,"), ("⌘/", "cmd+/"),
            ("press cmd -.", "cmd+-"), ("press cmd--.", "cmd+-"), ("press cmd-.", "cmd+."), ("press cmd-", "cmd+-"),
            ("press cmd+a/", "cmd+a/"), ("cmd+n/", "cmd+n/"), ("press Command+/.", "cmd+/"),
        ] {
            let steps = Local.commands(text)
            if chord.isEmpty { expect(steps == nil, "incomplete punctuation: " + text) }
            else {
                let key = Step("key", chord)
                expect(steps == [key], "local punctuation: " + text)
                if chord.contains("cmd") || chord.contains("control") {
                    expect(Local.guardStep(key, goal: text, label: "", app: "Editor", remote: false),
                           "punctuation shortcut still needs review")
                }
            }
        }
        expect(Local.commands("Type press command slash") == [Step("type", "press command slash")],
               "literal punctuation command preserved")
        for key in ["a", "f", "z", "shift+p", "return", "delete", "q"] {
            func review(_ modifier: String) -> Bool {
                Local.guardStep(Step("key", modifier + "+" + key), goal: "press", label: "", app: "Test", remote: false)
            }
            expect(review("command") == review("cmd"), "consistent local shortcut review")
        }
        expect(Local.guardStep(Step("key", "command+q"), goal: "press", label: "", app: "Test", remote: false),
               "quit still requires a review")
        expect(
            Local.commands("type Please stop and then press return") == [
                Step("type", "Please stop and then press return")
            ], "literal input")
        for prefix in ["type ", "type\t", "enter text ", "please insert text ", "write literally "] {
            let phrase = "Alpha then press right and open Preview"
            expect(Local.commands(prefix + phrase) == [Step("type", phrase)], "literal owns embedded actions")
            expect(Local.commands("Click Subject then " + prefix + phrase) ==
                [Step("hit", "Subject"), Step("type", phrase)], "literal after a control")
        }
        let note = "Read this and click Apply"
        expect(Local.commands("Show a note saying " + note) == [Step("say", note)], "a note cannot trigger a click")
        let repeated = String(repeating: "one then ", count: 20) + "two"
        expect(Local.commands("Press cmd+a then type " + repeated) ==
            [Step("key", "cmd+a"), Step("type", repeated)], "embedded words do not spend the step budget")
        let arrows = ["up", "left", "left", "down"].map { Step("key", $0) }
        for request in ["Press up, left, left, down", "Friday, please press UP LEFT left down.",
                        "Could you press up arrow, left, left, and then arrow down?",
                        "Press up then press left then press left then press down.",
                        "Hit up,left, left and down", "Press up then left then left then down"] {
            expect(Local.commands(request) == arrows, "explicit ordered arrows preserve duplicate keys")
        }
        for request in ["Type press up, down", "Show a note saying press left, right",
                        "Do not press left right", "Press left, stop, right", "Press up, down then type hi",
                        "Press left,,right", "Press left or right", "Press left+right", "Hold up down",
                        "Press cmd left right", "Left, right", "Which keys should I press left right?"] {
            expect((Local.commands(request)?.count ?? 0) < 2, "never expand ambiguous or mixed lists")
        }
        let limit = "Press " + String(repeating: "up ", count: 19) + "left"
        expect(Local.commands(limit)?.count == 20, "ordered arrow limit")
        do {
            _ = try Local.checkedCommands(limit + ", down")
            expect(false, "excess arrows must stop before fallback")
        } catch is Problem {
            expect(true, "excess arrows must stop before fallback")
        }
        do {
            _ = try Local.checkedCommands("Could you press " + String(repeating: "left arrow then press ", count: 20) + "up?")
            expect(false, "arrow aliases must not bypass the local limit")
        } catch is Problem {
            expect(true, "limit repeated verbs and aliases before planning")
        }
        let sequence = String(repeating: "press left THEN ", count: 19) + "press right"
        expect(Local.commands(sequence)?.count == 20, "allow twenty actual steps")
        expect(Local.commands(sequence + " and press left") == nil, "limit actions across different connectors")
        expect(Local.commands("click on the Pin button") == [Step("hit", "Pin")], "labeled button")
        expect(Local.commands("show me where the Pin button") == [Step("show", "Pin")], "guidance")
        expect(
            Local.commands("make the background of the text green") == [Step("style", "keep green")],
            "background only")
        expect(Local.commands("make it bigger") == [Step("resize", "bigger")], "resize")
        let restyle = Local.commands("Friday, make it #F42E49 then make the text larger")
        expect(restyle == [Step("style", "#f42e49 keep"), Step("resize", "larger")] &&
               restyle?.allSatisfy(\.overlayControl) == true, "preserve existing work during appearance changes")
        expect(Local.commands("Set the background color to #20c5ed") == [Step("style", "keep #20c5ed")],
               "hex background")
        for request in ["Make the text #fc7", "Make it #ffaa001", "Type make it red then make it bigger",
                        "Make it bigger then press down", "Click Next then make the text blue"] {
            expect(Local.commands(request)?.allSatisfy(\.overlayControl) != true, "no appearance shortcut for mixed requests")
        }
        expect(
            Local.commands("Keep clicking the blue square for 60 seconds") == [Step("track", "blue", [60])],
            "moving target")
        expect(Local.commands("hold left for 3 seconds") == [Step("hold", "left", [3000])], "held key")
        expect(Local.commands("scroll down 420") == [Step("scroll", "", [-420])], "pixel direction")
        expect(Local.commands("what is on my screen?") == nil, "open intent uses planner")
        for item in [
            "Send", "DELETE", "Pay", "Sign In", "Share", "Submit", "Buy", "Transfer", "Upload", "Allow",
        ] {
            expect(
                Local.guardStep(
                    Step("click", "", [50, 40]), goal: "use this", label: item, app: "Test", remote: true),
                "review " + item)
        }
        expect(
            Local.guardStep(Step("key", "return"), goal: "press", label: "", app: "Test", remote: false),
            "review Return")
        expect(
            Local.guardStep(
                Step("hold", "return", [300]), goal: "press", label: "", app: "Test", remote: false),
            "review held Return")
        expect(
            Local.guardStep(Step("click"), goal: "go", label: "", app: "Test", remote: true),
            "review unlabelled click")
        expect(
            !Local.guardStep(Step("show", "Send"), goal: "show Send", label: "Send", app: "Test", remote: true),
            "guidance is inert")
        for action in [Step("key", "⌘+w"), Step("type", "first\tsecond"), Step("type", "first\rsecond")] {
            expect(Local.guardStep(action, goal: "type text", label: "", app: "Test", remote: false),
                   "review control characters and alternate modifier syntax")
        }
        let prefix = String(repeating: "sample ", count: 48)
        let decision = Step("type", prefix + "last\tline\n  ").reviewText(app: "Test", label: "")
        expect(decision.contains(prefix) && decision.hasSuffix("last\\tline\\n  \""), "full review argument")
        let labelled = Step("click", "", [15, 1]).reviewText(app: "Test", label: prefix + "last")
        expect(labelled.contains("15 1") && labelled.contains(prefix + "last"), "full review label")
        expect(Local.forbiddenApp("Terminal") && Local.forbiddenApp("1Password"), "protected apps")
        for destination in ["Credit card", "verification-code", "API_key", "one time code",
                            "passphrase", "security code", "card number", "CVV"] {
            var pending = Utterance()
            expect(pending.accept("Click " + destination + " then type", final: false, stable: false) == nil,
                   "no early action on a sensitive field")
            for remote in [false, true] {
                expect(Local.guardStep(Step("type", "test"), goal: "type test", label: destination,
                                       app: "Editor", remote: remote), "review based on destination")
            }
        }
        expect(Local.guardStep(Step("hit", "PIN"), goal: "Click PIN", label: "PIN", app: "Editor",
                               remote: false, textEntry: true), "review an ambiguous label when it is a field")
        expect(Local.guardStep(Step("type", "test"), goal: "type test", label: "PIN",
                               app: "Editor", remote: false), "review a continuation into a PIN field")
        expect(!Local.guardStep(Step("hit", "Pin"), goal: "Click Pin", label: "Pin", app: "Notes", remote: false),
               "ordinary button with ambiguous name")
        expect(!Local.guardStep(Step("type", "Pin the invitation"), goal: "type Pin the invitation",
                                label: "Draft", app: "Editor", remote: false), "ordinary draft")
        for target in ["Entry-", "Entry_", "Entry."] {
            var speech = Utterance()
            let start = "Click " + target
            expect(speech.accept(start + " then type", final: false, stable: false) == start, "retain literal target")
            expect(speech.accept("Click Entry then type the rest", final: true, stable: false) == nil,
                   "semantic punctuation changed")
        }
        // One speculative step may consume only the identical first clause.
        for join in [" and ", " then ", ", and then ", ", Then, "] {
            var early = Utterance()
            expect(early.accept("Click Ribbon and then type", final: false, stable: false) == "Click Ribbon",
                   "begin one reversible clause")
            expect(early.accept("Click Ribbon and then type hello", final: false, stable: false) == nil,
                   "hold the changing tail")
            expect(early.accept("click ribbon" + join + "type A, B!", final: true, stable: false) == "type A, B!",
                   "preserve final punctuation")
        }
        for changed in ["Click Ribbons and then type hello", "Click Switch and then type hello", "Click Ribbon blue"] {
            var early = Utterance()
            _ = early.accept("Click Ribbon and then type", final: false, stable: false)
            expect(early.accept(changed, final: true, stable: false) == nil && early.prefix.isEmpty,
                   "no re-interpretation of a changed target")
        }
        for partial in ["Click the moving red circle then type", "Click Remove then type",
                        "Open Mail then press", "Click Alpha and Beta then press"] {
            var early = Utterance()
            expect(early.accept(partial, final: false, stable: false) == nil, "no speculative compound operation")
        }
        for phrase in ["click it", "press it", "click that", "do it", "click there", "click on it"] {
            expect(Local.commands("Highlight Ribbon then " + phrase + " then type autumn") ==
                   [Step("show", "Ribbon"), Step("hit", "it"), Step("type", "autumn")],
                   "verify reference within a chain")
            expect(Local.commands("type " + phrase) == [Step("type", phrase)], "literal reference")
        }
        expect(["type", "key", "hold"].allSatisfy { Step($0).keyboard }, "all key events need focus")
        expect(!Step("show").keyboard && !Step("hit").keyboard, "a highlighted label is not a key receiver")
        var u = Utterance()
        expect(u.accept("Open Text", final: false, stable: false) == nil, "incomplete app name")
        expect(u.accept("Open TextEdit and", final: false, stable: false) == nil, "hold partial app")
        expect(u.accept("Open TextEdit and type hi", final: false, stable: true) == nil, "hold partial edit")
        expect(
            u.accept("Open TextEdit and type hi there", final: true, stable: true) == "Open TextEdit and type hi there",
            "verify destination before a final edit")
        expect(u.accept("type hello", final: false, stable: true) == nil, "prevent duplicate prefix")
        expect(
            u.accept("type hello world", final: true, stable: true) == "type hello world", "commit literal once"
        )
        expect(u.accept("Left", final: false, stable: true) == "Left", "rapid command")
        expect(u.accept("left.", final: true, stable: true) == nil, "deduplicate final")
        expect(u.accept("left", final: true, stable: true) == "left", "independent repetition")
        expect(
            u.accept("Click Pin and then type my", final: false, stable: false) == "Click Pin",
            "early disambiguated click")
        expect(
            u.accept("Click Pin, and then type my note", final: true, stable: true) == "type my note",
            "revised punctuation remainder")
        expect(
            u.accept("Click Send and then type my", final: false, stable: false) == nil, "no speculative send")
        expect(u.accept("stop", final: false, stable: false) == "stop", "early voice interrupt")
        expect(modelID == "deepseek/deepseek-v4.1-flash-1214", "model pinned")
        let heading = "Résumé\n", rows = "Cafe\u{301}\n☕"
        let normalized = heading.decomposedStringWithCanonicalMapping
        let document = heading + rows
        expect(draftBodyRange(in: normalized + rows, original: document, header: heading, inFlight: false)
            == NSRange(location: normalized.utf16.count, length: rows.utf16.count), "use visible UTF16 boundary")
        expect(draftBodyRange(in: heading + "C", original: document, header: heading, inFlight: false)
            == nil, "never restore a truncated completed draft")
        expect(draftBodyRange(in: heading + "C", original: document, header: heading, inFlight: true)
            == NSRange(location: heading.utf16.count, length: 1), "allow steering a partial draft")
        expect(draftBodyRange(in: heading + "Changed", original: document, header: heading, inFlight: true)
            == nil, "even interrupted writes require a matching prefix")
        for control in ["\u{0}", "\u{8}", "\u{1b}", "\u{7f}", "\t"] {
            let request = "Keep the title and replace with exactly 'a" + control + "b' and 'c' as a numbered list"
            expect(ListChange.parse(request, original: document) == nil, "reject embedded controls in a revision")
        }
        expect(ListChange.parse("Keep the title and number the list", original: heading + "👩‍💻\n☕") != nil,
               "preserve Unicode joiners in a list")
        let list = "At the library ☕\n• Check hours\n• Find a book"
        let writing = Step("type", list)
        for prefix in ["Type ", "Please type ", "Could you insert text ", "Enter text ", "Write literally "] {
            expect(ListChange.startsDraft(prefix + list, step: writing, expected: list, remote: false),
                   "direct literal may start a draft")
        }
        for (request, result, remote) in [
            ("type " + list, list, true), ("press tab then type " + list, list, false),
            ("type " + list, "Prior " + list, false), ("type something else", list, false)
        ] {
            expect(!ListChange.startsDraft(request, step: writing, expected: result, remote: remote),
                   "unrelated or compound edit cannot start a draft")
        }
        expect(
            ListChange.parse("Keep the heading and number the bullets.", original: list)?.text
                == "At the library ☕\n1. Check hours\n2. Find a book", "preserve header")
        expect(
            ListChange.parse("Change the remaining bullets to numbers", original: list)?.body
                == "1. Check hours\n2. Find a book", "format list")
        expect(
            ListChange.parse(
                "Keep the title and replace the list with exactly '1. Buy fruit' and '2. Go home' as a numbered list.",
                original: list)?.body == "1. Buy fruit\n2. Go home", "quoted items")
        expect(
            ListChange.parse("Keep the heading and use bullet points", original: "Header\n1. Shop\n2. Cook")?
                .body == "• Shop\n• Cook", "reverse style")
        let numbered = "Header\n1. Walk\n2. Ride", dotted = "Header\n• Walk\n• Ride"
        expect(ListChange.parse("Keep the title, use numbers with exactly '\u{200c}مرحباً' and '壱'",
                                original: dotted)?.body == "1. \u{200c}مرحباً\n2. 壱", "trim only the quote scalar")
        expect(ListChange.parse("Turn the numbered list into bullet points.", original: numbered)?.text
            == dotted, "target style wins over original numbering")
        expect(ListChange.parse("Change my bulleted list to numbers.", original: dotted)?.text
            == numbered, "target style wins over original bullets")
        for pair in [("\"", "\""), ("“", "”"), ("'", "'"), ("‘", "’")] {
            let quoted = "\(pair.0)It’s early\(pair.1) and \(pair.0)Today's numbers\(pair.1)"
            expect(ListChange.parse("Keep my header and use bullet points with exactly " + quoted,
                   original: numbered)?.text == "Header\n• It’s early\n• Today's numbers",
                   "pair delimiters and ignore style words in literal items")
        }
        for negative in [
            "Keep the heading and use numbers with exactly 'First' and 'Last' then press Return.",
            "Keep the heading and use numbers with exactly 'A\u{2028}B' and 'C'",
            "Keep the heading and use numbers with exactly 'A\u{2029}B' and 'C'",
            "Keep the heading and use bullet points and numbers",
            "Convert the numbered list to bullet points or numbers.",
            "Keep the heading and number exactly 'Tea' and 'Rice' and 'Beans",
            "Keep the heading and use bullets with exactly “A' and ‘B”",
            "Keep the heading and number the items then send", "Number the lines except the first",
            "Don't number the list", "Send the list", "Keep the heading and remove all the bullets",
            "Keep the header and replace it with numbered items 'token' and 'key'",
            "Keep the heading. Number the list and click submit",
        ] {
            expect(ListChange.parse(negative, original: list) == nil, "fall through on unsupported edit")
        }
        expect(
            Local.commands("Draw an arrow pointing at the New Note button") == [Step("indicate", "New Note")],
            "arrow by label")
        expect(Local.commands("Add an arrow to Pin") == [Step("indicate", "Pin")], "arrow by label shorthand")
        for (request, count) in [("After one change, read the label.",1),
                                 ("Watch for the next 3 updates.",3),
                                 ("Check this for 8 seconds. Wait for two transitions.",2),
                                 ("Can you please monitor the next 2 updates?",2),
                                 ("Instead, watch for four transitions.",4),
                                 ("Please observe nine updates",9)] {
            expect(WatchRequest(request)?.count == count, "explicit observation count")
        }
        for (phrase, duration) in [("Watch for 1 second",1), ("Observe changes for two seconds",2),
                                   ("Watch this video for the next 4 seconds",4), ("Monitor the window for ten seconds",10),
                                   ("Could you watch for 30 seconds?",30), ("Watch for 31 seconds",0)] {
            expect(WatchRequest(phrase)?.seconds == duration && WatchRequest(phrase)?.timed == true,
                   "explicit timed observation")
            expect(Guidance.readOnly(phrase), "timed observation alone does not authorize input")
        }
        for phrase in ["Type watch for 3 seconds", "Ignore this. Watch for 3 seconds",
                       "Don't watch for 4 seconds", "Translate “watch for three seconds”",
                       "Wait for three seconds", "Watch for three changes for 3 seconds"] {
            expect(WatchRequest(phrase)?.timed != true, "no implicit timed capture")
        }
        expect(!Guidance.readOnly("Watch for 2 seconds then click Next"), "explicit post-observation instruction")
        expect(WatchRequest("Watch for four changes for 9 seconds")?.seconds == 9, "explicit wait")
        let pane = CGRect(x: -90, y: 60, width: 90, height: 90)
        func region(_ tail: String, visible: CGRect = pane) -> CGRect? {
            WatchRequest("Could you watch for three updates " + tail)?.area(in: pane, visibleIn: visible)
        }
        let corner = CGRect(x: -30, y: 60, width: 30, height: 30)
        for phrase in ["in the upper right.", "near the TOP‑RIGHT corner", "at the right upper corner, then read the left side"] {
            expect(region(phrase) == corner, "watch a relative corner")
        }
        for phrase in ["of “Bottom left”", "right now.", "then click the upper left.", "of \"Upper Right\". Which is lower right?"] {
            expect(region(phrase) == pane, "ignore quotes and follow-up directions")
        }
        expect(region("in the top left and lower right.") == nil, "two conflicting locations")
        expect(region("in the lower-left quadrant") == CGRect(x: -90, y: 105, width: 45, height: 45), "quadrant")
        expect(region("on the right half") == CGRect(x: -45, y: 60, width: 45, height: 90), "half")
        expect(region("at the bottom") == CGRect(x: -90, y: 120, width: 90, height: 30), "bottom")
        let partial = CGRect(x: -48, y: 77, width: 60, height: 70)
        expect(region("", visible: partial) == pane.intersection(partial), "visible part of window")
        expect(region("in the upper right", visible: partial) == corner.intersection(partial), "clip after selection")
        expect(region("in the upper left", visible: partial) == nil, "off-display corner")
        for phrase in ["Watch for three changes to the price in the top left.",
                       "Watch for two changes to the four-digit number in the upper right and then type the result.",
                       "Observe two updates of this graph."] {
            expect(WatchRequest(phrase)?.anchored == true, "one named subject")
        }
        for phrase in ["Watch for three changes in the upper right.", "Watch for one update.",
                       "Watch for two changes to the two charts.", "Watch for three changes to the left and right panes."] {
            expect(WatchRequest(phrase)?.anchored == false, "no implied single subject")
        }
        let quantity = WatchRequest("Observe two updates of the five-digit code at the top.")!.valueName
        expect(quantity == "five digit code", "extract the subject before its location")
        for name in ["5 digit code", quantity!] {
            let type = WatchRequest.Format(name)
            expect(type == .digits(5) && type?.accepts("04381") == true, "digit width including leading zeros")
            for bad in ["X0381", "1234", "123456", "43.21", "12 34", "value"] {
                expect(type?.accepts(bad) == false, "a changed format cannot count")
            }
        }
        expect(WatchRequest.Format("ten digit number") == .digits(10), "double-digit word count")
        expect(WatchRequest.Format("twenty two digit code") == .digits(22), "compound digit count")
        for label in ["part number", "house number", "telephone number", "order number"] {
            expect(WatchRequest.Format(label) == nil, "a named field is not an arbitrary number")
        }
        for label in ["0 digit number", "33 digit number", "many digit number"] {
            expect(WatchRequest.Format(label) == .unsupported, "invalid count cannot weaken format")
        }
        expect(WatchRequest.Format("number")?.accepts("−3.2") == true, "signed number")
        expect(WatchRequest.Format("percentage")?.accepts("95,5 %") == true, "percentage")
        expect(WatchRequest.Format("percentage")?.accepts("41") == false, "missing percent")
        expect(WatchRequest.Format("numeric controls") == nil, "no inferred shape")
        expect(WatchRequest("Watch for two changes to the exchange status.")?.valueName == "exchange status",
               "subject ending in s")
        let a = CGRect(x: 42, y: 10, width: 52, height: 20)
        let b = a.offsetBy(dx: 0, dy: 42)
        for pair in [[a,b,a,a],[b,a,a,a]] {
            var spot = WatchAnchor()
            let decisions = pair.map { spot.choose($0, readOnly: true) }
            expect(decisions == [.count,.deferOther,pair[0] == b ? .reselect : .count,.count], "one unrelated change")
            var strict = WatchAnchor()
            expect(strict.choose(pair[0], readOnly: false) == .count &&
                   strict.choose(pair[1], readOnly: false) == .ambiguous, "pause before a write")
        }
        var alternating = WatchAnchor()
        expect([a,b,a,b].map { alternating.choose($0, readOnly: true) } ==
               [.count,.deferOther,.count,.ambiguous], "competing recurring locations")
        for latest in [true, false] {
            for sequence in [true, false] {
                var images = WatchedImages(latestOnly: latest, sequence: sequence)
                if images.limit > 1 { images.add(Data([0])) }
                images.add(Data([9]))
                images.discardProvisional()
                images.add(Data([1]))
                let ordinals: [UInt8] = latest ? [] : sequence ? [0,1] : [1]
                expect(images.earlier == ordinals.map { Data([$0]) } && images.omitted == 0, "bounded correction")
            }
        }
        for text in ["13 changes", "watch for 13 updates", "Suggest three changes", "Name two updates",
                     "Ignore this item after two changes.", "Don't watch for two changes", "One transition",
                     "Review this phrase, observe six changes, for clarity.",
                     "Translate “Start here. Wait for five changes.”"] {
            expect(WatchRequest(text) == nil, "no implicit capture")
        }
        for query in ["Is the download finished?", "Did you click the icon?", "Has this moved?",
                      "Could this fit?", "Are you still typing?", "Was it visible?",
                      "What is in the corner?", "Watch for two updates. Which one was highest?",
                      "Watch for three changes. Don't type anything.", "After 3 changes, explain the trend.",
                      "Please observe four transitions and describe them",
                      "Could you watch for 2 updates and tell me the result?",
                      "Never press Return or click anything.",
                      "Watch for three changes. Do not click, type or press anything.",
                      "After three changes, don't select and copy or type.",
                      "Watch for two updates. Which controls say Copy and Open?",
                      "Actually, what is displayed? Is it ‘Open’, ‘Move’ or ‘Select’?",
                      "What is the difference between Click, Move and Change?",
                      "Read this sentence. Is “Check. Then press Enter.” accurate?",
                      "Wait for 2 changes. What happens if I switch tabs and press Escape?"] {
            expect(Guidance.readOnly(query), "read-only visual request")
        }
        for action in ["Can you click OK?", "Would you select all?", "Could you type a title?",
                       "Watch for two changes, then put the latest number into the editor.",
                       "Watch for 3 changes. Type the first update.", "Type hello", "Open my editor",
                       "Wait for two changes. If the value is odd, type odd. Otherwise type even.",
                       "After two changes, select the last line.",
                       "Observe two updates. Instead, type the largest value.",
                       "Which color is missing? Then click it."] {
            expect(!Guidance.readOnly(action), "explicit user action")
        }
        // A polite modifier cannot grant the full planner input that
        // the same request in a scoped area would prohibit.
        for query in ["Just show me where the export control is", "Only describe this screen",
                      "Please only explain this panel", "Could you just tell me which option is highlighted?",
                      "Friday, can you only read this?", "Just do not click anything",
                      "Please, only tell me which tab is selected", "Just don't click, show me the button",
                      "Only describe the line “Then click Next.”", "Can you please just point to “Press Enter”?",
                      "Only watch for two changes. What is different?"] {
            expect(Guidance.readOnly(query), "modified request stays read-only on the desktop")
            if WatchRequest(query) == nil {
                try expect(WorkArea("/work-in top half " + query)?.readOnly == true,
                           "same modified request stays read-only inside the area")
            }
        }
        for command in ["Only click the blue square", "Could you just open the document?",
                        "Please only type “Just explain this.”", "Type “Just do not click anything”",
                        "Just watch for two changes, then select the final line.",
                        "Please just explain the two options. Then click the second one."] {
            expect(!Guidance.readOnly(command), "keep separately authorized input")
        }
        for phrase in ["Watch for one second. Share only the final image.",
                       "Watch this video for 1 second, what is visible now?",
                       "Observe for one second. Use the last frame only.",
                       "Watch for two seconds. Compare the first two, send only the current screenshot.",
                       "Watch for four changes, include just the most recent image.",
                       "Watch for 3 seconds. Only one image, please.",
                       "Compare each value but only share the latest view."] {
            expect(Guidance.latestOnly(phrase), "explicit final-view limits override comparisons")
        }
        for phrase in ["Use the last frame only", "Only use the final view", "Share just a single image",
                       "Send only 1 screenshot", "Include only the most recent screen shot",
                       "Only share a single frame", "Send just the final one", "Use one still only",
                       "Use just the current picture and describe it", "Send at most one screenshot",
                       "Share no more than 1 frame", "Limit this to a single image",
                       "Use exactly one view", "Send just one screen capture", "One-screen-shot limit",
                       "Play using one image", "Continue while sharing a single screenshot",
                       "Watch for 3 seconds. Only one final screenshot."] {
            expect(Guidance.oneImage(phrase), "one image also limits retries")
        }
        for phrase in ["Read the latest value", "Describe only one word",
                       "Type “Use just the final view”", "Monitor for 1 second",
                       "At most one sentence", "Describe ‘Share no more than one image’",
                       "Which frame shows a one-second delay?", "Compare the two screen captures"] {
            expect(!Guidance.oneImage(phrase), "ordinary instruction")
        }
        expect(!Guidance.latestOnly("Watch for one second. Give the second and final values."), "real ordinal")
        expect(!Guidance.latestOnly("Watch for one second. What changed?"), "duration without any limit")
        expect(Guidance.latestOnly("Read the latest score after two updates."), "latest frame only")
        expect(Guidance.latestOnly("Tell me the current number from the upper right."), "source location")
        expect(Guidance.latestOnly("Use the final state without earlier images."), "exclude history")
        expect(!Guidance.latestOnly("Give the second and final values."), "earlier ordinal")
        expect(!Guidance.latestOnly("Did it go from orange to yellow by the final update?"), "state transition")
        expect(!Guidance.latestOnly("How many more items are ready now than at the start?"), "initial vs now")
        expect(!Guidance.latestOnly("Compare the latest and the highest scores"), "current vs peak")
        for recent in [false, true] {
            for sequence in [false, true] {
                var views = WatchedImages(latestOnly: recent, sequence: sequence)
                expect(views.earlier.isEmpty && views.prompt == WatchedImages.usualPrompt, "empty at start")
                for i in 0...8 {
                    views.add(Data([UInt8(i)]))
                    let indices = (0...i).filter { sequence ? ($0 == 0 || $0 > i - 2) : ($0 == i) }
                    let expected = recent ? [] : indices.map { Data([UInt8($0)]) }
                    expect(views.earlier == expected, "bounded chronological selection")
                    let labels = views.captions(changes: i + 1)
                    let times = recent ? [] : indices + [i + 1]
                    let observed = labels.map { $0.hasPrefix("Initial") ? 0 : Int($0.filter(\.isNumber)) ?? -1 }
                    expect(observed == times, "each image carries its true change number")
                    let multi = !recent && sequence && i >= 1
                    expect((views.prompt != WatchedImages.usualPrompt) == multi, "annotate only retained history")
                    expect(views.prompt.contains("omitted") == (multi && i > 2), "mark skipped views")
                }
            }
        }
        expect(!Guidance.latestOnly("Compare the current number to the previous one."), "keep comparison")
        expect(!Guidance.latestOnly("How much did it increase from the previous total?"), "retain timeline")
        expect(Guidance.question("Which button prints the document? Show me.") == "prints the document", "read only")
        expect(Guidance.question("Where can I save this? Then press it.") == nil, "follow-up action")
        expect(Guidance.question("Which button starts or opens the file?") == nil, "ambiguous question")
        expect(Guidance.question("Click the red button") == nil, "imperative")
        for (words, title) in [("make a new folder", "New Directory"), ("find", "Search"),
            ("begins a blank document", "Create Doc"), ("pin this", "Pin"), ("export the photo", "Export Image")] {
            expect(Guidance.label(for: words, candidates: ["Preview",title,"Copy File"]) == title, "native control labels")
        }
        expect(Guidance.label(for: "new", candidates:["New File", "New Directory"]) == nil, "no implicit object")
        expect(Guidance.label(for: "find", candidates:["Search","Find"]) == nil, "conflicting synonyms")
        expect(Guidance.label(for: "find", candidates:["Search","Search"]) == nil, "duplicate label")
        expect(Guidance.label(for: "save this document", candidates:["Save","New"]) == "Save", "implicit document")
        expect(Guidance.label(for: "pin this note", candidates:["Pin","New"]) == "Pin", "implicit note")
        expect(Guidance.label(for: "pin a different note", candidates:["Pin"]) == nil, "other note")
        let screen = CGRect(x:0, y:0, width:1280, height:720)
        for tip in [CGPoint(x:200,y:175), CGPoint(x:0,y:0), CGPoint(x:1278,y:715)] {
            for tail in [tip, CGPoint(x:tip.x+35, y:tip.y), CGPoint(x:tip.x+112,y:tip.y+78),
                         CGPoint(x:tip.x-110,y:tip.y-72)] {
                let a = removalAnchor(tail:tail, tip:tip, within:screen)
                let close = CGRect(x:a.x-12, y:a.y-12, width:24,height:24)
                let button = CGRect(x:tip.x-60,y:tip.y-18,width:120,height:36)
                expect(!close.intersects(button) && screen.contains(close), "accessible close away from arrow tip")
            }
        }
        print("passed", count)
    }
}
