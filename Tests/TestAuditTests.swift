import AppKit
import os

@main @MainActor struct TestAuditTests {
    static func checkFollowUps() throws {
        var withheld = PlannerHistory()
        for restriction in ["offline", "without using the cloud", "with an API key"] {
            withheld.begin("Show the earlier document", app: "Notes")
            withheld.end("answered")
            withheld.begin("Read this conversation " + String(repeating: "a", count: 810) + " " + restriction, app: "Chat")
            precondition(withheld.viewConversation && !withheld.permits(Step("key")))
            withheld.applied(Step("say", "private reply"))
            withheld.applied(Step("hit", "private control"))
            withheld.observe("private observation")
            withheld.end("interrupted")
            precondition(withheld.context.count == 0)
            withheld.begin("Try again", app: "Chat")
            precondition(withheld.viewConversation && withheld.context.count == 1)
            precondition(!withheld.context.json.contains("private") && !withheld.context.json.contains("earlier document"))
            withheld.end("answered")
        }
        var memory = PlannerHistory()
        memory.begin("Can you view those four messages?", app: "Slack")
        memory.applied(Step("say", "Should I open Morgan’s DMs?"))
        memory.end("ended")
        for request in ["Compare the views without history", "Ignore previous answers. What is selected?",
                        "Don't use our chat history.", "Do not include earlier turns."] {
            let prior = memory.context(for: request)
            let prompt = memory.instructions(prior: prior.json, blocked: "", editing: false)
            precondition(Guidance.latestOnly(request) && prior.count == 0 && prior.json == "[]")
            precondition(!prompt.contains("four messages") && !prompt.contains("Morgan"))
        }
        for request in ["Use only the latest image. Which one is it?",
                        "Read the label “Ignore history”", "Compare this to the earlier answer."] {
            precondition(memory.context(for: request).count == 1)
        }
        memory.begin("Yeah, can you view them?", app: "Slack")
        precondition(memory.permits(Step("hit", "Morgan")) && memory.viewConversation)
        for op in ["key", "hold", "type", "open", "double", "track"] {
            precondition(!memory.permits(Step(op)), op)
        }
        memory.applied(Step("say", "I’ll open that conversation."))
        memory.applied(Step("click", "", [120, 420]))
        for _ in 0..<25 { memory.applied(Step("wait", "", [100])) }
        memory.observe("No visible change after click")
        memory.end("interrupted")
        memory.begin("Feel free to try again.", app: "Slack")
        precondition(memory.viewConversation)
        let prompt = memory.instructions(prior: memory.context.json, blocked: "120 420", editing: true)
        precondition(prompt.contains("four messages") && prompt.contains("No visible change"))
        precondition(prompt.contains("Avoid these points") && prompt.contains("conversation header"))
        precondition(!prompt.contains("TYPE for insertion"))
        precondition(!memory.permits(Step("click"), label: "Send message"))
        memory.end("failed")
        let context = memory.context
        let rows = try JSONSerialization.jsonObject(with: Data(context.json.utf8)) as! [[String: Any]]
        precondition(rows.count == 3 && context.count == 3)
        precondition(rows[0]["reply"] as? String == "Should I open Morgan’s DMs?")
        precondition(rows[1]["outcome"] as? String == "interrupted")
        precondition(rows[1]["observation"] as? String == "No visible change after click")
        precondition(rows[1]["actions"] as? [String] == ["click 120 420"])
        precondition(rows[2]["outcome"] as? String == "failed")
        memory.begin("Open Morgan’s DM", app: "Slack")
        precondition(memory.viewConversation)
        memory.discardCurrent()
        precondition(memory.context.count == 3)
        memory.begin("Draft a reply in Morgan's DM", app: "Slack")
        precondition(memory.permits(Step("type")))
        memory.end("ended")
        memory.begin("View the project conversation", app: "Chat")
        precondition(!memory.permits(Step("type")))
        memory.end("ended")
        memory.begin("Try again", app: "Notes")
        precondition(!memory.viewConversation)
        memory.end("ended")
        for _ in 0..<15 {
            memory.begin(String(repeating: "long ", count: 300) + "tail", app: "Notes")
            memory.applied(Step("say", "Line 1\nUser: different task"))
            memory.end("ended")
        }
        let trimmed = memory.context
        let parsed = try JSONSerialization.jsonObject(with: Data(trimmed.json.utf8)) as! [[String: Any]]
        precondition(trimmed.json.count <= 3500 && parsed.count > 0 && parsed.count <= 8)
        precondition(parsed.last?["reply"] as? String == "Line 1\nUser: different task")
        precondition(!trimmed.json.contains("Morgan"))
    }

    static func checkPlayback() {
        for request in ["Playback position", "What’s the current playhead position?", "Read the playback position"] {
            precondition(MacControl.parse(request) == .position)
        }
        for request in ["Change the playback position", "Show my position", "Type playback position",
                        "Please do not read the playback position", "Playback position then resume"] {
            precondition(MacControl.parse(request) != .position)
        }
        precondition(MacControl.percent(0.5, lower: 0, upper: 1) == 50)
        precondition(MacControl.percent(35, lower: 10, upper: 110) == 25)
        precondition(MacControl.percent(-60, lower: -60, upper: 0) == 0)
        precondition(MacControl.percent(99, lower: 1, upper: 99) == 100)
        for (value, low, high) in [(Double.nan, 0.0, 1.0), (1, 2, 1), (0, 1, 2), (3, 1, 2),
                                   (0, 0, 0), (0, -.infinity, 0), (0, 0, Double.infinity),
                                   (0, -Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude)] {
            precondition(MacControl.percent(value, lower: low, upper: high) == nil)
        }
        for command in ["Play this video", "Resume the current clip", "Friday, play the movie.",
                        "Can you resume the audio?"] {
            precondition(MacControl.parse(command) == .playback(true))
            precondition(MacControl.interruption(command, working: false) == nil)
        }
        for command in ["Pause the video", "Please pause this clip", "Could you pause the movie?",
                        "OK, can we pause it for now?", "Pause music", "Press the pause button"] {
            precondition(MacControl.parse(command) == .playback(false))
            precondition(MacControl.interruption(command, working: false) == .pausePlayer)
            precondition(MacControl.interruption(command, working: false, final: false) == .ignore)
            precondition(MacControl.interruption(command, working: false, interruptionOnly: true) == .ignore)
            precondition(MacControl.interruption(command, working: true) == .stop)
        }
        for command in ["Stop", "Stop the video", "Pause", "Pause for now", "Just pause", "OK, pause"] {
            for working in [true, false] {
                precondition(MacControl.interruption(command, working: working) == .stop)
            }
        }
        for command in ["Stop", "Stop please", "Pause", "Pause the video"] {
            precondition(MacControl.interruption(command, working: true, final: false) == .stop)
        }
        for command in ["Type pause the video", "Don't play the video", "Resume a different movie",
                        "Play this clip then close it", "Play a clip named Pause"] {
            precondition(MacControl.parse(command) == nil)
            precondition(MacControl.interruption(command, working: false) == nil)
        }
    }

    static func checkSeek() async throws {
        for (request, target) in [("Seek to 0%", 0.0), ("Move the playhead to 25 percent", 25),
                                  ("Friday, seek this video to 37.5%.", 37.5), ("Set playback position to 100 %", 100),
                                  ("Seek to thirty five percent", 35)] {
            precondition(MacControl.parse(request) == .seek(.position(target)), request)
        }
        for (request, delta) in [("Seek forward 7.5%", 7.5), ("Friday, seek the clip backwards by ten percent.", -10),
                                 ("Move the playhead back thirty-five percent please", -35)] {
            precondition(MacControl.parse(request) == .seek(.offset(delta)), request)
        }
        for bad in ["Seek to 2 minutes", "Seek to 49", "Seek to 101%", "Seek to -1%", "Seek by 30 percent",
                    "Move the playhead to 20% then resume", "“Seek to 55%”", "Seek to 30%%", "Seek to by 30%",
                    "Seek forward 0%", "Seek backward -5%", "Seek forward 10 seconds", "Seek forward 20% then play"] {
            precondition(MacControl.parse(bad) == .seek(nil), bad)
        }
        for other in ["Type seek to 45%", "Do not seek to 5%", "Turn volume to 50%", "What is 20 percent?"] {
            precondition(MacControl.parse(other) == nil, other)
        }
        let area = CGRect(x: 0, y: 0, width: 320, height: 200)
        let label = Target(name: "Timeline", rect: CGRect(x: 20, y: 40, width: 200, height: 12))
        let other = Target(name: "Playhead", rect: label.rect.offsetBy(dx: 0, dy: 40))
        let outside = Target(name: "Timeline", rect: label.rect.offsetBy(dx: 200, dy: 0))
        precondition(MacControl.playheadLabel(in: [label], window: area)?.rect == label.rect)
        for invalid in [[], [label, label], [label, other], [outside]] {
            precondition(MacControl.playheadLabel(in: invalid, window: area) == nil)
        }
        // Opaque IDs only. A synthetic producer owns every reading and write.
        typealias Reading = MacControl.PausedPlayer
        let window = AXUIElementCreateApplication(123), button = AXUIElementCreateApplication(456)
        let slider = AXUIElementCreateApplication(789)
        func sample(_ percent: Double, _ change: String = "") -> Reading? {
            let doc = (change == "document" ? "file:///B" : "file:///A") as CFString
            let player = MacControl.Transport(window: change == "window" ? button : window,
                item: change == "button" ? window : button,
                document: change == "unknown" ? .absent : .init(.success, doc), playing: change == "playing")
            let hit = AX.PointerTarget(element: change == "slider" ? window : slider, window: window,
                bounds: CGRect(x: change == "moved" ? 10 : 5, y: 40, width: 220, height: 14),
                windowBounds: CGRect(x: 0, y: 0, width: 300, height: 150), label: "Playhead",
                role: change == "indicator" ? kAXProgressIndicatorRole : kAXSliderRole)
            let high: Double = change == "range" ? 500 : change == "empty" ? -20 : 180
            let dial = MacControl.Playhead(hit: hit, low: -20, high: high, percent: percent)
            return Reading(player, dial: dial, enabled: change != "disabled", writable: change != "read-only")
        }
        for issue in ["unknown", "playing", "indicator", "read-only", "disabled", "empty", "window"] {
            precondition(sample(20, issue) == nil, issue)
        }
        for invalid: Double in [.nan, .infinity, -0.1, 101] { precondition(sample(invalid) == nil) }
        let original = sample(10)!, target = sample(37.5)!
        final class Probe: @unchecked Sendable {
            var samples = [Reading?]()
            var writes = [Double]()
            func read() -> Reading? { samples.isEmpty ? nil : samples.removeFirst() }
        }
        for (upper, goal, value) in [(12.0, 37.5, 4.5), (1.0, 0, 0), (3600.0, 100, 3600)] {
            func player(_ percent: Double) -> Reading {
                let dial = MacControl.Playhead(hit: original.dial.hit, low: 0, high: upper, percent: percent)
                return Reading(original.player, dial: dial, enabled: true, writable: true)!
            }
            let probe = Probe()
            probe.samples = [player(10), player(10), player(goal), player(goal)]
            _ = try await MacControl.setPosition(.position(goal), read: { probe.read() }, write: { _, raw in
                probe.writes.append(raw)
                return .success
            }, check: { _, _ in try Task.checkCancellation() })
            precondition(probe.writes == [value])
        }
        for (start, offset, destination) in [(10.0, 27.5, 37.5), (65, -27.5, 37.5),
                                              (10, -50, 0), (80, 40, 100), (100, 20, 100)] {
            for changedBeforeWrite in [false, true] {
                let probe = Probe()
                probe.samples = [sample(start), sample(changedBeforeWrite ? start - 1 : start),
                                 sample(destination), sample(destination)]
                let response = try? await MacControl.setPosition(.offset(offset), read: { probe.read() }, write: { element, value in
                    precondition(CFEqual(element, slider) && probe.writes.isEmpty)
                    probe.writes.append(value)
                    return .success
                }, check: { _, _ in try Task.checkCancellation() })
                let fixed = changedBeforeWrite || start == destination
                precondition(probe.writes == (fixed ? [] : [destination * 2 - 20]))
                precondition(response == (changedBeforeWrite ? nil : String(format: "Paused at %.1f%%", destination)))
            }
        }
        // Integer ticks need not coincide with the requested fraction.
        // Keep the request precise and report only a stable observed position.
        for mode in ["rounded", "truncated", "backward", "far", "near start", "drift", "endpoint"] {
            let probe = Probe()
            let goal = mode == "endpoint" ? 100.0 : 62.5
            let from = mode == "backward" ? 90.0 : mode == "near start" ? 62.49 : 10.0
            let position = mode == "endpoint" ? 99.9 : mode == "far" ? 62.8 :
                (mode == "truncated" ? 370.0 : 371.0) / 593 * 100
            let end = mode == "drift" ? 62.5 : position
            probe.samples = [sample(from), sample(from), sample(position), sample(end)]
            let result = try? await MacControl.setPosition(.position(goal), read: { probe.read() }, write: { _, value in
                probe.writes.append(value)
                return .success
            }, check: { _, _ in try Task.checkCancellation() })
            precondition(probe.writes == [goal * 2 - 20])
            if ["rounded", "truncated", "backward"].contains(mode) {
                precondition(result == String(format: "Paused at %.1f%% (requested 62.5%%)", position), mode)
            } else { precondition(result == nil, mode) }
        }
        for mode in ["normal", "already", "stale", "moving", "document", "range", "slider", "moved", "button",
                     "stop", "failure", "lost", "changed", "transient", "wrong"] {
            let probe = Probe()
            probe.samples = [original, original, target, target]
            switch mode {
            case "already": probe.samples = [target, target]
            case "stale": probe.samples.insert(original, at: 2)
            case "moving": probe.samples[1] = sample(11)
            case "document", "range", "slider", "moved", "button": probe.samples[1] = sample(10, mode)
            case "lost": probe.samples[2] = nil
            case "changed": probe.samples[3] = sample(37.5, "document")
            case "transient": probe.samples[3] = original
            case "wrong": probe.samples[2] = sample(38)
            default: break
            }
            let result = try? await MacControl.setPosition(.position(37.5), read: { probe.read() }, write: { element, value in
                precondition(CFEqual(element, slider) && probe.writes.isEmpty)
                probe.writes.append(value)
                return mode == "failure" ? .cannotComplete : .success
            }, check: { _, writing in
                if writing && mode == "stop" { throw CancellationError() }
            })
            let success = ["normal", "already", "stale"].contains(mode)
            let wrote = ["normal", "stale", "failure", "lost", "changed", "transient", "wrong"].contains(mode)
            precondition((result == "Paused at 37.5%") == success, mode)
            precondition(probe.writes == (wrote ? [55.0] : []), mode)
        }
        // A slider can publish the exact request before rounding to its
        // own increments. No provisional value by itself proves a seek.
        let rounded = sample(37.4)!
        for mode in ["settled", "late", "incomplete", "before", "after", "backtrack", "swapped", "never"] {
            let probe = Probe()
            probe.samples = [original, original, target, rounded, rounded]
            var gap: Int?
            switch mode {
            case "late": probe.samples = Array(repeating: original, count: 11) + [rounded, rounded]
            case "incomplete": gap = 3
            case "before": gap = 4
            case "after": gap = 2
            case "backtrack": probe.samples[3] = original
            case "swapped": probe.samples[3] = sample(37.4, "slider")
            case "never": probe.samples = Array(repeating: original, count: 12) + [target, target]
            default: break
            }
            let missing = gap
            let response = try? await MacControl.setPosition(.position(37.5), read: {
                let unavailable = probe.samples.count == missing
                let reading = probe.read()
                if unavailable { throw MacControl.SeekRead.incomplete }
                return reading
            }, write: { _, value in probe.writes.append(value); return .success },
               check: { _, _ in try Task.checkCancellation() })
            if ["settled", "late", "incomplete"].contains(mode) {
                precondition(response == "Paused at 37.4% (requested 37.5%)", mode)
            } else { precondition(response == nil, mode) }
            precondition(probe.writes == (mode == "before" ? [] : [55.0]), mode)
        }
        for blockWrite in [false, true] {
            let (events, signal) = AsyncStream<Void>.makeStream()
            let release = DispatchSemaphore(value: 0), probe = Probe()
            probe.samples = [original, original, target, target]
            let job = Task {
                defer { signal.finish() }
                return try await MacControl.setPosition(.position(37.5), read: {
                    if !blockWrite && probe.samples.count == 3 {
                        signal.yield(())
                        precondition(release.wait(timeout: .now() + 2) == .success)
                    }
                    return probe.read()
                }, write: { _, value in
                    probe.writes.append(value)
                    signal.yield(())
                    precondition(release.wait(timeout: .now() + 2) == .success)
                    return .success
                }, check: { _, _ in try Task.checkCancellation() })
            }
            var iterator = events.makeAsyncIterator()
            guard await iterator.next() != nil else { preconditionFailure("Did not reach seek cancellation") }
            job.cancel()
            release.signal()
            do { _ = try await job.value; preconditionFailure("Seek succeeded after Stop") }
            catch is CancellationError {}
            precondition(probe.writes.count == (blockWrite ? 1 : 0))
        }
        print("Seek parsing, slider proof, single write, stable receipts and cancellation passed.")
    }

    static func checkTransport() async throws {
        // Opaque identities only. Never read from or send input to an app.
        typealias Sample = MacControl.Transport
        let window = AXUIElementCreateApplication(123), button = AXUIElementCreateApplication(456)
        func sample(_ playing: Bool, _ change: String = "") -> Sample {
            let document = (change == "document" ? "file:///B" : "file:///A") as CFString
            return Sample(window: change == "window" ? button : window, item: change == "button" ? window : button,
                          document: .init(.success, document), playing: playing)
        }
        final class Probe: @unchecked Sendable {
            var reads: [Sample?] = []
            var presses = 0
            func read() -> Sample? { reads.isEmpty ? nil : reads.removeFirst() }
        }
        for play in [true, false] {
            let initial = sample(!play), desired = sample(play)
            for reason in ["normal", "already", "window", "button", "document", "stale", "flipped", "stop", "failed"] {
                let probe = Probe()
                probe.reads = [initial, initial, nil, desired]
                switch reason {
                case "already": probe.reads = [desired]
                case "window", "button", "document": probe.reads[2] = sample(play, reason)
                case "stale": probe.reads[1] = sample(!play, "button")
                case "flipped": probe.reads[1] = desired
                default: break
                }
                let result = try? await MacControl.setPlayback(play, read: { probe.read() }, press: { item in
                    precondition(CFEqual(item, button))
                    probe.presses += 1
                    return reason == "failed" ? .cannotComplete : .success
                }, check: { writing in
                    if writing && reason == "stop" { throw CancellationError() }
                })
                precondition((result != nil) == ["normal", "already"].contains(reason), reason)
                let noInput = ["already", "stale", "flipped", "stop"].contains(reason)
                precondition(probe.presses == (noInput ? 0 : 1), reason)
            }
        }
    }

    static func checkPlaybackToggle() async throws {
        typealias Sample = MacControl.Transport
        precondition(MacControl.checkedPlayback(kCFBooleanTrue) == true)
        precondition(MacControl.checkedPlayback(0 as NSNumber) == false)
        for invalid: CFTypeRef? in [nil, "1" as CFString, 2 as NSNumber, (-1) as NSNumber, 0.5 as NSNumber] {
            precondition(MacControl.checkedPlayback(invalid) == nil)
        }
        // Opaque identities. No windows, receiver or desktop calls.
        let window = AXUIElementCreateApplication(123), button = AXUIElementCreateApplication(456)
        let slider = AXUIElementCreateApplication(789)
        func sample(_ on: Bool, _ position: Double, _ change: String = "") -> Sample {
            let doc = (change == "document" ? "file:///B" : "file:///A") as CFString
            let area = CGRect(x: 0, y: 0, width: 300, height: 150)
            let target = AX.PointerTarget(element: button, window: window,
                bounds: CGRect(x: change == "moved" ? 1 : 0, y: 0, width: 30, height: 24),
                windowBounds: area, label: "Play/Pause", role: kAXCheckBoxRole)
            let hit = AX.PointerTarget(element: change == "slider" ? window : slider, window: window,
                bounds: CGRect(x: 5, y: 40, width: 220, height: 14),
                windowBounds: area, label: "Playhead", role: kAXSliderRole)
            let dial = MacControl.Playhead(hit: hit, low: 0, high: change == "range" ? 30 : 12, percent: position)
            return Sample(window: window, item: button, document: .init(.success, doc),
                          playing: on, toggle: change == "role" ? nil : (target, dial))
        }
        final class Queue: @unchecked Sendable {
            var samples = [Sample]()
            var pressed = false
            func read() -> Sample? { samples.isEmpty ? nil : samples.removeFirst() }
        }
        for play in [true, false] {
            let base = sample(!play, 10), fresh = sample(!play, play ? 10 : 12)
            for changed in ["document", "slider", "range", "moved", "role"] {
                precondition(!base.sameTarget(sample(!play, 10, changed)))
            }
            for mode in ["normal", "already", "wrong initial motion", "after press", "slider", "stop"] {
                let q = Queue()
                q.samples = [base, fresh]
                if mode == "wrong initial motion" { q.samples[1] = sample(!play, play ? 12 : 10) }
                for index in 0..<18 {
                    let moves = mode == "after press" ? !play : play
                    let change = mode == "slider" && index == 1 ? "slider" : ""
                    q.samples.append(sample(play, 14 + (moves ? Double(index) : 0), change))
                }
                let goal = mode == "already" ? !play : play
                let result = try? await MacControl.setPlayback(goal, read: { q.read() }, press: { item in
                    precondition(!q.pressed && CFEqual(item, button))
                    q.pressed = true
                    return .success
                }, check: { writing in
                    if writing && mode == "stop" { throw CancellationError() }
                })
                precondition((result != nil) == ["normal", "already"].contains(mode), mode)
                precondition(q.pressed == ["normal", "after press", "slider"].contains(mode), mode)
            }
        }
    }

    static func checkPlaybackCancellation() async throws {
        let sample = MacControl.Transport(window: AXUIElementCreateApplication(123),
                                          item: AXUIElementCreateApplication(456), document: .absent,
                                          playing: false)
        let (events, started) = AsyncStream<Void>.makeStream()
        let release = DispatchSemaphore(value: 0)
        let job = Task {
            defer { started.finish() }
            return try await MacControl.setPlayback(true, read: { sample }, press: { _ in
                started.yield(())
                // A slow player can acknowledge the press after Stop. Make
                // sure its wait never occupies the main actor or confirms later.
                precondition(release.wait(timeout: .now() + 2) == .success)
                return .success
            }, check: { _ in try Task.checkCancellation() })
        }
        var iterator = events.makeAsyncIterator()
        guard await iterator.next() != nil else { preconditionFailure("No native press") }
        job.cancel()
        release.signal()
        do {
            _ = try await job.value
            preconditionFailure("Returned success after Stop")
        } catch is CancellationError {}
    }

    static func checkFullScreenConfirmation() async throws {
        for status in [AXError.success, .cannotComplete, .failure] {
            let observations = OSAllocatedUnfairLock(initialState: 0)
            try await MacControl.confirmFullScreen(after: status, check: {}) { index in
                observations.withLock { $0 += 1 }
                return index != 1
            }
            precondition(observations.withLock { $0 } == (status == .success ? 1 : 4))
        }
        for enter in [true, false] {
            let requested = enter ? "enter full screen" : "exit full screen"
            let opposite = enter ? "exit full screen" : "enter full screen"
            precondition(MacControl.fullScreenMenuIndex(["zoom", requested], enter: enter) == 1)
            for ambiguous in [[], ["zoom"], [opposite], [requested, requested], [requested, opposite]] {
                precondition(MacControl.fullScreenMenuIndex(ambiguous, enter: enter) == nil)
            }
        }
        let sparse = OSAllocatedUnfairLock(initialState: 0)
        try await MacControl.confirmFullScreen(after: .cannotComplete, check: {}) { index in
            sparse.withLock { $0 = index }
            if index == 7 { return false }
            return index % 5 == 4 ? true : nil
        }
        precondition(sparse.withLock { $0 } == 14)
        do {
            try await MacControl.confirmFullScreen(after: .illegalArgument, check: {}) { _ in
                preconditionFailure("A rejected request must not poll")
            }
            preconditionFailure("Accepted a rejected request")
        } catch is Problem {}
        do {
            try await MacControl.confirmFullScreen(after: .success, check: {}) { index in
                precondition(index == 0, "A different window must end confirmation immediately")
                throw Problem("The focused window changed.")
            }
            preconditionFailure("Accepted a different window")
        } catch is Problem {}
        let (events, started) = AsyncStream<Void>.makeStream()
        let release = DispatchSemaphore(value: 0)
        let job = Task {
            defer { started.finish() }
            try await MacControl.confirmFullScreen(after: .success, check: { try Task.checkCancellation() }) { _ in
                started.yield(())
                precondition(release.wait(timeout: .now() + 2) == .success)
                return true
            }
        }
        var iterator = events.makeAsyncIterator()
        guard await iterator.next() != nil else { preconditionFailure("No full-screen observation") }
        job.cancel()
        release.signal()
        do {
            try await job.value
            preconditionFailure("Returned success after cancellation during verification")
        } catch is CancellationError {}
    }

    static func checkMenuOpening() async throws {
        typealias Menu = MacControl.TopMenu
        let bar = AXUIElementCreateApplication(1), item = AXUIElementCreateApplication(2)
        let alternate = AXUIElementCreateApplication(3)
        let front = Menu.Window.identified(AXUIElementCreateApplication(4))
        let other = Menu.Window.identified(AXUIElementCreateApplication(5))
        func menu(_ state: Menu.State, window: Menu.Window = .absent(.noValue),
                  replacement: AXUIElement? = nil) -> Menu {
            Menu(bar: bar, item: replacement ?? item, window: window, state: state)
        }
        let closed = menu(.selected(false)), opened = menu(.selected(true))
        let hidden = menu(.visibleChildren(false)), exposed = menu(.visibleChildren(true))
        let inWindow = menu(.selected(false), window: front)
        let openedInWindow = menu(.selected(true), window: front)
        let cases: [(String, [Menu], AXError, Bool?, Int)] = [
            ("already open", [opened, opened], .success, false, 0),
            ("no focused window", [closed, closed, opened], .success, true, 1),
            ("wrong initial planned window", [closed, closed, opened], .success, nil, 0),
            ("matching planned window", [inWindow, inWindow, openedInWindow], .success, true, 1),
            ("visible transition", [hidden, hidden, exposed], .success, true, 1),
            ("one transient selection is not confirmation", [closed, closed, opened, closed], .success, nil, 1),
            ("separate selections are not consecutive", [closed, closed, opened, closed, opened, closed], .success, nil, 1),
            ("cached visible children", [exposed, exposed], .success, nil, 0),
            ("unchanged selection", [closed, closed, closed], .success, nil, 1),
            ("selection evidence disappears", [closed, closed, exposed], .success, nil, 1),
            ("unacknowledged transition", [closed, closed, opened, opened], .cannotComplete, true, 1),
            ("rejected press", [closed, closed, opened], .actionUnsupported, nil, 1),
            ("replaced menu", [closed, menu(.selected(false), replacement: alternate)], .success, nil, 0),
            ("different focused window", [inWindow, menu(.selected(false), window: other)], .success, nil, 0),
            ("focus lost at dispatch", [inWindow, inWindow], .success, nil, 0),
            ("temporary window loss", [inWindow, inWindow, opened, openedInWindow], .success, true, 1),
            ("focus return cannot authorize", [inWindow, inWindow, menu(.selected(true), window: other),
                                                   openedInWindow], .success, nil, 1),
        ]
        for (label, samples, status, expected, writes) in cases {
            let state = OSAllocatedUnfairLock(initialState: (read: 0, writes: 0))
            let result = try? await MacControl.openMenu(read: {
                state.withLock {
                    defer { $0.read += 1 }
                    return samples[min($0.read, samples.count - 1)]
                }
            }, beforePress: { _ in
                if label == "focus lost at dispatch" { throw Problem("The focused window changed.") }
            }, press: { target in
                precondition(CFEqual(target, item))
                state.withLock { $0.writes += 1 }
                return status
            }, expectedWindow: ["wrong initial planned window", "matching planned window"].contains(label)
                ? front : nil, check: { _ in try Task.checkCancellation() })
            precondition(result == expected && state.withLock { $0.writes } == writes, label)
        }
        for stopDuringVerification in [false, true] {
            let (events, started) = AsyncStream<Void>.makeStream()
            let release = DispatchSemaphore(value: 0)
            let state = OSAllocatedUnfairLock(initialState: (read: 0, writes: 0))
            let job = Task {
                defer { started.finish() }
                return try await MacControl.openMenu(read: {
                    let index = state.withLock { $0.read += 1; return $0.read }
                    if index == (stopDuringVerification ? 3 : 2) {
                        started.yield(())
                        precondition(release.wait(timeout: .now() + 2) == .success)
                    }
                    return index <= 2 ? closed : opened
                }, beforePress: { _ in }, press: { _ in
                    state.withLock { $0.writes += 1 }
                    return .success
                }, check: { _ in try Task.checkCancellation() })
            }
            var iterator = events.makeAsyncIterator()
            guard await iterator.next() != nil else { preconditionFailure("No menu observation") }
            job.cancel()
            release.signal()
            do {
                _ = try await job.value
                preconditionFailure("Menu returned success after Stop")
            } catch is CancellationError {}
            precondition(state.withLock { $0.writes } == (stopDuringVerification ? 1 : 0))
        }
        print("Native menu identity, opening evidence, one press and cancellation passed.")
    }

    static func main() async throws {
        try await checkFullScreenConfirmation()
        try await checkMenuOpening()
        try await checkSeek()
        try await checkPlaybackCancellation()
        try await checkTransport()
        try await checkPlaybackToggle()
        try checkFollowUps()
        checkPlayback()
        let controls: [(String, MacControl)] = [
            ("OK, can we play this song?", .playback(true)),
            ("OK, can we pause it for now?", .playback(false)),
            ("OK, that's cool. Can you pause it for now?", .playback(false)),
            ("Yeah, can we pause this song?", .playback(false)),
            ("Just pause it.", .playback(false)),
            ("Make it not full screen.", .fullScreen(false)),
            ("Exit full screen, yeah", .fullScreen(false)),
            ("Can you check my battery at the top?", .battery), ("What’s my battery percentage?", .battery),
            ("Can you play the song?", .playback(true)), ("Press play", .playback(true)),
            ("Pause music", .playback(false)), ("Can you make it full screen?", .fullScreen(true)),
            ("Full screen mode", .fullScreen(true)), ("Exit full screen", .fullScreen(false)),
            ("Mac desktop.", .desktop), ("Go back to my home like desktop.", .desktop),
            ("Yeah, the home screen desktop.", .desktop), ("Show desktop", .desktop),
            ("Open the Window menu", .menu("window")), ("Can you search in here?", .search),
            ("Can you turn the volume up?", .adjust("volume", 1)), ("Volume down", .adjust("volume", -1)),
            ("Turn up the brightness", .adjust("brightness", 1)), ("Lower screen brightness", .adjust("brightness", -1))
        ]
        for (text, action) in controls { precondition(MacControl.parse(text) == action, text) }
        for text in ["don't play music", "play the first song", "Can you not click it?",
                     "Can we not pause it?", "Can we pause this song and open Slack?",
                     "Can we play this song by a different artist?", "Can we play this song tomorrow?",
                     "type turn the volume up", "show desktop 2", "read battery then close the app",
                     "explain brightness up", "open the window menu and delete", "Volume up 100%"] {
            precondition(MacControl.parse(text) == nil, text)
        }
        precondition(MacControl.adjusted(0.99, lower: 0, upper: 1, direction: 1) == 1)
        precondition(MacControl.adjusted(1, lower: 0, upper: 100, direction: -1) == 0)
        precondition(MacControl.adjusted(50, lower: 0, upper: 100, direction: 1) == 56.25)
        precondition(MacControl.adjusted(5, lower: 0, upper: 1, direction: 1) == nil)
        if let level = MacControl.batteryLevel() {
            precondition((0...100).contains(level))
            print("Read an internal battery level through IOKit")
        }
        precondition(Local.commands("Press Command comma") == [Step("key", "cmd+,")])
        precondition(Local.commands("Command plus F") == [Step("key", "command+f")])
        precondition(Local.commands("Press Command Shift P") == [Step("key", "command+shift+p")])
        precondition(Local.commands("Can you scroll down the page at all?") == [Step("scroll", "", [-470])])
        for goal in ["Can we scroll on the far left?", "Scroll on the locations on the left.",
                     "Can you scroll down on the left?"] {
            precondition(Local.commands(goal) == [Step("scroll", "left", [-470])], goal)
        }
        precondition(Local.scrollSide("I want to see my messages so just scroll down on the left.") == "left")
        precondition(Local.scrollSide("On the left, we scroll.") == "left")
        precondition(Local.scrollSide("Scroll on the left then on the right") == "")
        precondition(Local.scrollSide("Don't scroll on the left") == "")
        precondition(Local.commands("Can we not scroll down on the left at all?") == nil)
        precondition(Local.commands("OK can we open up the weather app?") == [Step("open", "the weather app")])
        precondition(Local.commands("Can we open a new tab?") == nil)
        precondition(MacNavigation.parse("OK can we open Spotlight?") == .spotlight(nil))
        try ModelUsage.check(requests: 119, total: 0.093)
        for (requests, total, reason) in [(120, 0.093, "120 model requests"), (34, 2.0, "$2")] {
            do {
                try ModelUsage.check(requests: requests, total: total)
                fatalError("Usage guard did not stop")
            } catch let error as Problem { precondition(error.why.contains(reason)) }
        }
        precondition(Local.commands("Open up?")?.first?.op != "open")
        precondition(Local.commands("You open up Slack") == [Step("open", "slack")])
        precondition(MacNavigation.parse("Can you open Spotlight to search for an app?") == .spotlight(nil))
        precondition(MacNavigation.parse("Command plus Space") == .spotlight(nil))
        precondition(MacNavigation.parse("Open Spotlight to find Calculator") == .spotlight("Calculator"))
        precondition(TestAudit.Intent.parse("Missed the button, test note here.") == .note("Missed the button"))
        precondition(TestAudit.Intent.parse("Test log, missed it.") == .note("missed it."))
        precondition(TestAudit.Intent.parse("But the test note I had to click it.") == .note("I had to click it."))
        precondition(TestAudit.Intent.parse("A test note make sure it logs.") == .note("make sure it logs."))
        let feedback = "I had to do that test note I had."
        precondition(TestAudit.Intent.parse(feedback) == .note(feedback))
        precondition(TestAudit.Intent.parse(feedback, recording: false) == nil)
        precondition(TestAudit.Intent.parse("Type a test note about the app") == nil)
        precondition(TestAudit.Intent.parse("Type the test note.") == nil)
        for text in ["Enter text the test note", "Click Subject then type the test note",
                     "Show a note saying test note", "Insert text Blue. Make sure everything is being logged."] {
            precondition(TestAudit.Intent.parse(text) == nil, text)
        }
        precondition(MacControl.parse("Show note menu") == nil)
        precondition(MacControl.parse("Open the Note menu") == .menu("note"))
        precondition(MacControl.parse("Show me how to open the Edit menu") == nil)
        precondition(MacControl.parse("Open an editor then click File menu") == nil)
        precondition(TestAudit.Intent.parse("Missed the button test note", recording: false) == nil)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let audit = TestAudit(folder: folder)
        let session = Session(audit: audit)
        // Guard before consulting cloud eligibility or attempting capture.
        for text in ["What is open? No cloud.", "Summarize this locally.", "Show me the API key."] {
            do {
                try await session.plan(goal: text, prior: ("[]", 0))
                preconditionFailure("Off-device fallback")
            } catch let problem as Problem {
                precondition(problem.why.contains("kept the instruction") && session.requests == 0)
            }
        }
        session.log("input", ["value": "before"])
        precondition(audit.latest == nil && !session.bar.testActive)
        precondition(session.bar.options().item(withTitle: "Start Test Session…") != nil)
        try audit.start()
        precondition(session.bar.testActive && session.bar.options().item(withTitle: "Mark a Problem") != nil)
        let file = audit.latest!
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        precondition(attrs[.posixPermissions] as? Int == 0o600)
        session.hear("interim-private", false)
        session.hear("Add a note saying Hello", true)
        await session.task?.value
        session.submit("Test note: expected a new document")
        session.bar.onFlag()
        let previous = session.history
        session.cloud = true
        session.hear("OK, test note: wrong window.", true)
        session.hear("Just make sure you log this.", true)
        session.hear("Are you logging this?", true)
        precondition(!session.active && session.requests == 0 && session.history.isEmpty)
        session.cloud = false
        session.history = previous
        session.log("click", ["source": "ax_press", "x": -100.5, "y": 7, "label": "hidden"])
        session.log("click_observed", ["screen_changed": true, "target_changed": false])
        session.log("cost", ["usd": 0.00125, "raw": "hidden"])
        precondition(!session.active && session.requests == 0 && !session.history.context.json.contains("expected"))
        session.submit("Display 999")
        await session.task?.value
        session.submit("Wait", direct: [Step("wait", "", [1000])])
        let job = session.task
        session.takeover("mouse")
        await job?.value
        let sensitive = ["Use PIN 7821", "OTP is 218019", "verification code 121234",
                         "one-time code 876543", "session token ephemeral", "refresh_token = ephemeral"]
        for text in ["Pin this note"] + sensitive {
            audit.record("reply", ["value": text], revision: 0, display: 0, target: 0, front: nil)
        }
        session.log("reply", ["value": "sk-or-secret-example"])
        session.log("error", ["reason": "password hunter2"])
        session.log("model_request", ["prompt": "hidden", "value": "hidden", "frame": 42,
                                      "history_turns": 3, "blocked_points": 1, "prompt_bytes": 700])
        session.hear("End test session", true)
        precondition(!session.bar.testActive && !audit.recording)
        session.log("input", ["value": "after-end"])
        let contents = try String(contentsOf: file, encoding: .utf8)
        for secret in ["before", "after-end", "interim-private", "secret-example", "hunter2", "hidden"] {
            precondition(!contents.contains(secret), secret)
        }
        let rows = try contents.split(separator: "\n").map {
            try JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any]
        }
        func events(_ name: String) -> [[String: Any]] { rows.filter { $0["event"] as? String == name } }
        precondition(rows.first?["event"] as? String == "session_started")
        precondition(rows.last?["event"] as? String == "session_ended")
        precondition(events("transcript").contains { $0["text"] as? String == "Add a note saying Hello" })
        precondition(events("reply").first?["text"] as? String == "Hello")
        precondition(events("accepted").count == 3)
        precondition(events("test_note").count == 4 && events("test_note").first?["command"] as? Int == 1)
        precondition(events("test_note")[2]["text"] as? String == "wrong window.")
        precondition(events("click").first?["x"] as? Double == -100.5)
        precondition(events("cost").first?["usd"] as? Double == 0.00125)
        precondition(events("click_observed").first?["target_changed"] as? Bool == false)
        precondition(events("error").first?["command"] as? Int == 2 && events("error").first?["reason"] != nil)
        precondition(events("takeover").first?["source"] as? String == "mouse")
        precondition(events("interrupted").first?["command"] as? Int == 3)
        precondition(events("model_request").first?["frame"] as? Int == 42)
        precondition(events("model_request").first?["history_turns"] as? Int == 3)
        precondition(events("model_request").first?["blocked_points"] as? Int == 1)
        let replies = events("reply").compactMap { $0["text"] as? String }
        precondition(replies.contains("Pin this note"))
        precondition(replies.filter { $0 == "[redacted]" }.count >= sensitive.count + 1)
        for text in sensitive { precondition(!contents.contains(text)) }
        precondition(events("reply").last?["text"] as? String == "[redacted]")
        try audit.start(duration: 0.02)
        try await delay(100)
        session.log("input", ["value": "expired"])
        let latest = try String(contentsOf: audit.latest!, encoding: .utf8)
        precondition(!audit.recording && file != audit.latest && latest.contains("timeout") && !latest.contains("expired"))
        try audit.start()
        precondition(session.history.isEmpty)
        session.submit("Open Morgan's DM", direct: [Step("wait", "", [2000])])
        let pending = session.task
        session.hear("Write test note cause the click missed.", true)
        session.hear("Just in the test note, we need to make sure we're logging.", true)
        precondition(session.active && session.history.viewConversation)
        session.hear("You're clicking in all the wrong places I just hope this is being.", true)
        session.hear("Recorded.", true)
        await pending?.value
        precondition(!session.active && session.history.context.json.contains("interrupted"))
        session.hear("Yeah, it's not working at all.", true)
        precondition(!session.history.context.json.contains("logging") && !session.active)
        session.hear("OK, right stop the test.", true)
        precondition(!audit.recording && session.history.isEmpty && session.requests == 0)
        let replay = try String(contentsOf: audit.latest!, encoding: .utf8)
        precondition(replay.components(separatedBy: "\"event\":\"test_note\"").count == 5)
        precondition(replay.components(separatedBy: "\"event\":\"accepted\"").count == 2)
        try audit.start()
        session.hide()
        precondition(!audit.recording)
        precondition(Local.commands("Open up Slack.") == [Step("open", "slack")])
        precondition(TestAudit.Intent.parse("OK test note") == .note(""))
        precondition(TestAudit.Intent.parse("OK we’re gonna stop this experiment.") == .stopExperiment)
        precondition(TestAudit.Intent.parse("Type test note") == nil)
        precondition(TestAudit.Intent.parse("Write test note", recording: false) == nil)
        precondition(TestAudit.Intent.parse("Right, test note, missed it.") == .note("missed it."))
        precondition(TestAudit.Intent.parse("Yeah, it's not working at all.", recording: false) == nil)
        precondition(TestAudit.Intent.parse("You're clicking the wrong row", recording: false)
            == .feedback("You're clicking the wrong row"))
        precondition(TestAudit.Intent.parse("Type I am writing a test note") == nil)
        for goal in ["Open Morgan’s DM", "open Morgan's DM's", "Open a direct message with Morgan"] {
            precondition(Local.commands(goal) == nil && Local.inAppTarget(goal))
        }
        precondition(TestAudit.Intent.parse("OK test note", recording: false) == .note(""))
        precondition(TestAudit.Intent.parse("Log this", recording: false) == nil)
        precondition(TestAudit.Intent.parse("Wrong window. Make sure this is all being logged.") == .note("Wrong window"))
        precondition(MacNavigation.parse("Press Command Space.") == .spotlight(nil))
        precondition(MacNavigation.parse("Press cmd+space") == .spotlight(nil))
        precondition(MacNavigation.parse("Press Command Space then type hello") == nil)
        precondition(MacNavigation.parse("Please open Spotlight.") == .spotlight(nil))
        precondition(MacNavigation.parse("Search Spotlight for Slack") == .spotlight("Slack"))
        for text in ["open control panel", "Show Control Center", "open the Control Centre"] {
            precondition(MacNavigation.parse(text) == .controlCentre)
        }
        for text in ["type open spotlight", "Open Control Centre and turn off Focus", "click Spotlight",
                     "search Spotlight for Slack then press return", "Open Slack"] {
            precondition(MacNavigation.parse(text) == nil)
        }
        // A test note suffix must never consume an interruption.
        try audit.start()
        for phrase in ["stop the test log", "stop test logs", "cancel test log", "halt test log",
                       "stop now, test note", "/ask stop", "/ask stop now, test note", "could you please stop"] {
            for spoken in [false, true] {
                session.submit("Wait", direct: [Step("wait", "", [1500])])
                precondition(session.active)
                let pending = session.task
                if spoken { session.hear(phrase, true) } else { session.submit(phrase) }
                precondition(!session.active && session.requests == 0, phrase)
                await pending?.value
            }
        }
        session.submit("Wait", direct: [Step("wait", "", [1500])])
        session.submit("Stop the test")
        precondition(!audit.recording && !session.active)
        session.drive.protectedPID = getpid()
        session.cloud = true
        for (text, _) in controls {
            session.submit(text, source: "partial")
            precondition(!session.active)
            session.submit(text)
            await session.task?.value
            precondition(session.requests == 0 && session.bar.status.stringValue == "Paused", text)
        }
        session.submit("Open Spotlight")
        await session.task?.value
        precondition(session.requests == 0 && session.bar.status.stringValue == "Paused")
        print("Test audit, voice, notes, redaction, interruptions, expiry and system routing passed")
    }
}
