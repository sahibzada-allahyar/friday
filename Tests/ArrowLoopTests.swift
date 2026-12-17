import Foundation

@main @MainActor struct ArrowLoopTests {
    struct TurnLog { let failed: [Int]; let unavailable: [String] }

    typealias View = ArrowLoop.View<Int, Int>

    // Exercise interrupted and retried provider reads without a model or desktop events.
    static func attemptTimings() async throws -> Int {
        let cases = [("incomplete", "retryable"), ("answer", "parsed"), ("wrong format", "retryable"),
                     ("stop", "cancelled"), ("cancelled stream", "cancelled"), ("changed", "stale"),
                     ("revoked", "stale"), ("timeout", "timeout"), ("expired", "timeout"), ("failure", "failed")]
        var rows: [(String, [String: Any])] = []
        for (index, item) in cases.enumerated() {
            let (mode, expected) = item
            let approval = ArrowLoop.Approval()
            let deadline: Double? = mode == "expired" ? clockMS() + 1 : nil
            let job = Task {
                try await approval.timedDecision(attempt: index + 1, turn: 2, bytes: 123, deadline: deadline,
                                                 log: { rows.append(($0, $1)) }) {
                    let raw = try await approval.reading({
                        try await delay(4)
                        switch mode {
                        case "stop": withUnsafeCurrentTask { $0?.cancel() }
                        case "cancelled stream": throw URLError(.cancelled)
                        case "timeout": throw URLError(.timedOut)
                        case "incomplete": throw ArrowLoop.RetryDecision()
                        case "failure": throw Problem("private provider data")
                        case "wrong format": return "private non-command"
                        default: break
                        }
                        return "right"
                    }, checking: { _ in
                        if mode == "changed" { throw ArrowLoop.Refresh(since: 1) }
                        if mode == "revoked" { throw Problem("private window") }
                    }, revoked: {})
                    try ArrowLoop.checkDeadline(deadline)
                    do { return try ArrowLoop.Reply(raw, withQuestion: false) }
                    catch { throw ArrowLoop.RetryDecision() }
                }
            }
            let reply = try? await job.value
            precondition(reply?.direction == (expected == "parsed" ? "right" : nil))
            precondition(rows.count == 2 * (index + 1))
            let (launch, first) = rows[2 * index], (terminal, last) = rows[2 * index + 1]
            precondition(launch == "model_request" && terminal == "steer_timing")
            precondition(Set(first.keys) == ["phase", "count", "turn", "images", "bytes"])
            precondition(Set(last.keys) == ["phase", "source", "count", "turn", "duration_ms"])
            precondition(first["phase"] as? String == "steer" && last["phase"] as? String == "model")
            precondition(first["images"] as? Int == 1 && first["bytes"] as? Int == 123)
            precondition([first, last].allSatisfy { $0["count"] as? Int == index + 1 && $0["turn"] as? Int == 2 })
            precondition(last["source"] as? String == expected && (last["duration_ms"] as? Double ?? 0) > 0)
        }
        // A replaced stream can finish unwinding after a newer decision.
        let (started, listener) = AsyncStream<Void>.makeStream()
        var pending: CheckedContinuation<Void, Never>?
        let old = Task {
            try await ArrowLoop.Approval().timedDecision(attempt: 31, turn: 4, bytes: 20, deadline: nil,
                                                         log: { rows.append(($0, $1)) }) {
                await withCheckedContinuation { pending = $0; listener.finish() }
                try Task.checkCancellation()
                return try ArrowLoop.Reply("left", withQuestion: false)
            }
        }
        for await _ in started {}
        precondition(pending != nil)
        old.cancel()
        let next = try await ArrowLoop.Approval().timedDecision(attempt: 33, turn: 0, bytes: 40, deadline: nil,
                                                                log: { rows.append(($0, $1)) }) {
            try ArrowLoop.Reply("right", withQuestion: false)
        }
        pending?.resume()
        let previous = try? await old.value
        precondition(previous == nil && next.direction == "right")
        let last = rows.suffix(4)
        precondition(last.compactMap { $0.1["count"] as? Int } == [31, 33, 33, 31])
        precondition(last.compactMap { $0.1["turn"] as? Int } == [4, 0, 0, 4])
        precondition(last.compactMap { $0.1["source"] as? String } == ["parsed", "cancelled"])
        return cases.count + 1
    }

    static func main() async throws {
        var cases = try await attemptTimings()
        for limit in 1...12 {
            let text = "/steer \(limit) move toward the destination"
            let request = try ArrowLoop(text, source: "typed")
            precondition(request.limit == limit && ArrowLoop.claims(text))
            precondition((try? ArrowLoop(text, source: "voice")) == nil)
            cases += 1
        }
        for raw in ["Steer for three moves toward the yellow marker", "Please steer up to 3 moves, toward the yellow marker",
                    "Friday, steer for up to three moves. Toward the yellow marker",
                    "Take over for three moves toward the yellow marker",
                    "Hey Friday, please take over for 3 moves, toward the yellow marker"] {
            precondition(ArrowLoop.claims(raw))
            for source in ["voice", "typed"] {
                let handoff = try ArrowLoop(raw, source: source)
                precondition(handoff.limit == 3 && handoff.goal.lowercased() == "toward the yellow marker")
                cases += 1
            }
            precondition((try? ArrowLoop(raw, source: "partial")) == nil)
        }
        let window = CGRect(x: -810, y: 40, width: 720, height: 480)
        let casesWithRegion = [
            ("/steer 3 observe right half, toward the marker", "typed", "right half", CGRect(x: -450, y: 40, width: 360, height: 480)),
            ("/steer 1 observe center, toward the marker", "typed", "center", CGRect(x: -720, y: 100, width: 540, height: 360)),
            ("Steer for three moves, observe the top third of this window, toward the marker", "voice", "top third", CGRect(x: -810, y: 40, width: 720, height: 160)),
            ("Steer for three moves observe the left half of this window toward the marker", "voice", "left half", CGRect(x: -810, y: 40, width: 360, height: 480)),
            ("Take over for one move, observe bottom half of this window, toward the marker", "voice", "bottom half", CGRect(x: -810, y: 280, width: 720, height: 240)),
        ]
        for (raw, source, label, area) in casesWithRegion {
            let request = try ArrowLoop(raw, source: source)
            precondition(ArrowLoop.claims(raw) && request.goal == "toward the marker")
            precondition(request.observedRegion?.label == label && request.observedRegion?.area(in: window) == area)
            cases += 1
        }
        for raw in ["Steer for three moves", "Steer for 0 moves forward", "Steer up to ninety-one moves north",
                    "Steer for 2 moves, send a message", "Steer for 2 moves, don't move",
                    "Steer for three moves, using only one image", "Don't steer for five moves north",
                    "Steer for two moves east and steer for two moves west", "Steer for 3 moves. ",
                    "Steer for 1 move north\nopen Notes"] {
            precondition(ArrowLoop.claims(raw), raw)
            precondition((try? ArrowLoop(raw, source: "voice")) == nil, raw)
            cases += 1
        }
        for raw in ["Steer forward for three moves west", "Travel for three moves north",
                    "Please, turn up to five moves toward the goal", "Steer, for 3 moves toward B", "Steer\tfor 3 moves toward B",
                    "Steer 3 moves toward B", "“Steer for three moves toward B”", "/steer 3 ...",
                    "Steer for 3 moves north, halt", "Steer for three moves north, abort",
                    "Steer for 3 moves north, mute", "Steer for 3 moves toward it", "/steer 3 there",
                    "/steer 3 steer for 7 moves east", "Take over", "Take over this app",
                    "Take over for 3 moves", "Take over for 3 moves toward...", "Take over for 3 moves then scroll",
                    "Take over for 2 moves toward it", "Take over for 2 moves toward B, stop",
                    "Take over for zero moves toward B", "Take over for 91 moves toward B",
                    "Take over for three moves toward B with just one image",
                    "Take over for 3 moves toward B and steer for 3 moves north",
                    "Do not take over for two moves toward B", "“Take over for two moves toward B”",
                    "Take over for 2 moves toward B then take over for 3 moves toward C",
                    "Take over for 2 moves toward the password field", "Take over for 2 moves toward B offline",
                    "Take over for 3 moves toward the corner\npress right", "Take, over for 2 moves toward B",
                    "Takeover for 2 moves toward B", "Dear for two moves toward B"] {
            precondition(ArrowLoop.claims(raw), raw)
            for source in ["voice", "typed"] {
                precondition((try? ArrowLoop(raw, source: source)) == nil, raw)
                cases += 1
            }
        }
        precondition(!ArrowLoop.claims("type steer for two moves south"))
        precondition(!ArrowLoop.claims("type take over for two moves toward the target"))
        precondition(!ArrowLoop.claims("add a note take over for two moves toward the target"))
        for (number, command) in [(13, "Steer for thirteen moves"), (60, "Steer for sixty moves"),
                                  (75, "Take over for seventy-five moves"), (90, "Take over for ninety moves")] {
            let phrase = command + " toward the marker"
            let voice = try ArrowLoop(phrase, source: "voice")
            let typed = try ArrowLoop("/steer \(number) toward the marker", source: "typed")
            precondition(voice.extended && typed.extended && voice.limit == number && typed.limit == number)
            cases += 1
        }
        precondition(ArrowLoop.speechWords("Steer for 3") == "steer for three")
        precondition(ArrowLoop.speechWords("Steer for 75") == "steer for seventy five")
        precondition(ArrowLoop.speechWords("Steer for 75 moves") == ArrowLoop.speechWords("Steer for seventy-five moves"))
        for phrase in ["/steer 91 go east", "/steer 100 go east", "Steer for one hundred moves east",
                       "Steer for ninety-one moves east", "Steer for 2 moves toward A, up to ninety moves east",
                       "Steer for 90 moves east using one image"] {
            precondition(ArrowLoop.claims(phrase) && (try? ArrowLoop(phrase, source: "typed")) == nil, phrase)
            cases += 1
        }
        let invalid = [
            "/steer", "/steer 1", "/steer 0 move", "/steer 91 move", "/steer -1 move",
            "/steer 2.5 move", "/steer 02 move", "/steer 2\nmove", "/steer 4 move\u{202E}",
            "don't /steer 4 move", "/steer 5 send a message", "/steer 2 offline",
            "/steer 4 do not move", "/steer 1 click here", "/steer 2 /draw a figure",
            "/steer 3 keep working using only one image", "/steer 2 tell me what is visible",
            "/steer 3 watch for 1 change", "/steer 2 move to the password field", "/steer 3 stop",
            "/steer 3 observe middle half, toward the marker", "/steer 1 observe top half", "/steer 4 observe left half, send a message",
            "/steer 3 observe left half toward the marker", "/steer 3 observe center of the display, toward the marker",
            "/steer 3 observe left half, observe right half, toward the marker",
            "/steer 3 toward the marker, observe only the left half of this window",
            "/steer 3 toward the marker, observe the left half",
            "/steer-policy 6 reach the marker, observe just the top third",
            "/steer 3 toward the marker using only the left half",
        ]
        for raw in invalid {
            precondition(ArrowLoop.claims(raw), "Malformed command must not escape to a desktop plan")
            precondition((try? ArrowLoop(raw, source: "typed")) == nil, raw)
            cases += 1
        }
        for raw in ["left", "play", "press left and down", "/arrows move", "type /steer 3 north"] {
            precondition(!ArrowLoop.claims(raw))
            cases += 1
        }
        let request = try ArrowLoop("/steer 4 approach the marker", source: "typed")
        let readout = try ArrowLoop.Reply(#"["right","The blue button is selected."]"#, withQuestion: true)
        precondition(readout.direction == "right" && readout.answer == "The blue button is selected.")
        let withAlternate = try ArrowLoop.Reply(#"["right down","The blue button is selected."]"#, withQuestion: true)
        precondition(withAlternate.direction == "right" && withAlternate.fallback == "down" && withAlternate.answer == readout.answer)
        let standaloneAlternate = try ArrowLoop.Reply("left up", withQuestion: false)
        precondition(standaloneAlternate.direction == "left" && standaloneAlternate.fallback == "up")
        for key in Local.directions {
            let repeated = try ArrowLoop.Reply("\(key) \(key)", withQuestion: false)
            precondition(repeated.direction == key && repeated.fallback == nil)
        }
        for changed in [false, true] {
            let trip = try ArrowLoop("/steer 2 observe center, reach the marker", source: "typed")
            var requests = 0, deliveries = 0
            let result = try await trip.run(approved: 1, observe: { _ in
                let scene = changed ? deliveries : 0
                return View(scope: 1, crop: scene, number: scene, evidenceMS: clockMS(),
                            observation: changed || deliveries == 0 ? .changed : .unchanged)
            }, validate: { _ in }, decide: { turn, _ in
                requests += 1
                precondition(turn.observedRegion == "center")
                precondition(turn.exhaustedDirections == (!changed && deliveries > 0 ? ["right"] : []))
                return try ArrowLoop.Reply("right right", withQuestion: false)
            }, press: { key, _ in
                precondition(key.arg == "right" && requests == deliveries + 1)
                deliveries += 1
                return clockMS()
            }, needsPace: { _ in false }, pace: { _ in })
            precondition(requests == 2 && deliveries == (changed ? 2 : 1))
            precondition(result == (changed ? .limit(2) : .repeatedWithoutChange(0)))
            cases += 1
        }
        for restored in [true, false] {
            let trip = try ArrowLoop("/steer 3 reach the marker", source: "typed")
            var requests = 0, deliveries = 0
            let result = try await trip.run(approved: 1, observe: { _ in
                View(scope: 1, crop: deliveries < 2 ? 0 : 2, number: deliveries < 2 ? 0 : 2,
                     evidenceMS: clockMS(), observation: deliveries == 1 ? .unchanged : .changed)
            }, refresh: { since in
                try await delay(1)
                return View(scope: 1, crop: restored ? 0 : 1, number: 1, evidenceMS: clockMS())
            }, validate: { _ in }, decide: { turn, _ in
                requests += 1
                if requests == 2 { throw ArrowLoop.Refresh(since: clockMS()) }
                precondition(turn.exhaustedDirections == (restored && requests == 3 ? ["right"] : []))
                return try ArrowLoop.Reply(requests == 3 && !restored ? "blocked" : "right right", withQuestion: false)
            }, press: { _, _ in
                deliveries += 1
                return clockMS()
            }, needsPace: { _ in false }, pace: { _ in })
            precondition(requests == 3 && deliveries == 1)
            precondition(result == (restored ? .repeatedWithoutChange(0) : .blocked(0)))
            cases += 1
        }
        for scenario in ["repair", "changed", "stop", "budget", "failed twice"] {
            let trip = try ArrowLoop("/steer \(scenario == "budget" ? 1 : 3) reach the marker", source: "typed")
            var requests = 0, deliveries = 0, authorized = true
            let job = Task { @MainActor in
                try await trip.run(approved: 1, observe: { _ in
                    View(scope: 1, crop: deliveries, number: deliveries, evidenceMS: clockMS())
                }, validate: { _ in
                    if !authorized { throw CancellationError() }
                }, decide: { turn, _ in
                    requests += 1
                    precondition(turn.reformatsDecision == (requests == 2))
                    if requests == 1 {
                        if scenario == "changed" { authorized = false }
                        if scenario == "stop" { withUnsafeCurrentTask { $0?.cancel() } }
                        throw ArrowLoop.RetryDecision()
                    }
                    if scenario == "failed twice" { throw ArrowLoop.RetryDecision() }
                    return try ArrowLoop.Reply(requests == 2 ? "left" : "done", withQuestion: false)
                }, press: { _, _ in
                    precondition(requests == 2 && deliveries == 0)
                    deliveries += 1
                    return clockMS()
                }, needsPace: { _ in false }, pace: { _ in })
            }
            let result = try? await job.value
            precondition(result == (scenario == "repair" ? .plannerStopped(1) : nil))
            precondition(requests == (scenario == "repair" ? 3 : scenario == "failed twice" ? 2 : 1))
            precondition(deliveries == (scenario == "repair" ? 1 : 0))
            cases += 1
        }
        let destination = try ArrowLoop.Reply(#"["select 750 250","An item is selected."]"#,
                                              withQuestion: true, allowsSelection: true)
        precondition(destination.destination == CGPoint(x: 0.75, y: 0.25)
                     && destination.fallback == nil && destination.answer == "An item is selected.")
        for raw in ["select 1 2", "select -1 5", "select 1001 9", "select +2 8", "select 01 2",
                    "select 10 20 right", "select 10\n20"] {
            precondition((try? ArrowLoop.Reply(raw, withQuestion: false)) == nil)
            if raw != "select 1 2" {
                precondition((try? ArrowLoop.Reply(raw, withQuestion: false, allowsSelection: true)) == nil)
            }
            cases += 1
        }
        for mode in ["verified", "missing result", "cancelled", "unresolved destination"] {
            var requests = 0
            var moved = 0
            var localRoute = false
            let trial = Task {
                try await request.run(approved: 10, observe: { _ in
                    if mode == "missing result", moved == 1 { throw Problem("Selected child did not change") }
                    if mode == "cancelled", moved == 1 { withUnsafeCurrentTask { $0?.cancel() } }
                    return View(scope: 10, crop: moved, number: moved, evidenceMS: clockMS())
                }, validate: { _ in }, decide: { _, _ in
                    requests += 1
                    if mode == "unresolved destination" {
                        return try ArrowLoop.Reply("select 750 250", withQuestion: false, allowsSelection: true)
                    }
                    localRoute = true
                    return try ArrowLoop.Reply("right", withQuestion: false)
                }, press: { key, view in
                    precondition(key.arg == "right" && view.number == moved)
                    moved += 1
                    return clockMS()
                }, continueSelection: {
                    guard localRoute else { return nil }
                    return moved < 3 ? "right" : "done"
                }, pace: { _ in })
            }
            switch await trial.result {
            case .success(let outcome):
                precondition(mode == "verified" && moved == 3 && outcome == .plannerStopped(3))
            case .failure:
                precondition(mode != "verified" && moved == (mode == "unresolved destination" ? 0 : 1))
            }
            precondition(requests == 1)
            cases += 1
        }
        for raw in [#"["up",""]"#, #"["up","line\nbreak"]"#, #"["up","\u202Ehidden"]"#, #"["up","two\u2028lines"]"#, "up",
                    "[\"up\",\"\(String(repeating: "é", count: 121))\"]"] {
            let reply = try ArrowLoop.Reply(raw, withQuestion: true)
            precondition(reply.direction == "up" && reply.answer == nil, raw)
            cases += 1
        }
        for raw in [#"["press return","A command"]"#, #"["UP","label"]"#, #"["left","answer","up"]"#,
                    #"["down",42]"#, #"["left","answer"] down"#, "SAY left\nDONE"] {
            precondition((try? ArrowLoop.Reply(raw, withQuestion: true)) == nil, raw)
            cases += 1
        }
        precondition((try? ArrowLoop.Reply(#"["up","answer"]"#, withQuestion: false)) == nil)
        for direction in Local.directions + ["blocked", "done"] {
            let reply = try ArrowLoop.Reply(direction, withQuestion: false)
            precondition(reply.direction == direction && reply.answer == nil)
            cases += 1
        }
        for superseded in [false, true] {
            let approval = ArrowLoop.Approval()
            let (gate, release) = AsyncStream<Void>.makeStream()
            var started = false
            let readout = Task {
                try await approval.monitor {
                    started = true
                    for await _ in gate { break }
                    throw Problem("A different document received focus.")
                }
            }
            while !started { await Task.yield() }
            if superseded { readout.cancel() }
            release.finish()
            guard case .failure = await readout.result else { preconditionFailure("denial was lost") }
            // A later successful reading cannot restore a revoked approval.
            try await approval.monitor {}
            precondition(approval.valid == superseded && ArrowLoop.Approval().valid)
            cases += 1
        }

        // A slow provider can outlive its window. Hold the response until
        // one surface probe runs, then restore the view or replace the goal.
        for mode in ["stable", "restored", "late error", "replacement"] {
            let approval = ArrowLoop.Approval()
            let (gate, release) = AsyncStream<Void>.makeStream()
            var changed = mode == "restored" || mode == "late error"
            var paused = 0, polls = 0, receipts = 0
            let result = Task {
                try await approval.reading({
                    for await _ in gate { break }
                    try Task.checkCancellation()
                    receipts += 1
                    if mode == "late error" { throw Problem("Old provider failure") }
                    return "right"
                }, checking: { _ in
                    polls += 1
                    if changed { throw Problem("Surface changed") }
                }, revoked: { paused += 1 })
            }
            for _ in 0..<200 where polls == 0 { try await delay(5) }
            precondition(polls > 0)
            if mode == "replacement" { result.cancel() }
            changed = false
            release.finish()
            do {
                let text = try await result.value
                precondition(mode == "stable" && text == "right")
            } catch is CancellationError { precondition(mode != "stable") }
            precondition(receipts == (mode == "replacement" ? 0 : 1))
            let lost = mode == "restored" || mode == "late error"
            precondition(approval.valid == !lost && paused == (lost ? 1 : 0))
            if lost {
                let retry = try? await approval.reading({ preconditionFailure("Reused revoked request") },
                                                        checking: { _ in }, revoked: {})
                precondition(retry == nil)
            }
            let next = ArrowLoop.Approval()
            let fresh = try await next.reading({ "up" }, checking: { _ in }, revoked: { preconditionFailure() })
            precondition(fresh == "up" && next.valid)
            cases += 1
        }

        // A changing view invalidates a pending decision even if it returns.
        // Keep monitoring capture and drain the response before using a new view.
        for mode in ["restored pixels", "lost capture", "failed stream", "incomplete reply", "disconnected",
                     "timeout", "explicit stop"] {
            let approval = ArrowLoop.Approval()
            let (gate, release) = AsyncStream<Void>.makeStream()
            let stamp = clockMS()
            var invalid = false
            var changes = 0, scopeChecks = 0, revoked = 0, receipts = 0
            var readouts = [String]()
            let pending = Task {
                try await approval.reading({
                    for await _ in gate { break }
                    try Task.checkCancellation()
                    receipts += 1
                    if mode == "failed stream" { throw Problem("Provider failed") }
                    if mode == "incomplete reply" { throw ArrowLoop.RetryDecision() }
                    if mode == "disconnected" { throw URLError(.networkConnectionLost) }
                    if mode == "timeout" { throw URLError(.timedOut) }
                    return #"["down left","The red item was selected."]"#
                }, checking: { sample in
                    if invalid { throw Problem("Missing capture") }
                    if sample { throw ArrowLoop.Refresh(since: stamp) }
                    scopeChecks += 1
                }, refreshing: { changes += 1 }, obsoleteReadout: { raw in
                    if let answer = (try? ArrowLoop.Reply(raw, withQuestion: true))?.answer { readouts.append(answer) }
                }, revoked: { revoked += 1 })
            }
            for _ in 0..<200 where scopeChecks == 0 { try await delay(5) }
            precondition(changes == 1 && scopeChecks > 0 && receipts == 0)
            if mode == "lost capture" {
                invalid = true
                for _ in 0..<200 where revoked == 0 { try await delay(5) }
                invalid = false
            }
            if mode == "explicit stop" { pending.cancel() }
            release.finish()
            do {
                _ = try await pending.value
                preconditionFailure("Applied an obsolete decision")
            } catch let change as ArrowLoop.Refresh {
                precondition(["restored pixels", "incomplete reply", "disconnected"].contains(mode) &&
                             stamp == change.since && approval.valid)
            } catch is Problem {
                precondition(mode == "failed stream" && approval.valid)
            } catch let error as URLError {
                precondition(mode == "timeout" && error.code == .timedOut && approval.valid)
            } catch is CancellationError {
                precondition(mode == "lost capture" ? !approval.valid && revoked == 1 : mode == "explicit stop")
            }
            precondition(receipts == (mode == "explicit stop" ? 0 : 1))
            precondition(readouts == (mode == "restored pixels" ? ["The red item was selected."] : []))
            cases += 1
        }
        for changed in [true, false] {
            let approval = ArrowLoop.Approval()
            do {
                _ = try await approval.reading({ throw URLError(.networkConnectionLost) }, checking: { sample in
                    if sample, changed { throw ArrowLoop.Refresh(since: 500) }
                }, revoked: { preconditionFailure("Lost approval after a disconnected reply") })
                preconditionFailure("A disconnected reply was used")
            } catch let refresh as ArrowLoop.Refresh {
                precondition(changed && refresh.since == 500)
            } catch let error as URLError {
                precondition(!changed && error.code == .networkConnectionLost)
            }
            cases += 1
        }
        for incomplete in [false, true] {
            let latest = ArrowLoop.Approval()
            var changedBeforeReturn = false
            do {
                _ = try await latest.reading({
                    changedBeforeReturn = true
                    if incomplete { throw ArrowLoop.RetryDecision() }
                    return "right"
                }, checking: { _ in
                    if changedBeforeReturn { throw ArrowLoop.Refresh(since: clockMS()) }
                }, revoked: { preconditionFailure("Lost approval for a new view") })
                preconditionFailure("Missed the change at response completion")
            } catch is ArrowLoop.Refresh {}
            cases += 1
        }

        for limit in Array(1...12) + [24, 60, 90] {
            let request = try ArrowLoop("/steer \(limit) approach the target", source: "typed")
            for keepChanging in [true, false] {
                var calls = 0, samples = 0, number = 0
                var strokes = [String]()
                let outcome = try await request.run(approved: 1, observe: { _ in
                    View(scope: 1, crop: number, number: number, evidenceMS: clockMS())
                }, refresh: { since in
                    number += 1
                    samples += 1
                    return View(scope: 1, crop: number, number: number, evidenceMS: max(since, clockMS()))
                }, validate: { view in
                    precondition(view.number == number)
                }, decide: { turn, crop in
                    calls += 1
                    precondition(turn.arrowsSent == strokes && turn.movesRemaining == limit - strokes.count)
                    if calls == 1 || keepChanging { throw ArrowLoop.Refresh(since: clockMS()) }
                    precondition(crop >= 1)
                    return try ArrowLoop.Reply("right", withQuestion: false)
                }, press: { key, view in
                    precondition(key.arg == "right" && view.number == number)
                    strokes.append(key.arg)
                    number += 1
                    return clockMS()
                }, pace: { _ in })
                let expected = keepChanging ? 0 : limit - 1
                precondition(outcome == .requestLimit(expected) && calls == limit && strokes.count == expected)
                precondition(samples == (keepChanging ? limit - 1 : min(1, limit - 1)))
                cases += 1
            }
        }

        // Expiration before capture, after a held reply and during a slow
        // focus check must never release another key.
        for place in ["before observation", "provider reply", "input check"] {
            let run = try ArrowLoop("/steer 90 approach the target", source: "typed")
            let deadline = clockMS() + (place == "before observation" ? -1 : 120)
            var decisions = 0, observations = 0
            func passDeadline() async throws {
                while clockMS() < deadline { try await delay(5) }
            }
            do {
                _ = try await run.run(approved: 1, deadline: deadline, observe: { _ in
                    observations += 1
                    return View(scope: 1, crop: 1, number: 1, evidenceMS: clockMS())
                }, validate: { _ in
                    if decisions > 0 && place == "input check" { try await passDeadline() }
                }, decide: { _, _ in
                    decisions += 1
                    if place == "provider reply" { try await passDeadline() }
                    return try ArrowLoop.Reply("right", withQuestion: false)
                }, press: { _, _ in preconditionFailure("Input after the review expired") },
                   pace: { _ in preconditionFailure("Pacing before a key") })
                preconditionFailure("Expired review reached a normal outcome")
            } catch let failure as Problem {
                precondition(failure.localizedDescription.contains("time limit reached"))
            }
            precondition(observations == (place == "before observation" ? 0 : 1))
            precondition(decisions == observations)
            cases += 1
        }

        for mode in ["wrong scope", "old view", "old time", "unchanged", "cancel", "focus lost"] {
            let request = try ArrowLoop("/steer 3 approach the target", source: "typed")
            var numberOfDecisions = 0
            let run = Task {
                try await request.run(approved: 1, observe: { _ in
                    View(scope: 1, crop: 0, number: 0, evidenceMS: clockMS())
                }, refresh: { since in
                    if mode == "cancel" { withUnsafeCurrentTask { $0?.cancel() } }
                    if mode == "focus lost" { throw Problem("Different document") }
                    return View(scope: mode == "wrong scope" ? 2 : 1, crop: 2,
                                number: mode == "old view" ? 0 : 1,
                                evidenceMS: mode == "old time" ? since - 1 : clockMS(),
                                observation: mode == "unchanged" ? .unchanged : .changed)
                }, validate: { _ in }, decide: { _, _ in
                    numberOfDecisions += 1
                    throw ArrowLoop.Refresh(since: clockMS())
                }, press: { _, _ in preconditionFailure("Pressed without a new view") }, pace: { _ in })
            }
            guard case .failure = await run.result else { preconditionFailure(mode) }
            precondition(numberOfDecisions == 1)
            cases += 1
        }

        var posed = ArrowLoop.Images()
        let turn = ArrowLoop.Turn(goal: "Reach the west corner", arrowsSent: [], movesRemaining: 1, observedRegion: "left half")
        let question = "Which tab is selected?"
        let payload = try posed.prompt(turn, image: Data([1]), question: question)
        let fields = try JSONSerialization.jsonObject(with: Data(payload.utf8)) as! [String: Any]
        precondition(fields["screen_question"] as? String == question)
        precondition(fields["observed_region"] as? String == "left half")
        precondition(fields["goal"] as? String == turn.goal && fields["moves_remaining"] as? Int == 1)
        let nextTurn = ArrowLoop.Turn(goal: turn.goal, arrowsSent: ["up"], movesRemaining: 1)
        let changed = try posed.prompt(turn, image: Data([2]))
        let repeated = try posed.prompt(nextTurn, image: Data([2]))
        let returned = try posed.prompt(nextTurn, image: Data([1]))
        func matches(_ payload: String) throws -> [Int] {
            let fields = try JSONSerialization.jsonObject(with: Data(payload.utf8)) as! [String: Any]
            return fields["same_image_before_moves"] as! [Int]
        }
        let matchesByView = try [changed, repeated, returned].map(matches)
        precondition(matchesByView == [[], [1], []])
        cases += 1
        var invalidQuestion = ArrowLoop.Images()
        precondition((try? invalidQuestion.prompt(turn, image: Data([1]), question: String(repeating: "é", count: 257))) == nil)

        let badReplies = ["", " stop", "Up", "up.", "right right right", "left\nKEY right", "enter", "cmd+a",
                          "KEY up", "left\u{200B}", "hold", "click", "type", "SAY left", "[\"up\"]",
                          "left up right", "done left", "blocked left", "up done", "left  up", "up\tright", "up right "]
        for reply in badReplies {
            do {
                _ = try await request.run(approved: 1, observe: { _ in
                    View(scope: 1, crop: 0, number: 1, evidenceMS: clockMS())
                }, validate: { _ in }, decide: { _, _ in try ArrowLoop.Reply(reply, withQuestion: false) },
                   press: { _, _ in preconditionFailure("Invalid move") }, pace: { _ in preconditionFailure() })
                preconditionFailure("Accepted malformed choice")
            } catch is Problem {}
            cases += 1
        }

        for mode in ["limit", "blocked", "done", "initial focus", "old first", "busy",
                     "later target", "unchanged", "old evidence", "old serial", "no receipt", "stale post",
                     "during model", "after pace", "model unavailable", "during press",
                     "cancel capture", "cancel review", "cancel model", "cancel post", "cancel receipt", "cancel pace"] {
            var live = true, calls = 0, reads = 0, waits = 0
            var keys = [Step]()
            let words = ["right", "down", "up", "left"]
            func cancel() { withUnsafeCurrentTask { $0?.cancel() } }
            let job = Task { @MainActor in
                try await request.run(approved: 7, observe: { since in
                    let n = reads
                    reads += 1
                    if mode == "cancel capture" && n == 0 { cancel() }
                    if mode == "cancel receipt" && n == 1 { cancel() }
                    if mode == "no receipt" && n == 1 { throw Problem("No proof") }
                    let changed = mode == "initial focus" || (mode == "later target" && n > 0)
                    let stale = mode == "old first" || (mode == "old evidence" && n > 0)
                    return View(scope: changed ? 8 : 7, crop: mode == "unchanged" ? 0 : n,
                                number: mode == "old serial" ? 1 : n + 1,
                                evidenceMS: stale ? since - 1 : clockMS())
                }, validate: { _ in
                    if mode == "cancel review" { cancel() }
                    if !live || mode == "busy" { throw Problem("Changed source") }
                }, decide: { turn, crop in
                    precondition(turn.goal == request.goal && crop == calls && calls == keys.count)
                    precondition(turn.arrowsSent == keys.map(\.arg) && turn.movesRemaining == request.limit - calls)
                    calls += 1
                    if mode == "cancel model" { cancel() }
                    if mode == "model unavailable" { throw Problem("Unavailable") }
                    if mode == "during model" { live = false }
                    let answer = calls == 2 && ["done", "blocked"].contains(mode) ? mode : words[crop]
                    return try ArrowLoop.Reply(answer, withQuestion: false)
                }, press: { step, view in
                    precondition(live && step == Step("key", words[keys.count]))
                    precondition(keys.count == view.crop && calls == keys.count + 1)
                    keys.append(step)
                    if mode == "cancel post" { cancel() }
                    if mode == "during press" { throw Problem("Delivery uncertain") }
                    return mode == "stale post" ? view.evidenceMS - 1 : clockMS()
                }, pace: { _ in
                    waits += 1
                    if mode == "after pace" { live = false }
                    if mode == "cancel pace" { cancel() }
                })
            }
            let result = try? await job.value
            switch mode {
            case "limit":
                precondition(result == .limit(4) && calls == 4 && reads == 5 && waits == 3)
                precondition(keys.map(\.arg) == words)
            case "blocked", "done":
                precondition(result == (mode == "done" ? .plannerStopped(1) : .blocked(1)))
                precondition(calls == 2 && reads == 2 && keys.count == 1)
            case "initial focus", "old first", "busy", "cancel capture", "cancel review":
                precondition(result == nil && calls == 0 && keys.isEmpty)
            case "during model", "model unavailable", "cancel model":
                precondition(result == nil && calls == 1 && keys.isEmpty)
            default:
                precondition(result == nil && calls == 1 && keys.count == 1, mode)
            }
            cases += 1
        }
        // Validate each receipt, each model response and any actual wait.
        // A settled receipt needs no second AX read without a suspension.
        for wait in [false, true] {
            let trip = try ArrowLoop("/steer 3 reach the destination", source: "typed")
            var keys = 0, checks = [Int](), pauses = [Int]()
            let outcome = try await trip.run(approved: 1, observe: { since in
                while clockMS() <= since { await Task.yield() }
                return View(scope: 1, crop: keys, number: keys, evidenceMS: clockMS())
            }, validate: { checks.append($0.number) }, decide: { _, _ in try ArrowLoop.Reply("right", withQuestion: false) },
               press: { _, _ in keys += 1; return clockMS() }, needsPace: { _ in wait },
               pace: { _ in pauses.append(keys); await Task.yield() })
            precondition(outcome == .limit(3) && keys == 3)
            precondition(pauses == (wait ? [1, 2] : []))
            precondition(checks == (wait ? [0, 0, 1, 1, 1, 2, 2, 2, 3] : [0, 0, 1, 1, 2, 2, 3]))
            cases += 1
        }
        // Returning to a previous view can be intentional. Each decision sees
        // this run's verified keys and remaining budget, never the last run's.
        for limit in Array(1...12) + [24, 60, 90] {
            let text = #"reach the point labelled "B", then return"#
            let trip = try ArrowLoop("/steer \(limit) " + text, source: "typed")
            for _ in 0..<2 {
                var images = ArrowLoop.Images()
                var visited = [Int](), sent = [String]()
                let outcome = try await trip.run(approved: 99, observe: { _ in
                    View(scope: 99, crop: sent.count % 3, number: sent.count, evidenceMS: clockMS())
                }, validate: { _ in }, decide: { turn, crop in
                    let bytes = Data([105, 0, UInt8(crop)])
                    let prompt = try images.prompt(turn, image: bytes)
                    let fields = try JSONSerialization.jsonObject(with: Data(prompt.utf8)) as! [String: Any]
                    precondition(fields.count == 4 && fields["goal"] as? String == text)
                    precondition(fields["arrows_sent"] as? [String] == sent)
                    precondition(fields["moves_remaining"] as? Int == limit - sent.count)
                    let expected = visited.indices.filter { visited[$0] == crop }.map { $0 + 1 }
                    precondition(fields["same_image_before_moves"] as? [Int] == expected)
                    visited.append(crop)
                    return try ArrowLoop.Reply(Local.directions[(crop + expected.count) % Local.directions.count], withQuestion: false)
                }, press: { key, _ in
                    sent.append(key.arg)
                    return clockMS()
                }, pace: { _ in })
                precondition(outcome == .limit(limit) && sent.count == limit)
                cases += 1
            }
        }
        // A changed receiver can move between decisions. Derive each test
        // suggestion from its latest position, even after unexpected motion.
        struct Position: Equatable { var x, y: Int }
        for x in -2...2 {
            for y in -2...2 {
                for drift in [false, true] {
                    var location = Position(x: x, y: y), calls = 0, dispatched = 0
                    let adaptive = try ArrowLoop("/steer 8 reach the marker", source: "typed")
                    let outcome = try await adaptive.run(approved: 83, observe: { _ in
                        ArrowLoop.View(scope: 83, crop: location, number: dispatched, evidenceMS: clockMS())
                    }, validate: { sample in
                        precondition(sample.crop == location)
                    }, decide: { _, here in
                        calls += 1
                        let direction: String
                        if here.x != 0 { direction = here.x < 0 ? "right" : "left" }
                        else if here.y != 0 { direction = here.y < 0 ? "down" : "up" }
                        else { direction = "done" }
                        return try ArrowLoop.Reply(direction, withQuestion: false)
                    }, press: { step, view in
                        precondition(step.op == "key" && view.crop == location && calls == dispatched + 1)
                        switch step.arg {
                        case "up": location.y -= 1
                        case "down": location.y += 1
                        case "left": location.x -= 1
                        case "right": location.x += 1
                        default: preconditionFailure()
                        }
                        if drift && dispatched == 0 {
                            if x == 0 { location.x += 1 } else { location.y += 1 }
                        }
                        dispatched += 1
                        return clockMS()
                    }, pace: { _ in })
                    precondition(location == Position(x: 0, y: 0))
                    precondition(outcome == .plannerStopped(dispatched) && calls == dispatched + 1)
                    cases += 1
                }
            }
        }
        for mode in ["recover", "repeat", "all directions", "uncertain number",
                     "uncertain crop", "unfresh", "invalid baseline", "scope change", "stop"] {
            var sent = [String]()
            var choices = ["left", "right", "down", "up"]
            if mode == "repeat" { choices[1] = "left" }
            var recorded = [TurnLog]()
            var images = ArrowLoop.Images()
            let job = Task { @MainActor in
                try await request.run(approved: 12, observe: { since in
                    let step = sent.count
                    let unchanged = step > 0 && (mode != "recover" || step == 1)
                    if mode == "stop", step == 1 {
                        withUnsafeCurrentTask { $0?.cancel() }
                    }
                    let next = unchanged ? 0 : step
                    return View(scope: mode == "scope change" && step == 1 ? 13 : 12,
                                crop: mode == "uncertain crop" && step > 0 ? 1 : next,
                                number: mode == "uncertain number" && step > 0 ? 1 : next,
                                evidenceMS: mode == "unfresh" && step > 0 ? since : clockMS(),
                                observation: unchanged || mode == "invalid baseline" ? .unchanged : .changed)
                }, validate: { _ in }, decide: { turn, crop in
                    let prompt = try images.prompt(turn, image: Data([UInt8(crop)]))
                    let fields = try JSONSerialization.jsonObject(with: Data(prompt.utf8)) as! [String: Any]
                    precondition(fields["moves_remaining"] as? Int == choices.count - sent.count)
                    recorded.append(TurnLog(failed: fields["no_visible_change_after_moves"] as? [Int] ?? [],
                                            unavailable: fields["unavailable_directions"] as? [String] ?? []))
                    return try ArrowLoop.Reply(choices[sent.count], withQuestion: false)
                }, press: { step, _ in
                    sent.append(step.arg)
                    return clockMS()
                }, pace: { _ in })
            }
            let result = try? await job.value
            switch mode {
            case "recover":
                precondition(result == .limit(3) && sent == choices)
                precondition(recorded.map(\.unavailable) == [[], ["left"], [], []])
                precondition(recorded.map(\.failed) == [[], [1], [1], [1]])
            case "repeat":
                precondition(result == .repeatedWithoutChange(0) && sent == ["left"])
                precondition(recorded.map(\.unavailable) == [[], ["left"]])
            case "all directions":
                precondition(result == .blocked(0) && sent == choices)
                precondition(recorded.last?.unavailable == ["left", "right", "down"])
            case "invalid baseline": precondition(result == nil && sent.isEmpty && recorded.isEmpty)
            default: precondition(result == nil && sent == ["left"] && recorded.count == 1, mode)
            }
            cases += 1
        }
        cases += try await conditionalAlternate()
        cases += try await localRules()
        cases += try await modelPolicies()
        print("Passed \(cases) offline arrow loop cases with synthetic observations and no input.")
    }

    static func modelPolicies() async throws -> Int {
        let request = try ArrowLoop("/steer-policy 12 approach the marker", source: "typed")
        let spoken = try ArrowLoop("Steer with a rule for twelve moves toward the marker", source: "voice")
        precondition(request.modelPolicy && spoken.modelPolicy && spoken.limit == 12 && request.rule == nil)
        precondition(ArrowLoop.speechWords("Steer with a rule for 12 moves") ==
                     ArrowLoop.speechWords("Steer with a rule for twelve moves"))
        for raw in ["/steer-policy 2 locally repeat left", "/steer-policy 1 move behind the password field",
                    "/steer-policy 0 move toward the marker"] {
            precondition(ArrowLoop.claims(raw) && (try? ArrowLoop(raw, source: "typed")) == nil)
        }
        let valid = try ArrowLoop.Reply(#"["rule cycle left down right up","Four directions are available."]"#,
                                        withQuestion: true, policyPhase: .proposal)
        let rule = valid.rule!
        precondition(rule.keys == ["left", "down", "right", "up"] && valid.answer == "Four directions are available.")
        let invalid = ["continue", "left", "select 2 8", "rule prefer left down", "rule repeat left down",
                       "rule cycle left", "rule cycle left  right", "rule cycle left Down", "rule cycle left right up down left",
                       "rule repeat return", "rule repeat left\nKEY up", "rule cycle left down "]
        for raw in invalid {
            precondition((try? ArrowLoop.Reply(raw, withQuestion: false, policyPhase: .proposal)) == nil, raw)
        }
        precondition((try? ArrowLoop.Reply("rule repeat right", withQuestion: false, policyPhase: .checkpoint(rule))) == nil)
        precondition((try? ArrowLoop.Reply("continue left", withQuestion: false, policyPhase: .checkpoint(rule))) == nil)
        precondition((try? ArrowLoop.Reply("rule repeat right", withQuestion: true, policyPhase: .proposal)) == nil)
        precondition((try? ArrowLoop.Reply("rule repeat right", withQuestion: false)) == nil)

        enum Scenario: CaseIterable {
            case ordinary, question, questionAtKey, obsolete, staleBeforeFirst, veto, omittedApproval, stopReview, lostFocus
            case unchanged, redrawn, haltedAtCheck, paced, focusAfterPace, stopAtContinuation, questionAfterPace
        }
        for scenario in Scenario.allCases {
            let job = Task { @MainActor in
                var sent = [String](), calls = [Int](), approvals = 0, frames = 1, scene = 1
                var questionPending = false, raced = false, refreshed = false
                var checks = [Int](), focused = true
                let review: ((ArrowLoop.Rule, View) async throws -> Void)? = scenario == .omittedApproval ? nil : { proposal, view in
                    precondition(proposal == rule && view.scope == 1 && view.number == 1 && sent.isEmpty)
                    approvals += 1
                    if scenario == .staleBeforeFirst { questionPending = true }
                    if scenario == .stopReview { withUnsafeCurrentTask { $0?.cancel() } }
                    if scenario == .veto { throw Problem("Policy review was closed") }
                }
                let outcome = try? await request.run(approved: 1, observe: { _ in
                    if sent.isEmpty { return View(scope: 1, crop: scene, number: frames, evidenceMS: clockMS()) }
                    let feedback: ArrowLoop.Observation = scenario == .unchanged ? .unchanged : scenario == .redrawn ? .redrawn : .changed
                    if feedback != .unchanged { frames += 1 }
                    if feedback == .changed { scene += 1 }
                    if (scenario == .question || scenario == .obsolete) && sent.count == 2 { questionPending = true }
                    return View(scope: scenario == .lostFocus ? 2 : 1, crop: scene, number: frames,
                                evidenceMS: clockMS(), observation: feedback)
                }, refresh: { _ in
                    precondition(scenario != .staleBeforeFirst, "A changed view replaced the approved first presentation")
                    frames += 1
                    scene += 1
                    refreshed = true
                    return View(scope: 1, crop: scene, number: frames, evidenceMS: clockMS())
                }, validate: { view in
                    guard focused else { throw CancellationError() }
                    precondition(view.number == frames && view.crop == scene)
                    checks.append(view.number)
                }, decide: { turn, _ in
                    calls.append(sent.count)
                    if turn.policyPhase == .proposal {
                        precondition(sent.isEmpty)
                        return valid
                    }
                    precondition(turn.policyPhase == .checkpoint(rule))
                    questionPending = false
                    if scenario == .staleBeforeFirst || scenario == .obsolete && !refreshed {
                        throw ArrowLoop.Refresh(since: clockMS())
                    }
                    return try ArrowLoop.Reply(scenario == .haltedAtCheck ? "blocked" : "continue", withQuestion: false,
                                               policyPhase: turn.policyPhase)
                }, press: { key, _ in
                    if scenario == .questionAtKey, sent.count == 2, !raced {
                        questionPending = true
                        raced = true
                        throw ArrowLoop.PolicyCheckpoint()
                    }
                    precondition(approvals == 1 && !questionPending)
                    sent.append(key.arg)
                    return clockMS()
                }, continueSelection: { preconditionFailure("A policy offered a selection route") },
                   approvePolicy: review, canContinuePolicy: {
                       if scenario == .stopAtContinuation && sent.count == 2 {
                           withUnsafeCurrentTask { $0?.cancel() }
                       }
                       return !questionPending
                   }, needsPace: { _ in
                       scenario == .paced || (sent.count == 2 && [.focusAfterPace, .questionAfterPace].contains(scenario))
                   }, pace: { _ in
                       await Task.yield()
                       if scenario == .focusAfterPace { focused = false }
                       if scenario == .questionAfterPace { questionPending = true }
                   })
                if scenario == .ordinary || scenario == .paced {
                    // Initial capture, proposal and approval. Each receipt,
                    // pace wait and checkpoint must also end in validation.
                    var expected = [1, 1, 1]
                    for frame in 2...13 {
                        expected.append(frame)
                        if frame < 13 && scenario == .paced { expected.append(frame) }
                        if frame == 7 { expected.append(frame) }
                    }
                    precondition(checks == expected)
                }
                return (outcome, sent, calls, approvals)
            }
            let (outcome, sent, calls, approvals) = await job.value
            let keys = Array(repeating: rule.keys, count: 3).flatMap { $0 }
            switch scenario {
            case .ordinary, .paced: precondition(outcome == .limit(12) && sent == keys && calls == [0, 6])
            case .question, .questionAtKey, .questionAfterPace:
                precondition(outcome == .limit(12) && sent == keys && calls == [0, 2, 8])
            case .focusAfterPace, .stopAtContinuation:
                precondition(outcome == nil && sent == ["left", "down"] && calls == [0])
            case .obsolete: precondition(outcome == .limit(12) && sent == keys && calls == [0, 2, 2, 8])
            case .staleBeforeFirst: precondition(outcome == nil && sent.isEmpty && calls == [0, 0])
            case .veto, .omittedApproval, .stopReview: precondition(outcome == nil && sent.isEmpty && calls == [0])
            case .lostFocus: precondition(outcome == nil && sent == ["left"] && calls == [0])
            case .unchanged, .redrawn: precondition(outcome == .blocked(0) && sent == ["left"] && calls == [0])
            case .haltedAtCheck: precondition(outcome == .blocked(6) && sent == Array(keys.prefix(6)) && calls == [0, 6])
            }
            precondition(approvals == (scenario == .omittedApproval ? 0 : 1))
        }
        return Scenario.allCases.count + invalid.count + 7
    }

    static func localRules() async throws -> Int {
        let spoken = try ArrowLoop("Steer for six moves, locally cycle left, left, down and right.", source: "voice")
        precondition(spoken.limit == 6 && spoken.rule?.keys == ["left", "left", "down", "right"])
        let nearby = try ArrowLoop("Steer for three moves local, repeat left", source: "voice")
        precondition(nearby.rule?.keys == ["left"])
        let ordinary = try ArrowLoop("/steer 3 prefer the upper marker", source: "typed")
        precondition(ordinary.rule == nil)
        let invalid = ["locally", "locally turn left", "locally repeat left down", "locally cycle down",
                       "locallycycle left right", "localrepeat up", "local cycle", "local: prefer left",
                       "local. cycle left right", "local; repeat up", "local—prefer left right", "local-cycle up down",
                       "locally prefer down left down", "locally cycle left, , down", "locally cycle right or down",
                       "locally cycle left and then type a reply", "locally repeat left. Stop later"]
        for goal in invalid {
            let request = "/steer 8 " + goal
            precondition(ArrowLoop.claims(request) && (try? ArrowLoop(request, source: "typed")) == nil)
        }
        enum Interruption { case none, stop, lostFocus, lostCapture, invalidInitial }
        let scenarios: [(String, [ArrowLoop.Observation], Interruption, [String], ArrowLoop.Outcome?)] = [
            ("/steer 8 locally repeat up", [.changed, .changed, .unchanged], .none, ["up", "up", "up"], .blocked(2)),
            ("/steer 4 locally cycle left left down right", [.unchanged, .changed, .redrawn, .changed],
             .none, ["left", "down", "right", "left"], .limit(2)),
            ("/steer 5 locally prefer left then down then right", [.unchanged, .redrawn, .changed, .unchanged, .changed],
             .none, ["left", "down", "right", "left", "down"], .limit(2)),
            ("/steer 8 locally prefer right down", [.unchanged, .redrawn], .none, ["right", "down"], .blocked(0)),
            ("/steer 9 locally cycle down up", [.changed, .changed], .stop, ["down", "up"], nil),
            ("/steer 7 locally cycle down up", [.changed], .lostFocus, ["down"], nil),
            ("/steer 6 locally repeat up", [.changed], .lostCapture, ["up"], nil),
            ("/steer 4 locally repeat up", [], .invalidInitial, [], nil),
        ]
        for (raw, responses, interruption, expected, outcome) in scenarios {
            let request = try ArrowLoop(raw, source: "typed")
            let job = Task { @MainActor in
                var received = [String](), serial = 0, pixels = 0
                let result = try? await request.run(approved: 1, observe: { _ in
                    guard let index = received.indices.last else {
                        return View(scope: 1, crop: pixels, number: serial, evidenceMS: clockMS())
                    }
                    if interruption == .lostCapture { throw Problem("Lost capture") }
                    if interruption == .stop, index == 1 { withUnsafeCurrentTask { $0?.cancel() } }
                    let change = responses[index]
                    if change == .changed { pixels += 1 }
                    if change != .unchanged { serial += 1 }
                    return View(scope: interruption == .lostFocus ? 2 : 1, crop: pixels, number: serial,
                                evidenceMS: clockMS(), observation: change)
                }, validate: { _ in
                    if interruption == .invalidInitial { throw Problem("Focus changed") }
                }, decide: { _, _ in
                    preconditionFailure("A local rule requested a model")
                }, press: { key, _ in
                    received.append(key.arg)
                    return clockMS()
                }, continueSelection: {
                    preconditionFailure("A local rule used a model-selected route")
                }, needsPace: { _ in false }, pace: { _ in
                    preconditionFailure("Unexpected pacing")
                })
                return (result, received)
            }
            let (result, received) = await job.value
            precondition(result == outcome && received == expected, raw)
        }
        return scenarios.count + invalid.count + 3
    }

    static func conditionalAlternate() async throws -> Int {
        let modes = ["unchanged", "unchanged twice", "changed", "question", "budget", "uncertain crop",
                     "uncertain frame", "old receipt", "scope loss", "stop before alternate", "already attempted",
                     "verified redraw", "redraw without new frame", "redraw with different crop", "redraw then stop"]
        for mode in modes {
            let trip = try ArrowLoop("/steer \(mode == "budget" ? 1 : 3) approach the destination", source: "typed")
            var sent = [String](), requests = [Int](), images = ArrowLoop.Images()
            let job = Task { @MainActor in
                try await trip.run(approved: 1, observe: { since in
                    let count = sent.count
                    if count == 1 && (mode == "stop before alternate" || mode == "redraw then stop") {
                        withUnsafeCurrentTask { $0?.cancel() }
                    }
                    let unchanged = count > 0 && (count == 1 && mode != "changed" ||
                        mode == "unchanged twice" || mode == "already attempted")
                    let redrawn = count == 1 && (mode == "verified redraw" || mode.hasPrefix("redraw "))
                    let newFrame = count == 1 && (mode == "uncertain frame" || redrawn && mode != "redraw without new frame")
                    let newCrop = count == 1 && (mode == "uncertain crop" || mode == "redraw with different crop")
                    return View(scope: mode == "scope loss" && count == 1 ? 2 : 1,
                                crop: unchanged && !newCrop ? 0 : count,
                                number: unchanged && !newFrame ? 0 : count,
                                evidenceMS: mode == "old receipt" && count == 1 ? since : clockMS(),
                                observation: redrawn ? .redrawn : unchanged ? .unchanged : .changed)
                }, validate: { _ in }, decide: { turn, crop in
                    let move = sent.count + 1
                    requests.append(move)
                    let prompt = try images.prompt(turn, image: Data([UInt8(crop)]))
                    let fields = try JSONSerialization.jsonObject(with: Data(prompt.utf8)) as! [String: Any]
                    if mode == "verified redraw" && move == 2 {
                        precondition(fields["same_image_before_moves"] as? [Int] == [1])
                        precondition(fields["no_visible_change_after_moves"] as? [Int] == [1])
                        precondition(fields["unavailable_directions"] as? [String] == ["left"])
                    }
                    if mode == "unchanged twice" && move == 3 {
                        precondition(fields["same_image_before_moves"] as? [Int] == [1])
                        precondition(fields["no_visible_change_after_moves"] as? [Int] == [1, 2])
                        precondition(fields["unavailable_directions"] as? [String] == ["left", "down"])
                    }
                    let direction: String
                    if mode == "already attempted" {
                        direction = move == 1 ? "up" : move == 2 ? "left up" : "done"
                    } else { direction = move == 1 ? "left down" : move == 2 ? "right" : "done" }
                    return try ArrowLoop.Reply(direction, withQuestion: false)
                }, press: { key, _ in
                    sent.append(key.arg)
                    return clockMS()
                }, canUseFallback: { mode != "question" }, pace: { _ in })
            }
            let result = try? await job.value
            switch mode {
            case "unchanged":
                precondition(result == .plannerStopped(1) && sent == ["left", "down"] && requests == [1, 3])
            case "unchanged twice":
                precondition(result == .plannerStopped(0) && sent == ["left", "down"] && requests == [1, 3])
            case "changed", "question":
                precondition(result != nil && sent == ["left", "right"] && requests == [1, 2, 3], mode)
            case "verified redraw":
                precondition(result == .plannerStopped(1) && sent == ["left", "right"] && requests == [1, 2, 3])
            case "budget":
                precondition(result == .limit(0) && sent == ["left"] && requests == [1])
            case "already attempted":
                precondition(result == .plannerStopped(0) && sent == ["up", "left"] && requests == [1, 2, 3])
            default:
                precondition(result == nil && sent == ["left"] && requests == [1], mode)
            }
        }
        return modes.count + 2
    }
}
