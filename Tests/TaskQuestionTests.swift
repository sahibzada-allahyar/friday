import AppKit
import CoreImage
import Foundation

/// No windows, input events, screen capture, speech engine, sockets or credentials.
private func fail(_ what: String) -> Never {
    FileHandle.standardError.write(Data("FAIL \(what)\n".utf8))
    exit(1)
}
private func check(_ passed: Bool, _ what: String) {
    if !passed { fail(what) }
}
// No window or desktop access. Substitute only the final conversion to screen coordinates.
@MainActor private final class AnswerProbe: OverlayPaint {
    var shown = true
    override func answerFrame(_ rect: CGRect) -> CGRect? {
        shown ? rect.offsetBy(dx: -800, dy: 270) : nil
    }
}

@MainActor private func answerAccessibility() {
    let view = AnswerProbe(frame: CGRect(x: 0, y: 0, width: 640, height: 480))
    let box = CGRect(x: 60, y: 110, width: 230, height: 60)
    func mark(_ kind: String, _ text: String, _ frame: CGRect) -> OverlayMark {
        OverlayMark(op: kind, a: .zero, b: .zero, bounds: frame, text: text)
    }
    func children() -> [NSAccessibilityElement] {
        view.accessibilityChildren() as? [NSAccessibilityElement] ?? []
    }
    func gone(_ node: NSAccessibilityElement) -> Bool {
        !node.isAccessibilityElement() && node.accessibilityValue() == nil && node.accessibilityFrame() == .zero
    }
    let reply = mark("reply", "Playback position • 25.0%", box)
    let detached = OverlayPaint(frame: view.frame)
    detached.marks = [reply]
    check(!detached.isAccessibilityElement() && detached.accessibilityChildren()?.isEmpty == true, "unattached answer")
    view.marks = [mark("note", "Annotation", box), mark("arrow", "Label", box)]
    check(children().isEmpty && !view.isAccessibilityElement(), "decorations are not replies")
    view.marks.append(reply)
    guard let old = children().first else { fail("inaccessible reply") }
    check(view.window == nil && view.subviews.isEmpty && !view.acceptsFirstResponder, "no new input surface")
    check(old.accessibilityRole() == .staticText && old.accessibilityValue() as? String == reply.text &&
          old.accessibilityFrame() == box.offsetBy(dx: -800, dy: 270), "reply role, text or coordinates")
    check(old.isAccessibilitySelectorAllowed(#selector(NSAccessibilityElement.accessibilityValue)) &&
          !old.isAccessibilitySelectorAllowed(#selector(NSAccessibilityElement.setAccessibilityValue(_:))) &&
          !old.isAccessibilitySelectorAllowed(#selector(NSAccessibilityElement.setAccessibilityFocused(_:))) &&
          !old.isAccessibilitySelectorAllowed(#selector(NSAccessibilityElement.accessibilityPerformPress)),
          "read-only answer")
    view.question = mark("question", "Still working", box.offsetBy(dx: 0, dy: 80))
    guard let question = children().last else { fail("missing question") }
    check(children().count == 2 && children().first === old &&
          question.accessibilityValue() as? String == "Still working" &&
          view.accessibilityChildrenInNavigationOrder()?.count == 2, "independent answers")
    view.marks = [mark("reply", "Updated", box)]
    guard let update = children().first else { fail("missing update") }
    check(gone(old) && update.accessibilityValue() as? String == "Updated" && children().last === question,
          "superseded answer retained")
    view.isHidden = true
    check(children().isEmpty && gone(update) && gone(question), "hidden view")
    view.isHidden = false
    view.shown = false
    check(view.accessibilityVisibleChildren()?.isEmpty == true && gone(update) && gone(question), "hidden panel")
    view.shown = true
    view.question = nil
    check(gone(question) && children().count == 1 && children().first === update, "question dismissal")
    view.marks.removeAll()
    check(gone(update) && children().isEmpty && !view.isAccessibilityElement(), "reply dismissal")
    view.marks = [mark("reply", "Offscreen", box.offsetBy(dx: 900, dy: 0))]
    check(children().isEmpty, "offscreen answer")
    view.marks = [mark("reply", "Hidden", box.offsetBy(dx: 579, dy: 0))]
    check(children().isEmpty, "only a border on screen")
    view.marks = [reply]
    guard let fresh = children().first else { fail("reinserted reply") }
    check(gone(old) && !view.isAccessibilitySelectorAllowed(#selector(NSAccessibilityElement.accessibilityPerformPress)),
          "old element revived or group can press")
    view.alphaValue = 0
    check(children().isEmpty && gone(fresh), "transparent view")
    view.alphaValue = 1
    view.question = mark("question", "Covered", box)
    check(children().count == 1 && children().first === fresh, "covered question exposed")
    view.marks = []
    check(children().first?.accessibilityValue() as? String == "Covered", "uncovered question lost")
    view.question = nil
    let long = String(repeating: "row\n", count: 14) + "last row"
    view.marks = [mark("reply", long, box)]
    guard let excerpt = children().first?.accessibilityValue() as? String else { fail("missing excerpt") }
    check(excerpt.hasSuffix("…") && excerpt.hasPrefix("row") && !excerpt.contains("last row"),
          "hidden overflow exposed")
    view.marks = [mark("reply", long, CGRect(x: 60, y: 40, width: 230, height: 400))]
    check(children().first?.accessibilityValue() as? String == long, "lost full reply after reflow")
}

@MainActor private func wait(_ label: String, until ready: () -> Bool) async throws {
    let deadline = clockMS() + 2500
    while !ready() {
        if clockMS() >= deadline { fail("Timed out: " + label) }
        try await delay(3)
    }
}

private let display = CGRect(x: -72, y: -28, width: 80, height: 60)
private let window = CGRect(x: -64.9, y: -22.9, width: 57.8, height: 49.8)
private let scope = CGRect(x: -60, y: -20, width: 48, height: 44)

private func image(_ number: Int = 1, changed: Int = -1) -> Frame {
    var result: CVPixelBuffer?
    check(CVPixelBufferCreate(nil, 160, 120, kCVPixelFormatType_32BGRA, nil, &result) == 0, "allocate")
    let buffer = result!
    check(CVPixelBufferLockBaseAddress(buffer, []) == 0, "lock")
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    let base = CVPixelBufferGetBaseAddress(buffer)!, stride = CVPixelBufferGetBytesPerRow(buffer)
    for y in 0..<120 {
        let row = base.advanced(by: y * stride).assumingMemoryBound(to: UInt32.self)
        for x in 0..<160 {
            let inside = (24..<120).contains(x) && (16..<104).contains(y)
            row[x] = inside ? (y < 60 ? 0xffff0000 : 0xff0000ff) : 0xff00ff00
            if y == 31 && changed == x { row[x] ^= 1 }
        }
    }
    return Frame(buffer: buffer, rect: display, number: number, ms: clockMS())
}

@MainActor private final class Fixture {
    var now = image()
    var bounds = window
    var authorized = true
    var busy = false
    var secure = false
    var denyWindowAt = Int.max
    var beforeSend: ((Frame) -> Frame)?
    var responseImages: Int? = 1
    var windowChecks = 0
    var sent = 0
    var spend = 0.0
    var visible: String?
    var answers = [String]()
    var channel: AsyncThrowingStream<Router.Update, Error>.Continuation?
    lazy var questions = TaskQuestions { [weak self] text in
        self?.visible = text
        if let text { self?.answers.append(text) }
    }

    func start(frames: (() throws -> Frame?)? = nil) {
        questions.inspect("Which section is selected?", scope: scope, window: { [self] in
            windowChecks += 1
            guard !secure, windowChecks < denyWindowAt else { throw CancellationError() }
            if windowChecks == 2, let beforeSend { now = beforeSend(now) }
            return bounds
        }, current: { [self] in
            guard authorized else { throw CancellationError() }
            if let frames { return (try frames(), -.infinity) }
            if busy {
                // Delayed frame delivery during a continuous stream of input.
                // Every frame predates the latest dispatch, even after the ask.
                let time = clockMS()
                // Each complete capture has a new counter and presentation time.
                now = Frame(buffer: now.buffer, rect: now.rect, number: now.number + 1, ms: time - 45)
                return (now, time - 5)
            }
            now.confirmedMS = clockMS()
            return (now, -.infinity)
        }, send: { [self] prompt, jpeg in
            check(prompt.hasSuffix("Which section is selected?"), "missing question")
            check(CIImage(data: jpeg)?.extent.size == CGSize(width: 96, height: 88), "wrong shared image")
            if let responseImages {
                let start = clockMS()
                let request = questions.requested(images: responseImages)
                let still = responseImages == 1
                let expected = still ? 6_000.0 : 9_000.0
                check(request.mode == (still ? .desktop : .temporalQuestion) &&
                      request.deadline >= start + expected && request.deadline <= clockMS() + expected,
                      "incorrect question transport or deadline")
            } else { questions.requested() }
            sent += 1
            let stream = AsyncThrowingStream<Router.Update, Error>.makeStream()
            channel = stream.continuation
            return stream.stream
        }, charge: { [self] in spend += $0 })
    }
    func finish() {
        channel?.yield(.init(cost: 0.01))
        channel?.yield(.init(step: Step("say", "Inventory")))
        channel?.yield(.init(step: Step("done")))
        channel?.finish()
    }
}

@main @MainActor private struct TaskQuestionTests {
    static func replayScope() {
        let status = "What are you doing?"
        let text = "Type Here is a list"
        let question = "What is the number?"
        let spec: [String: Any] = ["expectedQuestion": question, "spokenQuestion": false]
        let start: [[String: Any]] = [["audio": "sample", "at": 10], ["text": text, "at": 50],
                                      ["text": "/ask " + question, "at": 100]]
        for extra in ["Look at another window", "What are you doing? Then click Save", "Stop", "/ask New"] {
            check(SnapshotReplay(spec, start + [["text": extra, "at": 150]]) == nil, "invalid extra replay step")
        }
        for progress in [false, true] {
            let events = progress ? start + [["text": status, "at": 150]] : start
            guard let gate = SnapshotReplay(spec, events) else { fail("test scope") }
            check(gate.permits(text, source: "typed", active: false), "initial text")
            check(!gate.permits(status, source: "typed", active: true), "premature progress")
            check(gate.permits("/ask " + question, source: "typed", active: true), "first question")
            check(!gate.permits(status, source: "voice", active: true), "unexpected voice change")
            check(!gate.permits("/status", source: "typed", active: true), "different question")
            check(gate.permits(status, source: "typed", active: true) == progress, "progress permission")
            check(!gate.permits(status, source: "typed", active: true), "repeated progress")
            check(!gate.permits("/ask " + question, source: "typed", active: true), "repeated image")
            check(!gate.authorized, "input should not authorize a transmission")
        }
    }

    static func routing() {
        for text in ["/status", "Task status.", "What’s happening?", "what is happening right now?"] {
            check(TaskQuestion(text) == .status, text)
        }
        for text in ["actually do something else", "click the chart", "what changed?", "type /ask stop",
                     "stop", "what's happening then type hi", "right", "go faster", "open the report"] {
            check(TaskQuestion(text) == nil, "ordinary steering was diverted: " + text)
        }
        for question in ["What is happening?", "What are you doing?", "What’re you working on?",
                         "How far along are you?", "What are you currently working on right now?"] {
            let idle: TaskQuestion? = question == "What is happening?" ? nil : .status
            check(TaskQuestion(question, active: false) == idle, "idle routing " + question)
            for prefix in ["", "While you work, ", "Keep going. ", "Hey, FRIDAY. ", "Friday, keep going. "] {
                check(TaskQuestion(prefix + question) == .status, "local progress only " + prefix + question)
            }
        }
        for text in ["What are you doing with the image?", "What are you doing? Stop now.",
                     "Tell me what you are working on then type a title", "Type What are you doing?",
                     "What’s happening in the window?", "How far along is the transfer?"] {
            check(TaskQuestion(text) != .status, "diverted non-status instruction")
        }
        check(TaskQuestion("/ask What are you doing?") == .screen("What are you doing?"), "explicit screen request")
        for cue in ["While you work, ", "Please keep going. ", "While you’re doing that — ",
                    "Keep working! ", "While you are working: ", "FRIDAY, while you work, ",
                    "Hey Friday — please keep going, "] {
            for question in ["What changed?", "Which tab is active?", "Where is the marker?"] {
                check(TaskQuestion(cue + question) == .screen(question), "parallel question")
                check(TaskQuestion(cue + question, active: false) == .invalid, "no late desktop fallback")
            }
            for direction in ["type a word", "go faster", "open Calendar", "What changed? Then click Save."] {
                check(TaskQuestion(cue + direction) == nil && TaskQuestion(cue + direction, active: false) == nil,
                      "ordinary steering")
            }
            check(TaskQuestion(cue + "Stop now.") == .stop, "explicit interrupt")
            check(TaskQuestion(cue + "What is the password?") == .invalid, "sensitive request")
        }
        check(TaskQuestion("Type Keep working, what changed?") == nil, "literal text")
        check(TaskQuestion("Type Friday, keep going, what changed?") == nil, "literal address")
        check(TaskQuestion("Friday, what are you doing? Stop.") == .stop, "addressed interruption")
        check(TaskQuestion("Friday, screen question, where is “Friday” on the calendar?") ==
              .screen("where is “Friday” on the calendar?"), "preserve a quoted name in the question")
        check(TaskQuestion("Friday, /ask what changed?\n") == .invalid, "address cannot remove control characters")
        for cue in ["Keep going and ", "Please keep working, but ", "Friday, keep going. And "] {
            check(TaskQuestion(cue + "stop listening") == .mute, "mute without canceling work")
            check(TaskQuestion(cue + "could you stop now?") == .stop, "joined control")
            for other in ["type stop", "don’t stop", "press Stop", "mute the video", "“Stop now”", "what changed?"] {
                check(TaskQuestion(cue + other) == nil, "ordinary text or separate instruction")
            }
        }
        for count in [2, 20, 21] {
            let keys = Array(repeating: "up", count: count).joined(separator: ", ")
            check(TaskQuestion("/ask press " + keys) == .invalid, "rejected actions cannot become screen questions")
        }
        check(TaskQuestion("Keep going, what is open? Actually, stop.") == .stop, "later Stop wins")
        check(TaskQuestion("Keep going, where is the Stop button?") == .screen("where is the Stop button?"),
              "asking about a control is not using it")
        for cue in ["/ask ", "Screen question, ", "While you work, "] {
            for q in ["What is my password?", "What has changed locally?", "What is the API key?"] {
                check(TaskQuestion(cue + q) == .invalid, "private question should never request a crop")
            }
        }
        for cue in ["/ask ", "Screen question, ", "While you work, ", "Please keep going. "] {
            for text in ["Are both panels open?", "Is it ready?", "Has the chart updated?",
                         "Did you find it?", "Did the number change?", "Would that fit?", "Does it look centered?",
                         "Watch the animation for three seconds. Did the line move?",
                         "Observe for one second. What changed?", "Watch for two changes. Is it stable?"] {
                check(TaskQuestion(cue + text) == .screen(text), "question during work: " + text)
            }
            for text in ["Is it ready? Stop.", "What is the total? Actually, cancel.",
                         "Which one moved? Please stop now.", "Watch for two changes. Takeoff, pause."] {
                check(TaskQuestion(cue + text) == .stop, "interrupt in later clause: " + text)
            }
            for text in ["Did that work? Stop it now.", "Stop it now!", "Stop the action.", "Is this ready please stop now",
                         "Are these equal, stop immediately", "Is this ready, stop now", "Do they match — please stop", "Which moved? Then halt.",
                         "Is that 10\"? Actually, cancel.", "What changed? Mute. Stop."] {
                check(TaskQuestion(cue + text) == .stop, "control wins before sharing: " + text)
            }
            for text in ["Stop listening now", "Mute the microphone immediately", "Is it ready? Mute right now.",
                         "Please stop listening.", "Is it ready? Stop listening.", "Stop listening", "Did it move? Mute.", "Are we done, disconnect voice"] {
                check(TaskQuestion(cue + text) == .mute, "disconnect leaves the action running: " + text)
            }
            check(TaskQuestion(cue + "Did it actually stop?") != .stop, "indirect stop reference")
            for text in ["Did Takeoff stop?", "What does “Mute now” mean?", "Which says “Stop listening now”?",
                         "Where is the Stop it now button?", "Does this say “Stop it now!”?",
                         "Does this say “Please stop now”?", "Is this example.stop.com?", "What is the total at 3.25?", "Which says ‘Start, Stop’?",
                         "Could this stop working?", "Where is the Stop button?"] {
                check(TaskQuestion(cue + text) == .screen(text), "ordinary content: " + text)
            }
            check(TaskQuestion(cue + "What changed? Keep it private.") == .invalid, "explicit privacy")
            check(TaskQuestion(cue + "What changed? Keep this confidential.") == .invalid, "confidential question")
            let quote = "Where does it say “Ready. Stop.”?"
            check(TaskQuestion(cue + quote) == .screen(quote), "quoted command is data")
            check(TaskQuestion(cue + "Is my password visible?") == .invalid, "private answer")
        }
        for text in ["Can you click the chart?", "Would you type a title?", "Open a new window.",
                     "Are we done? Then click Send.", "Do this again.", "Has the bar moved? Press Tab."] {
            check(TaskQuestion("Keep going, " + text) == nil, "ordinary request: " + text)
        }
        check(TaskQuestion("/ask Stop button") == .screen("Stop button"), "bare UI label")
        check(TaskQuestion("What are you doing? Stop now.") == .stop, "interrupt after local progress")
        check(TaskQuestion("Keep going, are we done, then click Next") == .invalid, "ambiguous action")
        check(TaskQuestion("Keep going, is it ready? Actually use a larger font.") == .invalid, "mixed intent")
        for tail in ["is this ready?", "What does “Stop” mean?", "What changed? Do not stop.",
                     "Watch for three seconds. Which way did it move?", "What is my password?"] {
            check(TaskQuestion("While you work, " + tail, active: false) == .invalid, "late question stays local")
        }
        check(TaskQuestion("Keep going. Is it ready? Stop.", active: false) == .stop, "late Stop")
        check(TaskQuestion("Keep going and stop listening.", active: false) == .mute, "late mute")
        check(TaskQuestion("While you work, what are you doing?", active: false) == .status, "late local status")
        check(TaskQuestion("While you work, don't stop.", active: false) != .stop, "negated Stop")
        check(TaskQuestion("What changed?", active: false) == nil, "ordinary unprefixed question")
        check(TaskQuestion("Type Keep going. Stop.", active: false) == nil, "literal text")
        check(TaskQuestion("/ask What changed?", active: false) == .screen("What changed?"), "explicit ask")
        check(TaskQuestion("Type Screen question, is it done? Stop.") == nil, "literal text")
        let localTask = TaskProgress(phase: "Typing", localOnly: true)
        check(localTask.localAnswer(.screen("What changed?"), at: clockMS())?.contains("No screen question shared") == true,
              "suppressed concurrent question")
        check(localTask.localAnswer(.status, at: clockMS())?.contains("Typing") == true, "status is local")
        let limited = TaskProgress(phase: "Watching", imageRestricted: true)
        check(limited.localAnswer(.status, at: clockMS())?.contains("Watching") == true, "local progress during one image")
        check(limited.localAnswer(.screen("Read the badge"), at: clockMS())?.contains("No screen question shared") == true,
              "one-image task blocks concurrent side channels")
        check(TaskQuestion("/ask stop now") == .stop && TaskQuestion("screen question, cancel") == .stop, "Stop")
        check(TaskQuestion("/ask") == .invalid && TaskQuestion("/ask click now") == .invalid, "ambiguous")
        check(TaskQuestion("/ask why?\nTYPE unsafe") == .invalid, "multiline")
        check(TaskQuestion("/ask " + String(repeating: "a", count: 2001)) == .invalid, "size")
        var speech = Utterance()
        let prefix = "Screen question"
        check(speech.accept(prefix, final: false, stable: false) == nil, "partial speech")
        let heard = speech.accept(prefix + ", which summary is open?", final: true, stable: false)!
        check(TaskQuestion(heard) == .screen("which summary is open?"), "spoken route")
        check(TaskQuestion("Screen question. Which window is open?") == .screen("Which window is open?"),
              "punctuated question")
        check(TaskQuestion("Screen question — Stop now") == .stop, "punctuated interruption")
        check(TaskQuestion("Screen question.pdf") == nil, "filename")
        for active in [true, false] {
            for prefix in ["/ask", "Screen question", "Hey Friday, /ask"] {
                for dash in [" - ", "- "] {
                    check(TaskQuestion(prefix + dash + "Stop now", active: active) == .stop, "hyphen Stop")
                    check(TaskQuestion(prefix + dash + "Stop listening", active: active) == .mute, "hyphen mute")
                }
                for separator in ["：", ";", "?", "\u{200b}"] {
                    check(TaskQuestion(prefix + separator + "What changed?", active: active) == .invalid,
                          "unknown punctuation must not reach display planning")
                    check(TaskQuestion(prefix + separator + "Stop now", active: active) == .stop,
                          "Stop with unexpected punctuation")
                }
            }
        }
        for active in [false, true] {
            for prefix in ["Please /ask", "Friday, please /ask", "Friday - /ask", "Screen   question",
                           "Please screen question", "Keep going, /ask", "While you work, please /ask"] {
                check(TaskQuestion(prefix + " What changed?", active: active) == .screen("What changed?"),
                      "explicit scope even across task completion")
                check(TaskQuestion(prefix + " Stop now", active: active) == .stop, "explicit Stop")
                check(TaskQuestion(prefix + " What is my password?", active: active) == .invalid,
                      "private question cannot fall through")
                check(TaskQuestion(prefix + "：What changed?", active: active) == .invalid, "malformed cue")
                check(TaskQuestion("Type " + prefix + " What changed?", active: active) == nil, "literal text")
            }
        }
        for active in [true, false] {
            for query in ["Which item is selected?", "Is the text blue?", "Where is the Stop button?"] {
                check(TaskQuestion("/window " + query, active: active) == .window(query), "single-window request")
            }
            for rejected in ["/window", "/window:Which item?", "Please /window Which tab?",
                             "Friday, /window Which tab?", "Keep going, /window Which tab?",
                             "/window What is the passcode?", "/window Which tab? Keep this private.",
                             "/window Click Next", "/window What changed? Then press Tab.",
                             "/window Watch for three seconds. What changed?", "/window What?\nClick Next",
                             "/window What changed? " + String(repeating: "x", count: 2000)] {
                check(TaskQuestion(rejected, active: active) == .window(nil), "reject outside single snapshot scope")
            }
            check(TaskQuestion("/window What are you doing?", active: active) == .status, "progress stays local")
            check(TaskQuestion("/window What changed? Stop.", active: active) == .stop, "single-window Stop")
            check(TaskQuestion("/window:Stop", active: active) == .stop, "Stop wins over malformed cue")
            check(TaskQuestion("/window Stop listening", active: active) == .mute, "single-window mute")
            check(TaskQuestion("Type /window What changed?", active: active) == nil, "literal window command")
        }
        check(TaskQuestion("/asking for directions") == nil, "prefix is not a command")
        for command in ["ask", "window", "unknown"] {
            for prefix in ["", "Hey Friday, ", "Keep going, ", "Friday - please ", "\u{feff}", "“", "Friday:", "— "] {
                for slash in ["/", "//", "／", "∕", "/\u{200b}", "/ "] {
                    for suffix in ["Which item?", "_which item?", "s Which item?"] {
                        let text = prefix + slash + command + suffix
                        check(TaskQuestion.beginsSlashCommand(text), "unclaimed tool must not reach planner")
                        check(!TaskQuestion.beginsSlashCommand("Type " + text), "literal text lost")
                    }
                }
            }
        }
        for text in ["What is 1/2?", "Show me /window", "Please type /ask", "Open a/b", "https://example.com"] {
            check(!TaskQuestion.beginsSlashCommand(text), "ordinary slash in a request")
        }
        check(TaskQuestion("/ask -42 degrees?") == .screen("-42 degrees?"), "preserve negative quantity")
        check(TaskQuestion("/ask - “Stop now”") == .screen("“Stop now”"), "quoted control")
        check(TaskQuestion("/ask which summary is open?") == .screen("which summary is open?"), "typed route")
        for allowed in [true, false] {
            for (text, limit) in [
                ("What was visible before?", 1),
                ("Observe three updates to the size. What is the final width?", 1),
                ("Watch for one change. What is the difference?", allowed ? 2 : 0),
                ("Watch for two changes. Compare the first and second.", allowed ? 3 : 0),
                ("Watch for five changes. What was the initial state?", allowed ? 4 : 0),
                ("Watch for three changes. Ignore earlier views. Which code is shown?", 1),
            ] {
                check(TaskQuestions.imageLimit(text, allowSequence: allowed) == limit, "observation limit")
                check(TaskQuestion("/ask " + text) == .screen(text), "question route while working")
            }
        }
        var progress = TaskProgress(start: 300, phase: "Waiting for a plan")
        check(progress.summary(at: 1100).contains("0.8s • Waiting for a plan"), "pending planner")
        check(progress.localAnswer(.screen("What changed?"), at: 1100) == nil, "allow ordinary questions")
        let scoped = TaskProgress(start: 300, phase: "Updating drawing", textOnly: true)
        check(scoped.localAnswer(.status, at: 2500)?.contains("Updating drawing") == true, "text-only status")
        check(scoped.localAnswer(.screen("Read the title"), at: 2500)?.contains("No screen") == true,
              "keep a text-only task off the screen question path")
        progress.phase = "Typing"
        progress.completed += 2
        check(progress.summary(at: 1800).contains("1.5s • Typing • 2 steps"), "execution phase")
    }

    static func isolatedWindows() async throws {
        let app: pid_t = 81, assistant: pid_t = 101
        func row(_ owner: pid_t, _ id: CGWindowID, _ rect: CGRect, alpha: Double = 1) -> [String: Any] {
            [kCGWindowOwnerPID as String: owner, kCGWindowNumber as String: id, kCGWindowLayer as String: 0,
             kCGWindowBounds as String: rect.dictionaryRepresentation, kCGWindowAlpha as String: alpha]
        }
        func resolve(_ rows: [[String: Any]], area: CGRect = window) -> QuestionSurface? {
            QuestionSurface.visible(rows, owner: app, bounds: area, display: display, assistant: assistant)
        }
        let front = row(app, 91, window), behind = row(43, 92, display)
        let expected = QuestionSurface(id: 91, owner: app, bounds: window)
        check(resolve([front, behind]) == expected, "foreground over another app")
        // A capture accessory can appear only after the first verified read.
        // Its position depends on the actual window controls on this display.
        let controls = (0..<3).map { CGRect(x: -60 + $0 * 11, y: -19, width: 8, height: 8) }
        let accessory = CGRect(x: -61, y: -20, width: 32, height: 10)
        let badge = row(app, 102, accessory)
        func recheck(_ rows: [[String: Any]], buttons: [CGRect] = controls) -> QuestionSurface? {
            QuestionSurface.visible(rows, owner: app, bounds: window, display: display, assistant: assistant,
                bound: expected, accessory: { QuestionSurface.coversControls($0, on: window, buttons: buttons) })
        }
        check(resolve([badge, front]) == nil, "accessory cannot select an initial target")
        check(recheck([badge, front]) == expected, "verified title controls during capture")
        check(QuestionSurface.coversControls(accessory.insetBy(dx: -1, dy: -1),
                                            on: window, buttons: controls), "focus ring on title control")
        check(recheck([badge, row(app, 93, window)]) == nil, "replaced target")
        check(recheck([badge, badge, front]) == nil, "duplicate accessory")
        check(recheck([row(44, 102, accessory), front]) == nil, "foreign owner over controls")
        check(recheck([row(app, 91, accessory), front]) == nil, "reused target identity")
        check(recheck([badge, front], buttons: Array(controls.prefix(2))) == nil, "missing button")
        check(recheck([badge, front], buttons: Array(repeating: controls[1], count: 3)) == nil,
              "unverified repeated control")
        var distant = controls
        distant[2] = distant[2].offsetBy(dx: 12, dy: 0)
        check(!QuestionSurface.coversControls(accessory.union(distant[2]), on: window, buttons: distant),
              "widely separated buttons cannot define a title control cluster")
        check(recheck([row(app, 103, accessory.offsetBy(dx: 0, dy: 3)), front]) == nil,
              "a partial match is not a title-bar accessory")
        check(recheck([row(app, 103, accessory.insetBy(dx: -2, dy: -2)), front]) == nil,
              "a covering sheet cannot extend beyond the title controls")
        check(recheck([badge, row(44, 103, accessory), front]) == nil,
              "another layer at the same center still blocks the request")
        for scale: CGFloat in [0.75, 1, 1.5, 2] {
            let move = CGAffineTransform(translationX: 750, y: -300).scaledBy(x: scale, y: scale)
            check(QuestionSurface.coversControls(accessory.applying(move), on: window.applying(move),
                  buttons: controls.reversed().map { $0.applying(move) }), "translated and scaled title controls")
        }
        var observed = [CGPoint]()
        let overlay = row(90, 101, CGRect(x: -43, y: -19, width: 14, height: 4))
        let overlays = [row(91, 45, display), row(77, 4, display), overlay, front, behind]
        check(QuestionSurface.visible(overlays, owner: app, bounds: window, display: display,
            assistant: assistant, reachesWindow: { observed.append($0); return true }) == expected,
            "an invisible click-through surface does not block an owner-only view")
        check(observed == [CGPoint(x: window.midX, y: window.midY), CGPoint(x: -36, y: -17)],
              "check every distinct overlap")
        for rejected in observed {
            check(QuestionSurface.visible(overlays, owner: app, bounds: window, display: display,
                assistant: assistant, reachesWindow: { $0 != rejected }) == nil,
                "one interactive overlap must cancel")
        }
        check(resolve([row(assistant, 99, display), front]) == expected, "own feedback overlay excluded")
        check(resolve([row(45, 78, window, alpha: 0), front]) == expected, "transparent control")
        check(resolve([front, row(app, 89, window)]) == nil, "same-bounds documents are ambiguous")
        check(resolve([row(app, 9, window)]) != expected, "a replacement surface cannot reuse the same crop")
        check(resolve([row(82, 91, window)]) == nil, "wrong owner")
        check(resolve([row(app, 0, window)]) == nil, "invalid window number")
        check(resolve([row(app, 91, window.offsetBy(dx: 0.25, dy: 0))]) == nil, "moved quarter point")
        let clipped = window.offsetBy(dx: 16, dy: 0)
        check(resolve([row(app, 91, clipped)], area: clipped) == nil, "hidden beyond selected display")
        check(resolve([[:], front]) == nil, "unreadable covering geometry")
        // A simple display crop retains a one-pixel change in another app's
        // popup, even when the active PID, bounds and input focus do not move.
        let a = try await QuestionImage.read(image(), window: window, scope: scope)
        let b = try await QuestionImage.read(image(2, changed: 26), window: window, scope: scope)
        check(a.pixels != b.pixels, "composited pixels include overlapping content")
        for owner: pid_t in [app, 37] {
            for x in stride(from: window.minX, to: window.maxX, by: 2.5) {
                let popup = row(owner, 222, CGRect(x: x, y: -13, width: 0.25, height: 0.25))
                check(resolve([popup, front]) == nil, "partial occlusion")
                check(resolve([front, popup]) == expected, "background never covers a window")
            }
        }

        for mode in 0..<4 {
            var count = 0, sent = 0, tick = 0
            var replies = [String]()
            let job = TaskQuestions { if let answer = $0 { replies.append(answer) } }
            job.inspect("Which item moved?", scope: scope, window: {
                count += 1
                var rows = [front]
                if mode == 0 || mode == 1 && count >= 2 { rows.insert(behind, at: 0) }
                if mode == 2 && count >= 2 { rows = [row(app, 100, window)] }
                guard resolve(rows) == expected else { throw CancellationError() }
                return window
            }, current: { tick += 1; return (image(tick), -.infinity) }, send: { _, _ in
                sent += 1
                return AsyncThrowingStream { $0.finish() }
            }, charge: { _ in fail("unexpected charge") })
            try await wait("question surface decision") { job.pending == nil || sent > 0 }
            check(sent == (mode == 3 ? 1 : 0), "do not send covered or substituted windows")
            if mode != 3 { check(replies.isEmpty, "no stale result") }
            job.cancel()
        }
        print("Owner, transient occlusion, direct replacement and window scope passed.")
    }

    static func pixels() async throws {
        let frame = image()
        let crop = try await QuestionImage.read(frame, window: window, scope: scope)
        check(crop.crop == CGRect(x: 24, y: 16, width: 96, height: 88), "scope")
        let inward = try await QuestionImage.read(frame, window: window, scope: nil)
        check(inward.crop == CGRect(x: 15, y: 11, width: 114, height: 98), "rounding")
        check(crop.screenArea(width: 160, height: 120) == scope, "actual crop maps back to exact visible region")
        check(inward.screenArea(width: 160, height: 120) == CGRect(x: -64.5, y: -22.5, width: 57, height: 49),
              "normalized points exclude the fractional strips removed from the image")
        let scaled = QuestionImage(display: CGRect(x: -2560, y: -200, width: 2560, height: 100),
                                   window: CGRect(x: -2560, y: -200, width: 2560, height: 100),
                                   crop: CGRect(x: 1281, y: 0, width: 639, height: 100), pixels: Data())
        check(scaled.screenArea(width: 1920, height: 100) == CGRect(x: -852, y: -200, width: 852, height: 100),
              "capture downscaling must not aim beyond the first shared pixel")
        check(scaled.screenArea(width: 0, height: 100) == nil, "refuse an invalid frame size")
        // Direct window streams downscale wide windows. The outward raster
        // check must land on exactly the same columns and rows as the JPEG.
        for (width, rows, side) in [(1921, 1079, "right"), (1924, 1077, "right"), (2044, 1014, "left")] {
            let bounds = CGRect(x: side == "left" ? 0 : -width - 103, y: 0, width: width, height: 1080)
            let panel = try WorkArea("/work-in \(side) half click play")!.area(in: bounds)!
            func sample(_ serial: Int, column: Int? = nil) -> Frame {
                var buffer: CVPixelBuffer?
                check(CVPixelBufferCreate(nil, 1920, rows, kCVPixelFormatType_32BGRA, nil, &buffer) == 0, "area buffer")
                let b = buffer!
                check(CVPixelBufferLockBaseAddress(b, []) == 0, "area lock")
                defer { CVPixelBufferUnlockBaseAddress(b, []) }
                let data = CVPixelBufferGetBaseAddress(b)!, stride = CVPixelBufferGetBytesPerRow(b)
                memset(data, 0, stride * rows)
                if let column { data.storeBytes(of: UInt8(1), toByteOffset: 4 * column, as: UInt8.self) }
                return Frame(buffer: b, rect: bounds, number: serial, ms: Double(serial))
            }
            let original = sample(1)
            let image = try await QuestionImage.read(original, window: bounds, scope: panel)
            guard let mapped = image.screenArea(width: 1920, height: rows, within: panel),
                  panel.contains(mapped) else { fail("downscaled panel outside its scope") }
            let first = Int(image.crop.minX), last = Int(image.crop.maxX) - 1
            let outside = first > 0 ? first - 1 : last + 1
            func changed(_ column: Int) -> Bool {
                original.needsRefresh(for: Step("click", "", [500, 500]), checkInput: true,
                                      latest: sample(2, column: column), now: 3, coordinateArea: mapped)
            }
            check(!changed(outside) && changed(first) && changed(last), "exact outer and first and last shared columns")
        }
        let offscreen = try? await QuestionImage.read(frame, window: window.offsetBy(dx: 1000, dy: 0), scope: nil)
        check(offscreen == nil, "offscreen")
        check(try await QuestionImage.read(image(2, changed: 3), window: window, scope: scope) == crop, "outside change")
        check(try await QuestionImage.read(image(3, changed: 26), window: window, scope: scope) != crop, "one changed bit inside")
        print("Raw foreground crop checks passed.")
        func verify(_ jpeg: Data, width: Int, height: Int) {
            guard let provider = CGDataProvider(data: jpeg as CFData),
                  let decoded = CGImage(jpegDataProviderSource: provider, decode: nil,
                                        shouldInterpolate: false, intent: .defaultIntent),
                  decoded.width == width, decoded.height == height,
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width*4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { fail("decode JPEG size") }
            ctx.draw(decoded, in: CGRect(x: 0, y: 0, width: width, height: height))
            for y in [0, height / 4, height * 3 / 4, height - 1] {
                for x in [0, width / 2, width - 1] {
                    let i = (y * width + x) * 4
                    check(data[i + (y < height/2 ? 0 : 2)] > 220 && data[i+1] < 30, "JPEG orientation or outside pixel")
                }
            }
        }
        let reference = try await crop.jpeg()
        verify(reference, width: 96, height: 88)
        var validations = 0
        let ready = try await crop.validatedJPEG { validations += 1 }
        check(ready == reference && validations == 1, "concurrent crop must match after focus check")
        let failed = try? await crop.validatedJPEG { throw Problem("Focus changed") }
        check(failed == nil, "no image after failed focus check")
        let cancelled = await Task {
            try? await crop.validatedJPEG {
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }.value
        check(cancelled == nil, "no image after Stop during focus check")
        let damaged = QuestionImage(display: crop.display, window: crop.window, crop: crop.crop,
                                    pixels: crop.pixels.dropLast())
        check((try? await damaged.jpeg()) == nil, "invalid byte count must not be encoded")
        check((try? await damaged.validatedJPEG {}) == nil, "valid focus cannot waive an encoding failure")
        for (w,h) in [(1664,832), (832,1664)] {
            let area = CGRect(x: 0, y: 0, width: w, height: h)
            var colors = [UInt32](repeating: 0xffff0000, count: w*h/2)
            colors.append(contentsOf: repeatElement(0xff0000ff, count: w*h/2))
            let large = QuestionImage(display: area, window: area, crop: area, pixels: colors.withUnsafeBytes { Data($0) })
            verify(try await large.jpeg(), width: w > h ? 1344 : 672, height: h > w ? 1344 : 672)
        }
        var idle = frame
        idle.confirmedMS = idle.ms + 550
        check(QuestionImage.fresh(idle, since: idle.ms + 100, at: idle.ms + 600), "idle confirmation")
        check(!QuestionImage.fresh(frame, since: frame.ms + 1, at: frame.ms + 2), "before input")
        check(!QuestionImage.fresh(frame, since: 0, at: frame.ms + 600), "expired")
        check(!QuestionImage.fresh(frame, since: 0, at: frame.ms - 2), "future")
        check(!QuestionImage.fresh(nil, since: 0, at: 10), "blank")
    }

    static func responses() async throws {
        let done = Step("done"), say = Step("say", "short")
        for steps in [[], [say], [done], [done, say], [say, say, done], [say, done, done],
                      [Step("click"), done], [Step("type", "secret"), say, done],
                      [say, Step("watch"), done], [say, done, Step("open")],
                      [Step("say", String(repeating: "x", count: 321)), done],
                      [Step("say", "yes\nTYPE unsafe"), done], [Step("say", "  "), done]] {
            let stream = AsyncThrowingStream<Router.Update, Error> { sink in
                sink.yield(.init(preview: "uncommitted"))
                for step in steps { sink.yield(.init(step: step)) }
                sink.finish()
            }
            let answer = try? await TaskQuestions.answer(stream) { _ in }
            check(answer == nil, "unsafe response committed")
        }
    }

    static func connectionFailures() async throws {
        for name in ["timeout", "lost", "malformed", "provider", "cancelled", "superseded", "revoked", "focus"] {
            let test = Fixture()
            test.start()
            try await wait("pending screen question") { test.channel != nil }
            let original = test.questions.pending!
            test.questions.reportProgress("Current task")
            check(test.visible == "Current task", "lost progress")
            test.channel!.yield(.init(cost: 0.00006))
            switch name {
            case "superseded": test.questions.ask { "New status" }
            case "revoked": test.authorized = false
            case "focus": test.bounds.origin.x += 20
            default: break
            }
            switch name {
            case "timeout": test.channel!.finish(throwing: URLError(.timedOut))
            case "lost": test.channel!.finish(throwing: URLError(.networkConnectionLost))
            case "cancelled": test.channel!.finish(throwing: URLError(.cancelled))
            case "malformed":
                test.channel!.yield(.init(step: Step("type", "untrusted")))
                test.channel!.finish()
            default: test.channel!.finish(throwing: Problem("untrusted provider data"))
            }
            switch name {
            case "revoked", "focus", "cancelled":
                await original.value
                check(test.visible == nil && test.answers == ["Current task"], "stale feedback")
            case "superseded":
                await original.value
                try await wait("replacement") { test.visible == "New status" }
                check(test.answers == ["Current task", "New status"], "obsolete feedback")
            default:
                try await wait("screen question failure") { test.answers.count == 2 }
                let expected = name == "timeout" ? "Screen question timed out." :
                    name == "lost" ? "Couldn’t connect for the screen question." : "No usable answer to the screen question."
                check(test.visible == expected && test.spend == 0.00006 && test.sent == 1, "wrong notice or retry")
            }
            test.questions.cancel()
        }
    }

    static func awaitingSnapshot() async throws {
        // The first monitor check can precede the first usable frame.
        for reason in ["missing", "stale", "focus", "timeout"] {
            let f = Fixture()
            let start = clockMS()
            let stale = Frame(buffer: f.now.buffer, rect: display, number: 4, ms: start - 850)
            var next = 4
            if reason == "focus" { f.denyWindowAt = 2 }
            f.start {
                if reason == "timeout" || clockMS() - start < 360 {
                    return reason == "stale" ? stale : nil
                }
                next += 1
                return image(next)
            }
            let read = f.questions.pending!
            f.questions.reportProgress("Working")
            try await wait("first frame") { f.sent > 0 || f.questions.pending == nil }
            if reason == "focus" || reason == "timeout" {
                check(f.sent == 0 && f.visible == nil && read.isCancelled, "invalid wait: " + reason)
                if reason == "timeout" { check(clockMS() - start >= 900, "first frame wait cut short") }
            } else {
                check(f.sent == 1 && f.visible == "Working", "lost delayed view: " + reason)
                f.finish()
                try await wait("answer after late view") { f.visible?.hasSuffix("Inventory") == true }
                f.questions.cancel()
            }
        }

        // A source change can occur before sampling, then disappear again.
        let baseline = image(8)
        let other = image(9)
        for invalid in [
            Frame(buffer: other.buffer, rect: display.offsetBy(dx: 1, dy: 0), number: 9, ms: other.ms),
            Frame(buffer: other.buffer, rect: display, number: 7, ms: other.ms),
            Frame(buffer: other.buffer, rect: display, number: 8, ms: baseline.ms),
            Frame(buffer: other.buffer, rect: display, number: 9, ms: baseline.ms - 1)
        ] {
            let f = Fixture()
            var reads = 0
            f.start {
                reads += 1
                if reads == 1 { return baseline }
                if reads == 2 { return invalid }
                return image(10 + reads)
            }
            try await wait("source continuity") { f.sent > 0 || f.questions.pending == nil }
            check(f.sent == 0 && reads >= 2, "shared after a source change during the wait")
        }
    }

    static func captureInterruption() async throws {
        for awaitingReply in [false, true] {
            var capture = Sight.Observation()
            capture.receive(nil)
            let starting = try capture.uninterruptedFrame()
            check(starting == nil, "startup must be able to wait for a frame")
            capture.receive(image(5))
            func interrupt() {
                let before = capture.latest!
                // No reader sees the gap. Even the restored pixels and bounds
                // match, with a newer presentation and serial.
                capture.receive(nil)
                capture.receive(Frame(buffer: before.buffer, rect: before.rect, number: before.number + 1, ms: clockMS()))
            }
            let f = Fixture()
            if !awaitingReply {
                f.beforeSend = { frame in interrupt(); return frame }
            }
            f.start {
                var latest = try capture.uninterruptedFrame()
                latest?.confirmedMS = clockMS()
                return latest
            }
            if awaitingReply {
                try await wait("question dispatched before the capture gap") { f.sent == 1 }
                interrupt()
                f.finish()
            }
            try await wait("question canceled after capture recovered") { f.questions.pending == nil }
            check(f.sent == (awaitingReply ? 1 : 0) && f.answers.isEmpty, "question crossed a hidden capture gap")
            check(capture.latest != nil && capture.gaps == 1, "recovered frame lost its gap count")

            capture = Sight.Observation()
            capture.receive(image(1))
            f.beforeSend = nil
            f.start {
                var latest = try capture.uninterruptedFrame()
                latest?.confirmedMS = clockMS()
                return latest
            }
            try await wait("replacement question") { f.sent == (awaitingReply ? 2 : 1) }
            f.finish()
            try await wait("answer from replacement stream") { f.visible?.hasSuffix("Inventory") == true }
            f.questions.cancel()
        }
    }

    static func liveFakes() async throws {
        let blocked = Fixture()
        blocked.authorized = false
        blocked.start()
        await blocked.questions.pending?.value
        check(blocked.sent == 0 && blocked.windowChecks == 0, "sharing off")
        let changedBeforeSend = Fixture()
        changedBeforeSend.denyWindowAt = 2
        changedBeforeSend.start()
        await changedBeforeSend.questions.pending?.value
        check(changedBeforeSend.sent == 0, "window changed before send")

        // A rollback after an intermediate valid frame can still be newer
        // than the original snapshot. Use the most recent validated source.
        do {
            let f = Fixture()
            f.beforeSend = { frame in
                Frame(buffer: image().buffer, rect: frame.rect, number: frame.number + 2, ms: clockMS())
            }
            f.start()
            try await wait("intermediate frame") { f.sent == 1 }
            let frame = f.now
            f.now = Frame(buffer: image().buffer, rect: frame.rect, number: frame.number - 1, ms: clockMS())
            f.finish()
            try await wait("regressed answer") { f.visible != nil || f.questions.pending == nil }
            check(f.answers.isEmpty, "older than the latest validated view")
        }
        // The window can keep the same bounds while the display or frame
        // source changes. Check both the outgoing request and the answer.
        for reason in ["origin", "size", "counter", "reused", "clock"] {
            func invalid(_ original: Frame) -> Frame {
                var rect = original.rect
                if reason == "origin" { rect.origin.x += 1 }
                if reason == "size" { rect.size.width -= 1 }
                let n = original.number + (reason == "counter" ? -1 : reason == "reused" ? 0 : 1)
                let stamp = reason == "clock" ? original.ms - 10 : reason == "reused" ? original.ms : clockMS()
                return Frame(buffer: image().buffer, rect: rect, number: n, ms: stamp)
            }
            for before in [true, false] {
                let f = Fixture()
                if before { f.beforeSend = invalid }
                f.start()
                try await wait("source check") { f.sent > 0 || f.questions.pending == nil }
                check(f.sent == (before ? 0 : 1), "invalid snapshot dispatch: " + reason)
                if !before {
                    f.now = invalid(f.now)
                    f.finish()
                    try await wait("discard stale answer") { f.visible != nil || f.questions.pending == nil }
                }
                check(f.answers.isEmpty, "stale snapshot answer: " + reason)
            }
        }

        let busy = Fixture()
        busy.busy = true
        let start = clockMS()
        busy.start()
        try await wait("snapshot during ongoing input") { busy.sent == 1 }
        check(clockMS() - start >= 45, "shared a frame from before the question")
        busy.finish()
        try await wait("answer while input remains ahead of capture") { busy.visible != nil }
        check(busy.sent == 1 && busy.answers.count == 1, "duplicate snapshot")
        busy.questions.cancel()

        let live = Fixture()
        live.start()
        try await wait("one request") { live.sent == 1 }
        live.channel?.yield(.init(preview: "uncommitted"))
        var actions = 0
        let mainTask = Task {
            for _ in 0..<48 { try await delay(1); actions += 1 }
        }
        try await mainTask.value
        check(actions == 48 && live.visible == nil && live.questions.pending != nil, "concurrency or preview")
        live.now = image(2, changed: 26)
        try await delay(275)
        check(live.sent == 1 && live.visible == nil, "advanced frame reused or exposed")
        live.finish()
        try await wait("committed answer") {
            live.visible?.hasPrefix("Snapshot at +") == true && live.visible?.hasSuffix("s • Inventory") == true
        }
        check(live.spend == 0.01 && live.sent == 1, "accounting")
        live.now = image(3, changed: 31)
        try await delay(275)
        check(live.visible != nil && live.sent == 1, "moving view lost snapshot or sent extra images")
        live.secure = true
        try await wait("hide on protected field") { live.visible == nil && live.questions.pending == nil }

        for change in ["secure", "revoked", "moved", "superseded", "stop"] {
            let pending = Fixture()
            pending.start()
            try await wait("pending \(change)") { pending.sent == 1 }
            let prior = pending.questions.pending!
            let started = clockMS()
            switch change {
            case "secure": pending.secure = true
            case "revoked": pending.authorized = false
            case "moved": pending.bounds.origin.y += 1
            case "superseded": pending.questions.ask { "New status" }
            default: pending.questions.cancel()
            }
            let withheld = ["secure", "revoked", "stop"].contains(change)
            if !withheld { pending.finish() }
            await prior.value
            check(pending.answers.allSatisfy { $0 == "New status" }, "stale answer: " + change)
            if change == "superseded" {
                try await wait("replacement survived") { pending.visible == "New status" }
                pending.questions.cancel()
            } else {
                check(pending.visible == nil, change)
            }
            if withheld {
                guard case .terminated = pending.channel!.yield(.init(preview: "late")) else { fail("stream alive") }
            }
            print("\(change) old job ended in \(Int(clockMS()-started)) ms")
        }
    }

    static func completion() async throws {
        let early = Fixture()
        early.start()
        early.questions.completedAction()
        try await delay(35)
        check(early.sent == 0 && !early.questions.finishing, "ended before image dispatch")

        let status = Fixture()
        status.questions.ask { "Working" }
        try await wait("progress") { status.visible != nil }
        status.questions.completedAction()
        check(status.visible == nil && status.questions.pending == nil, "obsolete progress")

        for cancel in [false, true] {
            let f = Fixture()
            f.start()
            try await wait("inspect before progress") { f.sent == 1 }
            let read = f.questions.pending!
            for n in 1...3 {
                f.questions.reportProgress("Working \(n)")
                check(f.visible == "Working \(n)" && f.questions.pending == read && !read.isCancelled,
                      "progress replaced or canceled the pending answer")
            }
            if cancel { f.questions.cancel() }
            else { f.questions.completedAction() }
            f.finish()
            if cancel {
                await read.value
                check(f.visible == nil && f.answers.count == 3, "answer resurfaced after Stop")
            } else {
                try await wait("answer after progress") { f.visible?.hasSuffix("Inventory") == true }
                check(f.sent == 1 && f.spend == 0.01 && f.answers.count == 4, "request was repeated")
                f.secure = true
                try await wait("monitor after progress") { f.visible == nil && read.isCancelled }
            }
        }

        let slow = Fixture()
        slow.responseImages = nil
        slow.start()
        try await wait("slow") { slow.sent == 1 }
        slow.questions.completedAction()
        let expiry = slow.questions.pending!
        let single = Fixture(), expired = Fixture()
        for fixture in [single, expired] {
            fixture.start()
            try await wait("single view in flight") { fixture.sent == 1 }
            fixture.questions.completedAction()
        }
        let singleExpiry = expired.questions.pending!
        let temporal = Fixture()
        temporal.responseImages = 4
        temporal.start()
        try await wait("temporal reply in flight") { temporal.sent == 1 }
        temporal.questions.completedAction()
        let stopped = Fixture()
        stopped.responseImages = temporal.responseImages
        stopped.start()
        try await wait("temporal Stop") { stopped.sent == 1 }
        stopped.questions.completedAction()
        stopped.questions.cancel()

        for change in ["secure", "revoked", "moved", "superseded", "stop", "readable"] {
            let f = Fixture()
            f.start()
            try await wait(change) { f.sent == 1 }
            let prior = f.questions.pending!
            if change == "readable" {
                f.finish()
                try await wait("before completion") { f.visible != nil }
            }
            f.questions.completedAction()
            check(f.questions.finishing, "dropped read-only request")
            switch change {
            case "secure": f.secure = true
            case "revoked": f.authorized = false
            case "moved": f.bounds.origin.x += 1
            case "superseded": f.questions.ask { "Updated" }
            case "stop": f.questions.cancel()
            default:
                try await delay(310)
                check(f.visible != nil && f.answers.count == 1, "erased a visible answer")
                f.questions.cancel()
                continue
            }
            f.finish()
            await prior.value
            check(!f.questions.finishing && f.answers.allSatisfy { $0 == "Updated" }, "stale after completion \(change)")
            f.questions.cancel()
        }

        let after = Fixture()
        after.start()
        try await wait("after") { after.sent == 1 }
        after.questions.completedAction()
        try await delay(280)
        after.finish()
        try await wait("response after task finished") { after.visible?.hasSuffix("Inventory") == true }
        after.secure = true
        try await wait("hide retained answer") { after.visible == nil && !after.questions.finishing }
        await expiry.value
        slow.finish()
        check(slow.answers.isEmpty && !slow.questions.finishing && slow.sent == 1, "late answer or retry")
        check(single.questions.finishing, "completed action dropped a valid slow single-view response")
        single.finish()
        try await wait("single view after default expiry") { single.visible?.hasSuffix("Inventory") == true }
        check(single.sent == 1 && single.spend == 0.01, "single-view question was repeated")
        single.questions.cancel()
        await singleExpiry.value
        expired.finish()
        check(expired.answers.isEmpty && !expired.questions.finishing && expired.sent == 1, "late single view")
        check(temporal.questions.finishing, "completed action dropped a valid slow temporal response")
        temporal.finish()
        try await wait("temporal reply after default expiry") { temporal.visible?.hasSuffix("Inventory") == true }
        check(temporal.sent == 1 && temporal.spend == 0.01, "temporal question was repeated")
        stopped.finish()
        check(stopped.answers.isEmpty && !stopped.questions.finishing && stopped.sent == 1, "Stop revived a response")
        temporal.questions.cancel()
    }

    // A missing first frame, the end of a timed observation, or a reply can
    // arrive during a slow focus check. A later quick check cannot overtake it.
    static func pendingFocus() async throws {
        for route in ["snapshot", "timed", "answer"] {
            for deny in [false, true] {
                var started = false, checking = false, sampled = false
                var sent = false, shown = false, tick = 0
                let questions = TaskQuestions { text in
                    if text != nil {
                        check(!checking && !deny, "answer outran focus: " + route)
                        shown = true
                    }
                }
                @MainActor func monitor() async throws {
                    guard !started else { return }
                    started = true
                    checking = true
                    defer { checking = false }
                    if route == "timed" { try await wait("last view") { sampled } }
                    try await delay(80)
                    if deny { throw CancellationError() }
                }
                if route == "snapshot" {
                    var bound = false
                    questions.inspect("Which section is selected?", scope: scope, window: {
                        if bound { try await monitor() }
                        bound = true
                        return window
                    }, current: {
                        tick += 1
                        return (started ? image(tick) : nil, -.infinity)
                    }, send: { _, _ in
                        check(!checking && !deny, "snapshot outran focus")
                        sent = true
                        return AsyncThrowingStream { stream in
                            stream.yield(.init(step: Step("say", "A")))
                            stream.yield(.init(step: Step("done")))
                            stream.finish()
                        }
                    }, charge: { _ in })
                } else if route == "timed" {
                    questions.askChecked({ confirm in
                        _ = try await TaskQuestions.sample(WatchRequest("Watch for 1 second")!,
                            history: WatchedImages(latestOnly: false, sequence: true), first: image(0),
                            validate: {}, latest: { tick += 1; return image(tick) },
                            encode: { _ in Data([1]) }, progress: { _ in })
                        sampled = true
                        try await confirm()
                        check(!checking && !deny, "timed request outran focus")
                        sent = true
                        return "A"
                    }, whileValid: monitor)
                } else {
                    questions.ask({
                        try await wait("monitor") { started }
                        return "A"
                    }, whileValid: monitor)
                }
                try await wait("focus: " + route) { shown || questions.pending == nil }
                check(started && shown == !deny && sent == (!deny && route != "answer"),
                      "wrong focus outcome: " + route)
                questions.cancel()
            }
        }
    }

    static func lateCallbacks() async throws {
        let f = Fixture()
        var old: CheckedContinuation<String, Never>?
        var failed = false
        f.questions.ask({
            await withCheckedContinuation { old = $0 }
        }, whileValid: {
            if failed { throw CancellationError() }
        })
        try await wait("uncooperative read") { old != nil }
        let previous = f.questions.pending!
        f.questions.ask { "Fresh" }
        failed = true
        try await wait("fresh answer") { f.visible == "Fresh" }
        // The old provider ignores cancellation and outlives a monitor tick.
        // Its validator must not cancel the replacement.
        try await delay(320)
        old!.resume(returning: "Stale")
        await previous.value
        check(f.answers == ["Fresh"] && f.visible == "Fresh", "late callback superseded a new answer")
        f.questions.cancel()
        for _ in 0..<100 {
            f.questions.ask { "Did not start" }
            f.questions.cancel()
        }
        await Task.yield()
        check(f.visible == nil && f.answers == ["Fresh"], "rapid cancellation")
    }

    static func overlayLifecycle() async throws {
        answerAccessibility()
        var colors = OverlayColors()
        let original = colors.background
        colors.apply("#f42e49 keep")
        check(colors.foreground == .namedInk("#f42e49") && colors.stroke == colors.foreground &&
              colors.background == original, "foreground update must recolor a standalone drawing")
        colors.apply("keep #20c5ed")
        check(colors.stroke == .namedInk("#20c5ed") && colors.background == colors.stroke &&
              colors.foreground == .namedInk("#f42e49"), "background and drawing follow together")
        colors.apply("keep keep")
        check(colors.stroke == .namedInk("#20c5ed"), "preserve existing color")
        // A bar and note occupy crossing strips. Moving only along one
        // axis cannot put the answer in a free corner.
        for left in [-900, 0, 310] {
            let pane = CGRect(x: left, y: 50, width: 600, height: 360)
            let bar = CGRect(x: left, y: 180, width: 600, height: 60)
            let cue = CGRect(x: left + 280, y: 50, width: 40, height: 360)
            let want = CGRect(x: left + 190, y: 153, width: 210, height: 100)
            let actual = OverlayMark.textFrame(want, in: pane, bar: bar, avoiding: [cue])
            check(actual == CGRect(x: left + 70, y: 80, width: 210, height: 100), "nearest diagonal gap")
            let crowded = OverlayMark.textFrame(want, in: pane, bar: bar, avoiding: [pane])
            check(crowded.minX == want.minX && crowded.maxY == bar.minY, "Stop takes priority over notes")
            let custom = CGRect(x: left + 18, y: 272, width: 190, height: 80)
            check(OverlayMark.textFrame(custom, in: pane, bar: bar, avoiding: [cue]) == custom, "keep a clear anchor")
        }
        let area = CGRect(x: 0, y: 0, width: 1024, height: 740)
        let note = OverlayMark(op: "note", a: .zero, b: .zero,
                               bounds: CGRect(x: 240, y: 180, width: 160, height: 70), text: "Draft")
        let arrow = OverlayMark(op: "arrow", a: CGPoint(x: 510, y: 380), b: CGPoint(x: 512, y: 382),
                                bounds: CGRect(x: 510, y: 380, width: 2, height: 2), text: "")
        let redraw = OverlayMark(op: arrow.op, a: arrow.a, b: arrow.b, bounds: arrow.bounds, text: "")
        check(OverlayMark.latestCue(in: [arrow, note]) == arrow.id, "annotation retains the cue")
        check(OverlayMark.latestCue(in: [note]) == nil, "removed cue cannot authorize a press")
        check(OverlayMark.latestCue(in: [arrow, redraw]) != arrow.id, "repainted cue has a fresh identity")
        check(OverlayMark.latestCue(in: []) == nil, "clearing revokes a cue")
        for op in ["circle", "box", "arrow"] {
            let mark = OverlayMark(op: op, a: .zero, b: .zero, bounds: .zero, text: "")
            check(OverlayMark.latestCue(in: [arrow, mark, note]) == mark.id, "new drawing replaces the cue")
        }
        for mark in [note, arrow] {
            let handle = mark.closeAnchor(in: area)
            check(mark.canClose(at: handle, in: area), "lost close handle")
            check(!mark.canClose(at: .zero, in: area), "unrelated hover")
            for i in 0...10 {
                let t = CGFloat(i) / 10
                let p = CGPoint(x: handle.x + t * (mark.bounds.midX - handle.x),
                                y: handle.y + t * (mark.bounds.midY - handle.y))
                check(mark.canClose(at: p, in: area), "close handle became unreachable")
            }
        }

        var callbacks = 0
        let activity = OverlayActivity { callbacks += 1 }
        check(!activity.update(marks: false, pointer: false, question: false) && activity.timer == nil, "idle")
        for clear in [true, false] {
            for _ in 0..<16 {
                var sample: OverlayActivity? = OverlayActivity { fail("orphan timer") }
                _ = sample!.update(marks: true, pointer: false, question: false)
                let old = sample!.timer!
                if clear { _ = sample!.update(marks: false, pointer: false, question: false) }
                sample = nil
                old.fire()
                check(!old.isValid, "timer survived an onboarding example")
            }
        }
        let withNote = OverlayActivity { callbacks += 1 }
        var questionOnly = false, noteVisible = false
        let questions = TaskQuestions { answer in
            questionOnly = activity.update(marks: false, pointer: false, question: answer != nil)
            noteVisible = withNote.update(marks: true, pointer: false, question: answer != nil)
        }
        let started = clockMS()
        questions.ask { "Temporary status" }
        let pending = questions.pending!
        try await wait("show answer") { questionOnly && noteVisible }
        check(activity.timer == nil, "question-only view polled the mouse")
        let hover = withNote.timer!
        let during = callbacks
        hover.fire()
        check(callbacks == during + 1, "hover callbacks stopped under a question")
        await pending.value
        check(clockMS() - started >= 5400, "answer expired early")
        check(questions.pending == nil && !questionOnly && noteVisible, "expiry dismissed the wrong content")
        check(withNote.timer === hover && hover.isValid, "lost hover after expiry")
        let after = callbacks
        hover.fire()
        check(callbacks == after + 1, "missing callback after expiry")
        check(withNote.update(marks: false, pointer: true, question: false), "cursor hidden")
        check(withNote.timer === hover, "duplicate timer")
        check(!withNote.update(marks: false, pointer: false, question: false), "empty overlay visible")
        check(!hover.isValid && withNote.timer == nil, "pointer expiry left an idle timer")
    }

    static func timedSource() async throws {
        let watch = WatchRequest("Watch for one second")!
        for missing in [true, false] {
            let source = QuestionFrames()
            let old = image(5)
            var current: Frame? = missing ? nil :
                Frame(buffer: old.buffer, rect: display, number: 5, ms: old.ms - 800)
            var checks = 0, reads = 0, encoded = 0
            let questions = TaskQuestions { text in
                check(text == nil || text == "Working", "obsolete timed answer")
            }
            questions.ask({
                let first = try await source.baseline { (current, -.infinity) }
                _ = try await TaskQuestions.sample(watch, history: WatchedImages(latestOnly: false, sequence: true),
                    first: first, frames: source, validate: {
                        // A concurrent monitor saw a later view than the sampler.
                        try source.observe(image(12))
                    }, latest: {
                        reads += 1
                        return image(10)
                    }, encode: { _ in encoded += 1; return Data([1]) }, progress: { _ in })
                return "Should have cancelled"
            }, whileValid: {
                checks += 1
                try source.observe(current)
            })
            try await wait("monitor during initial capture") { checks > 0 || questions.pending == nil }
            check(questions.pending != nil && checks == 1, "timed wait abandoned before first usable frame")
            questions.reportProgress("Working")
            current = image(9)
            try await wait("rollback after concurrent check") { questions.pending == nil }
            check(reads == 1 && encoded == 1, "accepted an older view after a monitor observation")
        }
    }

    // A busy app can take longer than a sampling interval to answer an
    // Accessibility query. The stream and the rest of the task keep moving.
    static func slowFocus() async throws {
        for deny in [true, false] {
            let first = image(0)
            var checked = false, checking = false, during = false
            var encoded = 0, progress = 0, tick = 0
            do {
                let (clip, _) = try await TaskQuestions.sample(WatchRequest("Watch for 1 second")!,
                    history: WatchedImages(latestOnly: false, sequence: true), first: first,
                    validate: {
                        guard progress == 1, !checked else { return }
                        checked = true
                        checking = true
                        defer { checking = false }
                        try await delay(max(1, Int(first.ms + 560 - clockMS())))
                        if deny { throw CancellationError() }
                    }, latest: {
                        tick += 1
                        let next = image(tick)
                        if checking && next.ms - first.ms >= 1000.0 / 3 { during = true }
                        return next
                    }, encode: { _ in
                        check(!checking, "encoded before focus was confirmed")
                        encoded += 1
                        return Data([1])
                    }, progress: { progress = $0 })
                check(!deny && encoded == 3 && progress == 4, "missing or unauthorized views")
                check(clip.sampleTimes.count == 4 && (333...493).contains(clip.sampleTimes[1]),
                      "late validation replaced a timely view")
            } catch is CancellationError {
                check(deny && encoded == 1 && progress == 1, "focus denial must discard the held view")
            }
            check(during, "stream stalled during focus validation")
        }
    }

    static func timedViews() async throws {
        let input = "Watch this video for one second. Which way did it turn?"
        let watch = WatchRequest(input)!
        check(watch.timed && watch.count == 0 && watch.seconds == 1, "timed observation")
        check(TaskQuestion("Screen question, " + input) == .screen(input), "timed parallel route")
        check(TaskQuestion("Keep working, watch for two seconds, what changed?") ==
              .screen("watch for two seconds, what changed?"), "keep working during motion")
        check(TaskQuestion("Keep working, watch for 3 seconds then press Return") == nil, "do not swallow steering")
        check(TaskQuestions.imageLimit(input, allowSequence: false) == 0, "no implicit sharing")
        check(TaskQuestions.imageLimit(input, allowSequence: true) == 4, "four images")
        check(TaskQuestions.imageLimit("Observe for 3 seconds. Only the final view.", allowSequence: false) == 1,
              "current only")
        for enabled in [false, true] {
            for text in ["Watch for one second. Share only the final image.",
                         "Monitor for 2 seconds. Use the most recent frame only.",
                         "Watch for 1 second. Share a single screenshot.",
                         "Watch for one second. Only share the last snapshot.",
                         "Watch for two changes. Send just one screenshot.",
                         "Watch the video for three seconds. Share no more than one frame.",
                         "Observe for 2 seconds. Use at most 1 screen capture.",
                         "Watch for three changes. Limit this to a single image."] {
                check(TaskQuestions.imageLimit(text, allowSequence: enabled) == 1, "explicit one-image ceiling")
                check(Guidance.oneImage(text), "explicit limit must also cap retries")
            }
        }
        let history = WatchedImages(latestOnly: false, sequence: true)
        var statuses = [Int](), moves = 0, checks = 0
        // The WindowServer timestamp can be slightly later than receipt.
        var first = image()
        first.observedMS = first.ms - 6
        let start = first.ms
        let motion = Task {
            while !Task.isCancelled {
                moves += 1
                try await delay(7)
            }
        }
        defer { motion.cancel() }
        var published = first
        let (clip, frame) = try await TaskQuestions.sample(watch, history: history, first: first,
            validate: { checks += 1 },
            latest: {
                // Simulate a new frame being published during the read.
                if published.number != moves + 2 { published = image(moves + 2, changed: 25 + moves % 50) }
                return published
            }, encode: { f in Data([UInt8(truncatingIfNeeded: f.number)]) },
            progress: { statuses.append($0) })
        motion.cancel()
        _ = await motion.result
        check(moves > 30 && statuses == [1,2,3,4] && checks > 4, "other work and validation must continue")
        check(frame.ms >= start + 1000 && clip.earlier.count == 3, "missing final observation")
        check(clip.captions(changes: 0).count == 4 && clip.prompt.contains("timestamped"), "time labels")
        for (i, ms) in clip.sampleTimes.enumerated() {
            check((0...161).contains(ms - i*1000/3), "mislabeled sample")
        }
        // A three-cycle loop at 24 fps repeats its initial position at
        // both thirds and the end. Observe positions, not just timestamps.
        for jitter in [0.0, 5.0] {
            let baseline = image(0, changed: 25)
            var current = baseline
            func stamp(_ tick: Int) -> Double {
                baseline.ms + Double(tick) * 1000 / 24 - ((16...18).contains(tick) ? jitter : 0)
            }
            let (loop, end) = try await TaskQuestions.sample(watch, history: history, first: baseline,
                validate: {}, latest: {
                    let now = clockMS()
                    var tick = current.number
                    while stamp(tick + 1) <= now { tick += 1 }
                    if tick != current.number {
                        let next = image(tick, changed: 25 + tick % 8)
                        current = Frame(buffer: next.buffer, rect: next.rect, number: tick, ms: stamp(tick))
                    }
                    return current
                }, encode: { Data([UInt8($0.number)]) }, progress: { _ in })
            let ticks = loop.earlier.map { Int($0[0]) } + [end.number]
            for period in [3, 8] {
                check(ticks.count == 4 && Set(ticks.map { $0 % period }).count >= 2, "loop disappeared: \(ticks)")
            }
            check(loop.sampleTimes.count == 4 && loop.sampleTimes.last! >= 1000, "incomplete loop")
        }

        let slow = image(0)
        var sparse = slow, delayed = false
        let (sparseClip, _) = try await TaskQuestions.sample(watch, history: history, first: slow,
            validate: {
                if !delayed && sparse.number >= 4 {
                    delayed = true
                    try await delay(150)
                }
            }, latest: {
                let tick = Int((clockMS() - slow.ms) * 6 / 1000)
                if tick != sparse.number {
                    sparse = Frame(buffer: image(tick).buffer, rect: slow.rect, number: tick,
                                   ms: slow.ms + Double(tick) * 1000 / 6)
                }
                return sparse
            }, encode: { Data([UInt8($0.number)]) }, progress: { _ in })
        check(delayed && sparseClip.earlier[2] == Data([4]), "lost a timely frame during validation")
        var still = image()
        still.observedMS = still.ms - 6
        still.confirmedMS = clockMS()
        still.confirmedObservationMS = still.confirmedMS.map { $0 - 3 }
        let (lastOnly, last) = try await TaskQuestions.sample(watch,
            history: WatchedImages(latestOnly: true, sequence: false), first: still, validate: {},
            latest: {
                var idle = still
                idle.confirmedMS = max(still.freshnessMS, clockMS() - 1)
                idle.confirmedObservationMS = idle.confirmedMS.map { $0 - 3 }
                return idle
            }, encode: { _ in fail("encoded a prior image") }, progress: { _ in })
        check(lastOnly.earlier.isEmpty && lastOnly.captions(changes: 0).isEmpty &&
              lastOnly.prompt.contains("final view") && last.ms == still.ms, "idle confirmation is not motion")

        for reason in ["permission", "focus", "stale", "future", "missing", "cancel", "geometry",
                       "transient geometry", "late", "invalid"] {
            let first = image()
            var count = 0, counter = first.number
            let series = Task {
                try await TaskQuestions.sample(reason == "invalid" ? WatchRequest("Watch for 0 seconds")! : watch,
                    history: reason == "permission" ? WatchedImages(latestOnly: false, sequence: false) : history,
                    first: first, validate: {
                        if count > 0 && reason == "focus" { throw CancellationError() }
                    }, latest: {
                        if reason == "missing" { return nil }
                        if reason == "stale" { return first }
                        let now = clockMS()
                        if reason == "late", now - first.ms < 498 { return first }
                        counter += 1
                        let view = image(counter)
                        let shifted = reason == "geometry" ||
                            (reason == "transient geometry" && (90...270).contains(now - first.ms))
                        let area = shifted ? first.rect.offsetBy(dx: 1, dy: 0) : first.rect
                        let stamp = reason == "future" ? clockMS() + 500 : now - 2
                        return Frame(buffer: view.buffer, rect: area, number: view.number, ms: stamp)
                    }, encode: { _ in Data([1]) }, progress: { count = $0 })
            }
            if reason == "cancel" {
                try await delay(80)
                series.cancel()
            }
            do {
                _ = try await series.value
                fail("unsafe timed view " + reason)
            } catch {
                check(count <= 1, "unexpected progress after failure")
            }
        }
        print("Timed observation passed. Sample offsets", clip.sampleTimes, "other steps", moves)
    }

    static func main() async {
        do {
            let timing = Task { try await timedViews() }
            let lifecycle = Task { try await overlayLifecycle() }
            let retained = Task { try await completion() }
            replayScope()
            routing()
            print("Route checks passed.")
            try await isolatedWindows()
            try await pixels()
            print("JPEG and freshness checks passed.")
            try await responses()
            try await connectionFailures()
            try await awaitingSnapshot()
            try await captureInterruption()
            try await timedSource()
            try await slowFocus()
            try await liveFakes()
            try await pendingFocus()
            try await lateCallbacks()
            try await timing.value
            try await lifecycle.value
            try await retained.value
            print("Read-only completion, expiry and cancellation checks passed.")
            print("Overlay timer, hover and timed question expiry checks passed.")
            print("Concurrent question tests passed with synthetic frames, actions and provider.")
        } catch { fail("\(error)") }
    }
}
