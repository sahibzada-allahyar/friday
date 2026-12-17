import Foundation

// A private URLSession, no sockets, credential lookup, screen capture or event delivery.
private enum Packet {
    case data(Int, String), raw(Int, Data), error(Int), eof(Int)
    var ms: Int {
        switch self { case .data(let n, _), .raw(let n, _), .error(let n), .eof(let n): return n }
    }
}

private final class Fixture: URLProtocol, @unchecked Sendable {
    static let lock = NSLock()
    static var packets = [Packet]()
    private let queue = DispatchQueue(label: "test.stream")
    private let state = NSRecursiveLock()
    private var stopped = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        precondition(request.url?.scheme == "fixture" && request.value(forHTTPHeaderField: "Authorization") == nil)
        let plan = Self.lock.withLock { Self.packets }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                      headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for packet in plan {
            queue.asyncAfter(deadline: .now() + .milliseconds(packet.ms)) { [self] in
                state.lock()
                defer { state.unlock() }
                guard !stopped else { return }
                switch packet {
                case .data(_, let text): client?.urlProtocol(self, didLoad: Data(text.utf8))
                case .raw(_, let bytes): client?.urlProtocol(self, didLoad: bytes)
                case .error: client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
                case .eof: client?.urlProtocolDidFinishLoading(self)
                }
            }
        }
    }
    override func stopLoading() { state.withLock { stopped = true } }
}

private func chunk(_ ms: Int, _ content: String, _ reason: String? = nil) -> Packet {
    var choice: [String: Any] = ["index": 0, "delta": ["content": content]]
    if let reason { choice["finish_reason"] = reason }
    let data = try! JSONSerialization.data(withJSONObject: ["choices": [choice]])
    return .data(ms, "data: " + String(decoding: data, as: UTF8.self) + "\n\n")
}

@main private struct StreamTests {
    enum Outcome { case success, rejected, cancelled, timedOut }
    static func main() async {
        // Exercise the real redirect delegate directly. Never resume a network request.
        let transport = Router.transport
        precondition(transport.configuration.urlCredentialStorage == nil)
        let task = transport.dataTask(with: Router.endpoint)
        guard let policy = transport.delegate as? URLSessionTaskDelegate else {
            fatalError("missing provider transport policy")
        }
        precondition(policy.responds(to: #selector(URLSessionTaskDelegate.urlSession(_:task:willPerformHTTPRedirection:newRequest:completionHandler:))))
        for target in [Router.endpoint, URL(string: "https://example.invalid/redirect")!] {
            let response = HTTPURLResponse(url: Router.endpoint, statusCode: 307, httpVersion: nil,
                                           headerFields: ["Location": target.absoluteString])!
            let redirected: URLRequest? = await withCheckedContinuation { done in
                policy.urlSession?(transport, task: task, willPerformHTTPRedirection: response,
                                   newRequest: URLRequest(url: target)) { done.resume(returning: $0) }
            }
            precondition(redirected == nil, "provider redirect accepted")
        }
        task.cancel()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Fixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var tested = 0
        func check(_ name: String, _ plan: [Packet], _ expected: Outcome = .rejected,
                   writes: [Step] = [], preview: Bool = false, cancel: Int? = nil, mode: Router.Mode = .desktop,
                   explanation: String? = nil, timeRemaining: Double? = nil, answers: [String]? = nil,
                   retryable: Bool = false, desktopFormat: Bool? = nil) async {
            Fixture.lock.withLock { Fixture.packets = plan }
            let job = Task {
                var steps = [Step]()
                var status = Outcome.success
                var sawPreview = false
                do {
                    let deadline = timeRemaining.map { clockMS() + $0 }
                    for try await update in Router.receive(using: session, timeout: .milliseconds(350), mode: mode, deadlineMS: deadline, request: {
                        URLRequest(url: URL(string: "fixture://local-only/")!)
                    }) {
                        try Task.checkCancellation()
                        if update.preview != nil { sawPreview = true }
                        if let step = update.step { steps.append(step) }
                    }
                    try Task.checkCancellation()
                } catch is CancellationError { status = .cancelled }
                catch let e as URLError where e.code == .timedOut { status = .timedOut }
                catch {
                    precondition((error is Router.IncompleteSteeringReply) == retryable, name)
                    if let desktopFormat { precondition((error is Router.DesktopPlanFormat) == desktopFormat, name) }
                    if let explanation { precondition(error.localizedDescription == explanation, name) }
                    status = Task.isCancelled ? .cancelled : .rejected
                }
                return (steps, status, sawPreview)
            }
            if let cancel {
                try? await Task.sleep(for: .milliseconds(cancel))
                job.cancel()
            }
            let (steps, status, sawPreview) = await job.value
            precondition(status == expected && steps.filter(\.writes) == writes, name)
            if let answers { precondition(steps.filter { $0.op == "say" }.map(\.arg) == answers, name) }
            if status == .success { precondition(["look", "watch", "done"].contains(steps.last?.op), name) }
            if status != .success { precondition(steps.isEmpty, name) }
            if preview { precondition(sawPreview, name) }
            if mode.singleReply || mode == .pane { precondition(!sawPreview, name) }
            if mode == .pane && status == .success {
                precondition(steps.count == 2 && steps[0].op == (writes.isEmpty ? "say" : "click") &&
                             steps[1] == Step("done"), name)
            }
            tested += 1
        }

        let end: Packet = .data(12, "data: [DONE]\n\n")
        let finish = [chunk(10, "", "stop"), end, Packet.eof(14)]
        await check("reply within run deadline", [chunk(1, "SAY right\nDONE")] + finish,
                    .success, mode: .steer, timeRemaining: 250)
        await check("late steering reply", [chunk(1, "SAY right\nDONE"), chunk(230, "", "stop"),
                    .data(235, "data: [DONE]\n\n"), .eof(240)], .timedOut, mode: .steer, timeRemaining: 130)
        do {
            for try await _ in Router.receive(using: session, deadlineMS: clockMS() - 1, request: {
                preconditionFailure("Prepared a request after scope expired")
            }) { preconditionFailure("Expired scope returned an update") }
            preconditionFailure("Expired scope completed normally")
        } catch let error as URLError {
            precondition(error.code == .timedOut)
        } catch { preconditionFailure("Unexpected expired scope error") }
        tested += 1
        let line = "TYPE \"sample\"\n"
        let typed = Step("type", "sample")
        let plan = line + "DONE"
        await check("malformed desktop plan withholds earlier valid actions",
                    [chunk(1, line + "NEXT FIELD\nDONE")] + finish, desktopFormat: true)
        await check("clean but unterminated desktop plan has a format failure",
                    [chunk(1, line)] + finish, desktopFormat: true)
        await check("partial network response is a transport failure",
                    [chunk(1, line), .error(12)], desktopFormat: false)
        await check("invalid pane plan cannot use desktop retry",
                    [chunk(1, "NEXT FIELD\nDONE")] + finish, mode: .pane, desktopFormat: false)
        await check("split", [chunk(1,"TY"), chunk(3,"PE \"sample\"\r\nDONE")] + finish,
                    .success, writes: [typed])
        await check("trailer", [chunk(1,plan,"stop"), .data(5,"data: {\"usage\":{\"cost\":0},\"choices\":[]}\n\n"), end],
                    .success, writes: [typed])
        await check("multiple separators", [chunk(2, "TYPE  \t   \"sample\"\nDONE")] + finish,
                    .success, writes: [typed])
        for line in ["WATCH 1", "WAIT 500", "NOTE 210 130 hello", "REVIEW next", "CLEAR", "SAY okay"] {
            await check("premature " + line, [chunk(2, line + "\n"), .error(20)])
        }
        await check("edit", [chunk(1,"KEY cmd+a\n" + line + "LOOK")] + finish, .success,
                    writes: [Step("key", "cmd+a"), typed])
        await check("unicode", [chunk(1,"TYPE \"  ☕\\n\"\nDONE\n")] + finish,
                    .success, writes: [Step("type", "  ☕\n")])
        await check("early answer", [chunk(2,"SAY progress"), chunk(6," report")] + finish, .success, preview: true)
        await check("queued claims do not survive a click plan",
                    [chunk(2, "SAY Already done.\nCLICK 500 250\nSAY Success.\nDONE")] + finish,
                    .success, writes: [Step("click", "", [500, 250])], answers: [])
        await check("a read-only answer remains available",
                    [chunk(2, "SAY The title is visible.\nDONE")] + finish,
                    .success, answers: ["The title is visible."])
        await check("no finish reason", [chunk(1,plan), end])
        await check("no trailer", [chunk(1,plan,"stop"), .eof(15)])
        await check("lost transport", [chunk(1,plan), .error(10)])
        await check("post stop", [chunk(1,line,"stop"), chunk(3,"DONE"), end])
        for value in ["length", "content_filter", "error"] {
            await check("finish " + value, [chunk(1,plan), chunk(4,"",value), end])
        }
        for (i, text) in [line, line.trim, line + "BOGUS\nDONE", plan + "\nKEY left",
                          "TYPE   \"unclosed\nDONE", "TYPE\t   \"valid\" extra\nDONE",
                          "TYPE unquoted\nDONE", "TYPE \"unfinished\nDONE", line + "CLICK -1 20\nDONE",
                          String(repeating:"KEY left\n", count:30) + "DONE",
                          line + String(repeating:"a", count:6100)].enumerated() {
            await check("invalid plan \(i)", [chunk(2,text)] + finish)
        }
        for (i, bad) in ["broken", "{\"error\":{\"code\":400}}", "{\"choices\":42}",
                         "{\"choices\":[{\"index\":false}]}", "{\"usage\":{\"cost\":-10},\"choices\":[]}",
                         "{\"choices\":[{\"delta\":true}]}", "{\"choices\":[{\"index\":1}]}",
                         "{\"choices\":[{\"delta\":{\"content\":123}}]}"].enumerated() {
            await check("bad chunk \(i)", [chunk(1,plan + "\n"), .data(3,"data: \(bad)\n\n")] + finish)
        }
        if case .data(_, let wire) = chunk(1, plan) {
            var invalid = Data(wire.utf8)
            invalid[invalid.range(of: Data("sample".utf8))!.lowerBound] = 0xff
            await check("corrupt utf8", [.raw(1, invalid)] + finish)
        }
        let usage = "data: {\"usage\":{\"cost\":0.01},\"choices\":[]}\n\n"
        let trailer = "data: {\"usage\":{\"cost\":0.01},\"choices\":[{\"finish_reason\":\"stop\"}]}\n\n"
        // Simulate the UI waiting for a focus check. Hold the preview
        // unread until the last packet. Both the initial partial and the
        // completed SAY line arrive even if the 40 ms paint timer slips.
        let busy = [Packet.data(1, "data: {\"provider\":\"fixture\",\"choices\":[]}\n\n"),
                    chunk(4, "SAY Your"), chunk(55, " document"), chunk(110, " is ready.\nKEY left\nDONE", "stop"),
                    .data(115, usage), .data(118, "data: [DONE]\n\n"), .eof(124)]
        Fixture.lock.withLock { Fixture.packets = busy }
        var held = [Router.Update]()
        do {
            for try await update in Router.receive(using: session, request: {
                URLRequest(url: URL(string: "fixture://local-only/")!)
            }) { held.append(update) }
        } catch { preconditionFailure("Interrupted preview test") }
        let final = "Your document is ready."
        precondition(held.compactMap(\.preview) == [final], "obsolete previews backed up")
        precondition(held.compactMap(\.preview) == [final], "reading changed the visible text")
        precondition(held.compactMap(\.provider) == ["fixture"] && held.compactMap(\.cost) == [0.01])
        precondition(held.compactMap(\.step) == [Step("say", final), Step("key", "left"), Step("done")])
        tested += 1
        await check("cancel during preview", busy, .cancelled, cancel: 80)
        await check("terminal usage", [chunk(1,plan,"stop"), .data(6,trailer), end], .success, writes: [typed])
        await check("terminal conflict", [chunk(1,plan,"stop"), chunk(5,"","length"), end])
        await check("duplicate usage", [chunk(1,plan,"stop"), .data(2,usage), .data(7,usage), end])
        await check("keepalive", [.data(1,": waiting\r\n\r\n"), chunk(4,plan)] + finish,
                    .success, writes: [typed])
        await check("event limit", [.data(1,String(repeating: "x", count: 65_537))] + finish)
        await check("late error", [chunk(1,plan,"stop"), .data(5,"data: broken\n\n"), end])
        await check("partial then idle", [chunk(1,"TY"), .data(250,": heartbeat\n\n"),
                                           chunk(450,"PE \"sample\"\nDONE","stop")], .timedOut)
        for delay in [25, 40, 70, 95] {
            await check("cancel before commit \(delay)", [chunk(2,plan + "\n"), chunk(145,"","stop"),
                        .data(160,"data: [DONE]\n\n")], .cancelled, cancel: delay)
        }
        precondition(Router.Mode.pane.singleImage && !Router.Mode.pane.textOnly)
        // Exercise the same preflight as stream() without preparing a request.
        let image = Data([1])
        for (images, captions, allowed): ([Data], [String], Bool) in [
            ([], [], false), ([Data()], [], false), ([image, image], [], false),
            ([image], ["other view"], false), ([image], [], true)
        ] {
            let accepted: Void? = try? Router.Mode.pane.validateInput(images: images, captions: captions)
            precondition((accepted != nil) == allowed, "panel image preflight")
            tested += 1
        }
        let click = Step("click", "", [321, 900])
        let pane = "CLICK 321 900\nDONE"
        await check("panel split click", [chunk(1, "CLI"), chunk(3, "CK 321 900\r\nDONE")] + finish,
                    .success, writes: [click], mode: .pane)
        await check("panel explanation", [chunk(1, "SAY Ready.\nDONE")] + finish, .success, mode: .pane)
        for bad in ["CLICK 321 900", "SAY Ready.", "DONE", "LOOK", "CLICK 321 900\nLOOK",
                    "CLICK -1 100\nDONE", "CLICK 1 1001\nDONE", "CLICK 1 1\nCLICK 1 1\nDONE",
                    "SAY Ready.\nCLICK 1 1\nDONE", "CLICK 1 1\nSAY Ready.\nDONE", "SAY A\nSAY B\nDONE",
                    pane + "\nDONE", pane + "\nCLICK 12 34", "HIT Play\nDONE", "KEY left\nDONE",
                    "RIGHT 1 2\nDONE", "DOUBLE 1 2\nDONE", "MOVE 1 2\nDONE", "DRAG 1 2 3 4\nDONE"] {
            await check("invalid panel reply " + bad, [chunk(1, bad)] + finish, mode: .pane)
        }
        await check("panel missing transport stop", [chunk(1, pane), end], mode: .pane)
        await check("panel missing trailer", [chunk(1, pane, "stop"), .eof(14)], mode: .pane)
        await check("panel failed transport", [chunk(1, pane + "\n"), .error(10)], mode: .pane)
        await check("panel cancelled", [chunk(1, pane + "\n"), chunk(140, "", "stop"),
                    .data(155, "data: [DONE]\n\n")], .cancelled, cancel: 40, mode: .pane)
        for (images, captions, allowed): ([Data], [String], Bool) in [
            ([image], ["now"], false), ([image, image], [], false),
            ([image, Data()], ["before", "after"], false), ([image, image], ["before", "after"], true),
            (Array(repeating: image, count: 4), ["one", "two", "three", "four"], true),
            (Array(repeating: image, count: 5), ["one", "two", "three", "four", "five"], false)
        ] {
            let accepted: Void? = try? Router.Mode.temporalQuestion.validateInput(images: images, captions: captions)
            precondition((accepted != nil) == allowed, "temporal question image preflight")
            tested += 1
        }
        await check("temporal question answer", [chunk(1, "SAY Now 42.\nDONE")] + finish, .success, mode: .temporalQuestion)
        await check("temporal question clean answer", [chunk(1, "SAY Now 42.", "stop"), end], .success, mode: .temporalQuestion)
        for invalid in ["KEY return\nDONE", "SAY Now 42.\nCLICK 5 5\nDONE", "SAY Now 42.\nSAY Maybe.\nDONE"] {
            await check("temporal question refuses extra actions", [chunk(1, invalid)] + finish, mode: .temporalQuestion)
        }
        precondition(Router.Mode.steer.singleImage && Router.Mode.steer.singleReply && !Router.Mode.steer.textOnly)
        await check("steer one suggestion", [chunk(1, "SAY left\nDONE")] + finish, .success, mode: .steer)
        await check("steer unchanged-view alternate", [chunk(1, "SAY left down\nDONE")] + finish, .success, mode: .steer)
        precondition(Router.Mode.steerPolicy.singleImage && Router.Mode.steerPolicy.singleReply && !Router.Mode.steerPolicy.textOnly)
        precondition(Router.Mode.steerPolicyWithQuestion.singleImage && Router.Mode.steerPolicyWithQuestion.singleReply)
        await check("policy rule", [chunk(1, "SAY rule cycle left down\nDONE")] + finish, .success, mode: .steerPolicy)
        await check("policy command crosses the stream boundary", [chunk(1, "SAY continue\nKEY left\nDONE")] + finish,
                    mode: .steerPolicy)
        await check("policy question reply", [chunk(1, #"SAY ["continue","The marker moved."]"# + "\nDONE")] + finish,
                    .success, mode: .steerPolicyWithQuestion)
        for invalid in ["KEY left\nDONE", "SAY right\nLOOK", "SAY down\nSAY up\nDONE", "OPEN App\nDONE"] {
            await check("steer rejects commands", [chunk(1, invalid)] + finish, mode: .steer)
        }
        for mode in [Router.Mode.steer, .steerWithQuestion, .steerPolicy, .steerPolicyWithQuestion] {
            await check("clean steering transport missing action terminator", [chunk(1, "SAY up")] + finish,
                        mode: mode, retryable: true)
            await check("steering transport missing clean finish", [chunk(1, "SAY up"), end], mode: mode)
        }
        let readout = #"SAY ["left","Map is selected. Say UP appears as a label."]"#
        await check("steer and read the same image", [chunk(1, readout + "\nDONE")] + finish,
                    .success, mode: .steerWithQuestion)
        let alternateReadout = #"SAY ["left down","The same tile is selected."]"#
        await check("steer with alternate and read the same image", [chunk(1, alternateReadout + "\nDONE")] + finish,
                    .success, mode: .steerWithQuestion)
        precondition(Router.Mode.steerWithQuestion.singleImage && Router.Mode.steerWithQuestion.singleReply)
        await check("steering readout cannot emit a second action",
                    [chunk(1, readout + "\nKEY right\nDONE")] + finish, mode: .steerWithQuestion)
        precondition(Router.Mode.selection.singleImage && Router.Mode.selection.singleReply && !Router.Mode.selection.textOnly)
        for mode in [Router.Mode.revision, .drawing, .selection] {
            let answer = "SAY [\"sample\"]"
            await check("one text reply", [chunk(1,answer + "\nDONE")] + finish, .success, mode: mode)
            for invalid in [plan, answer, "DONE", answer + "\nLOOK", answer + "\n" + plan,
                            answer + "\n" + answer + "\nDONE", "KEY return\nDONE"] {
                await check("single-reply scope", [chunk(1,invalid)] + finish, mode: mode)
            }
        }
        let picture = ##"SAY ["240 160","oval a 20 20 150 90 #ff8844 none 0"]"##
        let change = ##"SAY ["edit","remove a","add box b 20 20 150 90 #ff8844 none 0"]"##
        for response in [picture, change] {
            await check("clean inert drawing", [chunk(1,response)] + finish, .success, mode: .drawing)
            await check("drawing transport cut", [chunk(1,response,"stop"), .eof(8)], mode: .drawing)
            await check("drawing without provider stop", [chunk(1,response),end], mode: .drawing)
            await check("drawing length", [chunk(1,response,"length"),end], mode: .drawing)
            await check("drawing extra action", [chunk(1,response + "\nKEY left")] + finish, mode: .drawing)
            await check("unverified revision", [chunk(1,response)] + finish, mode: .revision)
            await check("unverified selection", [chunk(1,response)] + finish, mode: .selection)
        }
        for invalid in [String(picture.dropLast()), picture + " extra", picture + "\n" + change,
                        #"SAY ["160 90",3]"#, #"SAY ["160 90","box a",]"#, "SAY []", "SAY {}"] {
            await check("invalid drawing frame", [chunk(1,invalid)] + finish, mode: .drawing)
        }
        await check("truncated drawing", [chunk(1, "SAY private text", "length"), end], mode: .drawing,
                    explanation: "The model ran out of room for this drawing. Try adding details in stages.")
        let route = #"SAY ["keys","left","down"]"#
        await check("selection", [chunk(1, route + "\nDONE")] + finish, .success, mode: .selection)
        await check("selection cutoff", [chunk(1, route + "\nDONE"), end], mode: .selection)
        let ink = "STROKE 110 260 740 570"
        let mark = Step("stroke", "", [110,260,740,570])
        await check("ordinary cannot draw", [chunk(1,line + ink + "\nDONE")] + finish)
        await check("stroke cannot type", [chunk(1,ink + "\n" + plan)] + finish, mode: .strokes)
        await check("partial stroke", [chunk(1,ink)] + finish, mode: .strokes)
        await check("scoped stroke", [chunk(1,ink + "\nDONE")] + finish, .success, writes: [mark], mode: .strokes)
        let batch = try! StrokeRequest("/stroke 110 260 740 570; 740 570 120 900")!.offline()!
        precondition(batch.steps.count == 2 && batch.steps.first == mark && mark.writes)
        precondition(Local.guardStep(mark, goal: "draw", label: "pad", app: "editor", remote: false))
        precondition(batch.review(app: "editor", label: "pad").contains("Add marks"))
        precondition(batch.steps.allSatisfy { batch.review(app: "editor", label: "pad").contains($0.description) })
        let single = try! StrokeRequest("Please draw a line from 110, 260 to 740, 570 on this canvas")!.offline()
        precondition(single?.steps == [mark])
        for input in ["/draw a diagram", "How can I draw on this canvas?", "Drag this", "Draw an arrow to Help"] {
            precondition(StrokeRequest(input) == nil)
        }
        for input in ["/stroke: 110 260 740 570", "/stroke; click", "/stroke 110 260 740 570;",
                      "Draw a line from 110,,260 to 740,570 on this canvas",
                      "Draw a line from here to -20, 40 on this canvas",
                      "Draw a line from (100, 200) to 400, 500 on this canvas",
                      "/stroke", "/stroke 1 2 3 4; press enter", "/stroke 1 2 3 1001", "/stroke 2 2 2 2",
                      "/stroke 1 2 3 4;3 4 1 2", "Draw on this canvas and send it",
                      "Paint a mark on this canvas then switch apps",
                      "Draw a box offline on this canvas",
                      "Sketch on this canvas, a triangle without using the network",
                      "Draw a line from -1 2 to 300 400 on this canvas",
                      "Sketch on this canvas, a line from 30, 40 to 90",
                      "Paint a line to (500, 750) on this canvas",
                      "Draw on this canvas a line from 14 64 to 350 420 then type something",
                      "Draw a line from 110.5, 400 to 300, 800 on this canvas"] {
            guard let request = StrokeRequest(input) else { preconditionFailure("Lost stroke intent") }
            // A nil result routes to the provider. Require an actual refusal.
            do {
                _ = try request.offline()
                preconditionFailure("Unexpected drawing route")
            } catch { }
        }
        for subject in ["a triangle", "a line from box 1 to box 2", "a line from the center to the right edge"] {
            let request = StrokeRequest("Draw \(subject) on this canvas")!
            let planned = try! request.offline()
            precondition(planned == nil)
        }
        func proposed(_ steps: [Step]) async -> Bool {
            let stream = AsyncThrowingStream<Router.Update, Error> { sink in
                for step in steps { sink.yield(.init(step: step)) }
                sink.finish()
            }
            return (try? await StrokeBatch.collect(stream) { _ in }) != nil
        }
        let accepted = await proposed(batch.steps + [Step("done")])
        precondition(accepted)
        for plan in [[mark], [mark,Step("done"),mark], [mark,typed,Step("done")], [mark,mark,Step("done")],
                     (0...8).map { Step("stroke","",[$0,0,900,820]) } + [Step("done")]] {
            let rejected = await proposed(plan)
            precondition(!rejected)
        }
        print("Passed \(tested) stream integrity, preview, timeout and cancellation checks.")
    }
}
