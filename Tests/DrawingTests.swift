import CoreGraphics
import Foundation

/// Offline model-boundary, rendering and save checks. Never create a window,
/// resolve credentials or pass a response to the desktop executor.
@main private struct DrawingTests {
    static func check(_ passed: Bool, _ label: String, line: Int = #line) {
        if !passed {
            print("FAIL drawing test at line \(line) — \(label)")
            exit(1)
        }
    }

    static func reject(_ label: String, _ operation: () throws -> Void) {
        do {
            try operation()
            check(false, "accepted \(label)")
        } catch {}
    }

    static func scene(_ rows: [String]) throws -> String {
        String(decoding: try JSONEncoder().encode(rows), as: UTF8.self)
    }

    static func modelReply(_ lines: [String]) async throws -> Drawing {
        var reply = DrawingReply()
        for line in lines { try reply.accept(Step.parse(line)) }
        return try await reply.render()
    }

    @MainActor static func testLocalInk() async throws {
        func blank(_ request: String) async throws -> Drawing {
            try await DrawingRequest(request)!.generate(previous: nil) { _,_ in
                preconditionFailure("blank page contacted the provider")
            }
        }
        check(try await blank("/draw blank").size == CGSize(width: 1200, height: 800), "default local page")
        let empty = try await blank("/draw blank 320x200")
        reject("empty provider output") { _ = try Drawing(empty.source) }
        check(DrawingRequest("/draw blank page with birds")?.blankCanvas == nil, "lost ordinary generation")
        check(DrawingRequest("/refine blank")?.blankCanvas == nil, "erased a revision")
        let page = try DrawingPage(empty)
        for size in [CGRect(x: 0, y: 0, width: 344, height: 224),
                     CGRect(x: -500, y: 300, width: 700, height: 424),
                     CGRect(x: 120, y: -750, width: 184, height: 360)] {
            let factor = min((size.width-24)/320, (size.height-24)/200)
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: size.midX + (x-160)*factor, y: size.midY - (y-100)*factor)
            }
            let start = p(30, 30), middle = p(160, 150)
            let ink = DrawingInk(page: page, at: start, in: size)!
            for i in 1...130 {
                let x = CGFloat(i)
                check(ink.append(p(30+x, 30+120*x/130)), "lost sample")
            }
            let result = try ink.proposal(at: start)!
            let rows = try JSONDecoder().decode([String].self, from: Data(result.drawing.source.utf8))
            check(rows.count == 2 && rows[1].hasSuffix(" M 30 30 L 160 150 L 30 30"), "transformed or lost reversal")
            let exported = try result.drawing.representations(.elements)
            let data = try JSONSerialization.jsonObject(with: exported[0].1) as! [String: Any]
            let elements = data["elements"] as! [[String: Any]]
            check(elements.count == 1 && elements[0]["points"] as? [[Double]] == [[0,0],[130,120],[0,0]],
                  "stroke should be one editable path")
            var history = DrawingHistory(empty)
            history.record(result.drawing)
            check(try history.restore(redo: false)?.drawing.source == empty.source, "undo first ink")
            check(try history.restore(redo: true)?.drawing.svg == result.drawing.svg, "redo ink")
            let move = DrawingMove(page: result, at: middle, in: size)!
            check(move.proposal(at: p(175, 155))?.drawing.source.contains("L 175 155") == true, "move freehand path")
            check(DrawingInk(page: page, at: size.origin, in: size) == nil, "margin accepted")
            check(try DrawingInk(page: page, at: start, in: size)?.proposal(at: start) == nil, "click drew")
            check(try DrawingInk(page: page, at: start, in: size)?.proposal(at: size.origin) == nil, "outside drop")
        }
        let bounds = CGRect(x:0, y:0, width:344, height:224)
        // Live ink and committed geometry must occupy the same part of
        // the canvas. A new point must not appear before its drag sample.
        let line = DrawingInk(page: page, at: CGPoint(x: 40, y: 70), in: bounds)!
        func samples(_ current: DrawingPage, _ line: DrawingInk?) -> [UInt8] {
            let context = CGContext(data: nil, width: 344, height: 224, bitsPerComponent: 8,
                                    bytesPerRow: 344*4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            current.paint(in: context, bounds: bounds)
            line?.paint(in: context)
            let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
            return [60,180].map { bytes[(154*344+$0)*4] }
        }
        check(line.append(CGPoint(x: 100, y: 70)), "first drag sample")
        check(samples(page, line) == [0,255], "first live frame")
        check(line.append(CGPoint(x: 220, y: 70)), "second drag sample")
        check(samples(page, line) == [0,0], "ongoing drag")
        let final = try line.proposal(at: CGPoint(x: 250, y: 70))!
        check(samples(final, nil) == [0,0] && samples(page, nil) == [255,255], "release or cancellation")
        let heavy = DrawingInk(page: page, at: CGPoint(x: 20,y: 20), in: bounds)!
        for i in 1...650 {
            _ = heavy.append(CGPoint(x: 20 + CGFloat(i)*0.45, y: i.isMultiple(of: 2) ? 20 : 200))
        }
        reject("oversized path") { _ = try heavy.proposal(at: CGPoint(x: 320,y: 20)) }
        let stopped = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            let ink = DrawingInk(page: page, at: CGPoint(x: 20,y: 20), in: bounds)!
            return try ink.proposal(at: CGPoint(x: 100,y: 100))
        }
        do {
            _ = try await stopped.value
            check(false, "committed after cancellation")
        } catch is CancellationError {}
        print("Local blank, freehand geometry, single path, move, undo, redo, cancellation and limits passed.")
    }

    static func testRequest(_ drawing: Drawing) throws {
        for raw in ["/draw a mountain", "Preview a diagram of a mountain"] {
            let request = DrawingRequest(raw)!
            let prompt = try request.prompt(previous: drawing)
            let payload = try JSONSerialization.jsonObject(with: Data(prompt.utf8)) as! [String: Any]
            check(!request.refining && payload.count == 1 && payload["request"] != nil, "unexpected context")
        }
        for raw in ["/refine change the outline", "Please refine this drawing, change the outline"] {
            let request = DrawingRequest(raw)!
            reject("missing prior scene") { _ = try request.prompt(previous: nil) }
            let prompt = try request.prompt(previous: drawing)
            let payload = try JSONSerialization.jsonObject(with: Data(prompt.utf8)) as! [String: Any]
            let original = try JSONDecoder().decode([String].self, from: Data(drawing.source.utf8))
            check(request.refining && payload["drawing"] as? [String] == original, "missing revision context")
        }
        for text in ["the last password", "a building, no cloud", "a map. Keep this on this Mac"] {
            let privateStart = DrawingRequest("/draw " + text)!
            reject("restricted preview") { _ = try privateStart.prompt(previous: nil) }
            let revision = DrawingRequest("/refine red edges", updating: privateStart)!
            reject("inherited private instruction") { _ = try revision.prompt(previous: nil) }
            let privateEdit = DrawingRequest("/refine " + text)!
            reject("private revision") { _ = try privateEdit.prompt(previous: drawing) }
        }
        let started = DrawingRequest("/draw two boxes")!
        let revised = DrawingRequest("/refine add a branch", updating: started)!
        let latest = DrawingRequest("Refine this drawing, use blue", updating: revised)!
        let text = try latest.prompt(previous: drawing)
        let payload = try JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
        check(payload["request"] as? String == "two boxes" && payload["drawing"] == nil, "wrong pending base")
        check(payload["steering"] as? [String] == ["add a branch", "use blue"], "lost steering")
        let fresh = DrawingRequest("/draw a tree", updating: latest)!
        let reset = try fresh.prompt(previous: drawing)
        check(!reset.contains("steering") && !reset.contains("drawing"), "new drawing retained prior data")
        for raw in ["type /draw a dog", "draw an arrow to Save", "open Preview", "/drawing", "click Save",
                    "Preview the diagram.pdf", "Preview graphic.svg", "Preview the drawing-room plans",
                    "Could you refine the paragraph?", "Paint a line on this canvas"] {
            check(DrawingRequest(raw) == nil, "intercepted unrelated instruction")
        }
        for raw in ["Refine the diagram. Widen it", "Could you please refine the drawing? Widen it",
                    "Please  refine this graphic — Widen it", "Refine the drawing… Widen it"] {
            let request = DrawingRequest(raw)
            check(request?.refining == true, "missed drawing after punctuation")
            let prompt = try request!.prompt(previous: drawing)
            let payload = try JSONSerialization.jsonObject(with: Data(prompt.utf8)) as! [String: Any]
            check(payload["request"] as? String == "Widen it", "lost instruction after punctuation")
        }
        reject("missing subject after punctuation") { _ = try DrawingRequest("Preview a drawing.")!.prompt(previous: nil) }
        reject("empty request") { _ = try DrawingRequest("/draw")!.prompt(previous: nil) }
    }

    @MainActor static func testAddressedSteering() async throws {
        let start = DrawingRequest("/draw two linked boxes")!
        var spoken = Utterance()
        let utterance = "Friday, actually, could you please refine this diagram? Fill the first box with blue."
        check(spoken.accept("Friday, actually, could you", final: false, stable: false) == nil,
              "incomplete speech started a change")
        let final = spoken.accept(utterance, final: true, stable: false)!
        guard let first = DrawingRequest(final, updating: start),
              let next = DrawingRequest("Instead, /refine use a gold outline", updating: first) else {
            check(false, "explicit correction lost its drawing route")
            return
        }
        let rows = ["400 250", "box a 20 30 80 40 #0000FF #FFE100 2",
                    "box b 200 30 80 40 #333333 none 0", "link c a b #333333 2"]
        let item = try await next.generate(previous: nil) { prompt, repair in
            let body = try JSONSerialization.jsonObject(with: Data(prompt.utf8)) as! [String: Any]
            check(!repair && body["request"] as? String == "two linked boxes"
                  && body["steering"] as? [String] == ["Fill the first box with blue.", "use a gold outline"]
                  && body.count == 2, "interrupted preview lost its ordered steering")
            var reply = DrawingReply()
            try reply.accept(Step("say", scene(rows)))
            try reply.accept(Step("done"))
            return reply
        }
        check(!item.svg.isEmpty, "corrected geometry failed to render")
        let follow = DrawingRequest("Actually, please refine the graphic, update the title")!
        let payload = try follow.prompt(previous: item, context: DrawingRequest.Context().adding(next))
        let body = try JSONSerialization.jsonObject(with: Data(payload.utf8)) as! [String: Any]
        check(body["drawing"] as? [String] == rows && body["request"] as? String == "update the title",
              "correction detached the completed preview")
        check(DrawingRequest.claims("Friday, /refine-rename") && DrawingRequest("Friday, /refine-rename") == nil,
              "malformed explicit correction must stay local")
        for other in ["Friday, preview diagram.pdf", "Actually, refine the paragraph", "Instead, type /draw two boxes",
                      "Friday, stop", "Actually, don't refine this diagram"] {
            check(DrawingRequest(other, updating: next) == nil, "stole an unrelated command")
        }
        reject("addressed private edit") {
            _ = try DrawingRequest("Friday, refine the graphic, keep this local")!.prompt(previous: item)
        }
    }

    @MainActor static func testContext(_ original: Drawing) async throws {
        let design = "Names in the legend refer to departments, not people"
        let detail = "Use a dashed border for estimates"
        let start = DrawingRequest("/draw " + design)!
        let first = DrawingRequest("/refine " + detail, updating: start)!
        let current = DrawingRequest.Context().adding(first)
        let edit = DrawingRequest("/refine remove one estimate")!
        let steer = DrawingRequest("/refine instead keep it and rename it", updating: edit)!
        func payload(_ request: DrawingRequest, _ context: DrawingRequest.Context,
                     _ image: Drawing) throws -> [String: Any] {
            let prompt = try request.prompt(previous: image, context: context)
            return try JSONSerialization.jsonObject(with: Data(prompt.utf8)) as! [String: Any]
        }
        func prior(_ context: DrawingRequest.Context, _ request: DrawingRequest) throws -> [String] {
            try payload(request, context, original)["prior_requests"] as? [String] ?? []
        }
        let moved = try Drawing(Vector(original.source).translated(0, by: CGVector(dx: 30, dy: 10)))
        var history = DrawingHistory(original)
        history.record(moved)
        for drawing in [moved, try history.restore(redo: false)!.drawing, try history.restore(redo: true)!.drawing] {
            let p = try payload(steer, current, drawing)
            let rows = try JSONDecoder().decode([String].self, from: Data(drawing.source.utf8))
            check(p["drawing"] as? [String] == rows, "old instructions replaced manual edits")
            check(p["prior_requests"] as? [String] == [design, detail], "missing completed instructions")
            check(p["request"] as? String == "remove one estimate"
                  && p["steering"] as? [String] == ["instead keep it and rename it"], "replayed old changes")
            check(!String(decoding: drawing.svg, as: UTF8.self).contains(design), "context escaped to export")
        }
        let fresh = DrawingRequest("/draw the shoreline", updating: steer)!
        check(try payload(fresh, current, moved).count == 1, "old preview leaked into new drawing")
        check(try prior(current.adding(fresh), edit) == ["the shoreline"], "replacement retained stale context")
        do {
            _ = try await steer.generate(previous: moved, context: current) { _, _ in throw CancellationError() }
            check(false, "canceled generation was accepted")
        } catch is CancellationError {}
        check(try prior(current, edit) == [design, detail], "canceled instructions persisted")
        var limited = current
        for n in 1...6 { limited = limited.adding(DrawingRequest("/refine revision \(n)")!) }
        check(try prior(limited, edit) == (3...6).map { "revision \($0)" }, "incorrect history window")
        let bytes = String(repeating: "猫", count: 400)
        limited = current.adding(DrawingRequest("/refine " + bytes)!)
        check(try prior(limited, edit) == [bytes], "wrong UTF-8 context limit")
        check(try prior(limited, DrawingRequest("/refine " + String(repeating: "x", count: 3801))!).isEmpty,
              "context displaced current instructions or was truncated mid-sentence")
        check(try prior(current.adding(DrawingRequest("/refine " + bytes + "!")!), edit).isEmpty,
              "retained oversized or stale instructions")
        var pending = edit
        for _ in 2...20 { pending = DrawingRequest("/refine an edit", updating: pending)! }
        check(try prior(current, pending).isEmpty, "history exceeded instruction count")
    }

    @MainActor static func testScopedEdits() async throws {
        check(DrawingRequest.claims("/refine-rename Plan to Check") &&
              DrawingRequest("/refine-rename Plan to Check") == nil, "malformed drawing must stay local")
        check(DrawingRequest("/refine label it: Use arrow keys")?.usePreview == true, "literal drawing label")
        check(!DrawingRequest.claims("type /draw a box"), "literal typing must stay separate")
        let start = DrawingRequest("/draw two labelled nodes")!
        let change = DrawingRequest("/refine rename one and add a branch")!
        let before = DrawingRequest.Context().adding(start)
        let rows = ["640 360 #DDDDDD", "box a 45 45 118 60 #EE3333 none 0",
                    "tag lead a 12 #111111 First", "oval b 390 60 140 70 #FFFFFF #112233 2",
                    "tag other b 12 #111111 Keep  a/b & <c>", "link wire a b #334455 2",
                    "text foot 200 315 14 #222222 Superseded"]
        let original = try Drawing(scene(rows))
        let shifted = try Drawing(Vector(original.source).translated(0, by: CGVector(dx: 10.5, dy: 20)))
        var expected = try JSONDecoder().decode([String].self, from: Data(shifted.source.utf8))
        expected[2] = "tag lead a 12 #333333 remove b"
        expected.removeLast()
        let extra = ["box c 392 212 136 62 #EEBB44 none 0", "tag title c 12 #222222 Third",
                     "link edge a c #556677 2"]
        expected += extra
        let update = ["edit", expected[2], "remove foot"] + extra.map { "add " + $0 }
        func reply(_ text: [String]) throws -> DrawingReply {
            var reply = DrawingReply()
            try reply.accept(Step.parse("SAY " + scene(text)))
            try reply.accept(Step.parse("DONE"))
            return reply
        }
        var calls = 0
        let item = try await change.generate(previous: shifted, context: before) { _, repair in
            calls += 1
            return try reply(repair ? update : ["edit", "remove missing"])
        }
        let actual = try JSONDecoder().decode([String].self, from: Data(item.source.utf8))
        check(calls == 2 && actual == expected, "scoped change moved or erased other rows")
        let canonical = try Drawing(scene(expected))
        check(item.svg == canonical.svg, "edit changed the drawing or detached the arrow")
        let after = before.adding(change)
        var history = DrawingHistory(original, context: before)
        history.record(shifted)
        history.record(item, context: after)
        let old = try history.restore(redo: false)!.drawing
        check(old.source == shifted.source, "undo lost the move")
        func recent(_ drawing: Drawing) throws -> [String] {
            let request = try change.prompt(previous: drawing, context: history.context)
            let payload = try JSONSerialization.jsonObject(with: Data(request.utf8)) as! [String: Any]
            return payload["prior_requests"] as? [String] ?? []
        }
        check(try recent(old) == ["two labelled nodes"], "undo retained a discarded instruction")
        let unchanged = try await change.generate(previous: old) { _, _ in try reply(["edit", rows[2]]) }
        history.record(unchanged, context: after)
        let equivalent = try await change.generate(previous: old) { _, _ in
            try reply(["edit", rows[3].replacingOccurrences(of: " 390 ", with: " 390.0 ")])
        }
        history.record(equivalent, context: after)
        check(try history.canRedo && recent(old) == ["two labelled nodes"], "no-op consumed redo or context")
        let redone = try history.restore(redo: true)!.drawing
        check(try redone.svg == item.svg && recent(redone).last == "rename one and add a branch", "redo lost context")
        _ = try history.restore(redo: false)
        history.record(original, context: before)
        check(!history.canRedo, "a new revision kept the old redo branch")
        for changes in [["remove a"], ["remove a b"], ["remove none"], ["remove lead", expected[2]],
                        ["remove foot", "add " + rows.last!], ["add " + rows[1]], ["CLICK a 10 20"],
                        ["tag miss a 12 #FFFFFF New"], ["tag lead z 12 #111111 Lost"],
                        ["tag lead b 12 #111111 Moved"], ["text lead 80 160 12 #111111 Detached"],
                        ["link wire b a #334455 2"],
                        ["box a 600 40 120 50 #FFEE44 none 0"], ["add " + extra[1]]] {
            reject("malformed edit") {
                _ = try Drawing(Vector.revision(scene(["edit"] + changes), of: shifted.source))
            }
        }
        let capital = try Drawing(scene(["640 360", "box K 45 45 118 60 #EE3333 none 0", rows.last!]))
        for edit in ["remove K", "add tag t K 12 #111111 Wrong"] {
            reject("non-ASCII ID alias") {
                _ = try Drawing(Vector.revision(scene(["edit", edit]), of: capital.source))
            }
        }
        var attempts = 0
        do {
            _ = try await change.generate(previous: shifted) { _, _ in
                attempts += 1
                return try reply(["480 320", "text other 100 180 16 #111111 Check"])
            }
            check(false, "replacement dropped unrelated rows")
        } catch let error as Problem {
            check(attempts == 2 && error.why.contains("edit at a time"), "repair lost the original identity check")
        }
        var recolored = rows
        recolored[1] = rows[1].replacingOccurrences(of: "#EE3333", with: "#DDDDDD")
        for replacement in [recolored, rows + ["box cover 40 40 150 80 #DDDDDD none 0"]] {
            reject("implicit modification in a complete response") {
                _ = try Drawing(Vector.revision(scene(replacement), of: original.source))
            }
        }
        let resized = try await change.generate(previous: original) { _, _ in
            try reply(["800 600"] + rows.dropFirst())
        }
        check(resized.size == CGSize(width: 800, height: 600), "lost valid canvas change")
        // Apply a resize, color change and a mark beyond the old right edge
        // together. Evaluation order must not reject the intermediate layout.
        let poster = DrawingRequest("/refine widen the page, change its color and move the right node")!
        let right = "oval b 630 60 140 70 #FFFFFF #112233 2"
        let canvas = "canvas 800 400 #001122"
        var wide = rows
        wide[0] = "800 400 #001122"
        wide[3] = right
        let truth = try Drawing(scene(wide))
        var oneStep = DrawingHistory(original)
        for updates in [[canvas, right], [right, canvas]] {
            let result = try await poster.generate(previous: original) { _, repairing in
                check(!repairing, "valid mixed canvas edit needed a repair")
                return try reply(["edit"] + updates)
            }
            let decoded = try JSONDecoder().decode([String].self, from: Data(result.source.utf8))
            check(result.svg == truth.svg && decoded == wide, "lost canvas, arrow or unchanged row")
            oneStep.record(result)
        }
        check(try oneStep.restore(redo: false)?.drawing.source == original.source, "canvas undo split the edit")
        check(try oneStep.restore(redo: true)?.drawing.svg == truth.svg, "canvas redo lost the edit")
        let clear = try await poster.generate(previous: truth) { _, _ in
            try reply(["edit", "canvas 640 360 none", rows[3]])
        }
        check(try clear.svg == Drawing(scene(["640 360"] + rows.dropFirst())).svg, "did not clear page color")
        for edits in [[canvas,canvas], [canvas,"remove a"], ["canvas 640 360"], ["canvas 10 20 none"],
                      ["canvas 640 360 none extra"], ["canvas 640 360 #112"], ["canvas 4097 120 none"],
                      ["canvas 120 100 none"], ["canvas 640 360 none", "tag lead b 12 #ffffff Swapped"]] {
            reject("invalid or partial page edit") {
                _ = try Drawing(Vector.revision(scene(["edit"] + edits), of: original.source))
            }
        }
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let narrow = DrawingLayout(image: CGSize(width: 4096, height: 32), visible: visible, bar: nil)!
        let restored = narrow.fitting(original.size)
        check(restored?.canvas == DrawingLayout(image: original.size, visible: visible, bar: nil)?.canvas,
              "undo must refit the previous canvas")
        let fresh = DrawingRequest("/refine rename one", updating: start)!
        do {
            _ = try await fresh.generate(previous: shifted) { _, _ in try reply(update) }
            check(false, "pending fresh drawing reused a previous image")
        } catch {}
    }

    static func testLayout(_ image: CGSize) {
        for area in [CGRect(x: 0, y: 24, width: 1440, height: 830),
                     CGRect(x: -1280, y: 167, width: 1280, height: 720),
                     CGRect(x: 180, y: -1024, width: 768, height: 1024)] {
            for x in [area.minX, area.midX - 90, area.maxX - 180] {
                for y in [area.minY, area.midY, area.maxY - 50] {
                    let bar = CGRect(x: x, y: y, width: 180, height: 50)
                    let layout = DrawingLayout(image: image, visible: area, bar: bar)!
                    check(area.contains(layout.canvas) && area.contains(layout.toolbar), "off-screen content")
                    check(!layout.canvas.intersects(bar) && !layout.toolbar.intersects(bar), "bar collision")
                    check(layout.canvas.intersection(layout.toolbar).isEmpty, "control over drawing")
                }
            }
        }
        let small = CGRect(x: 0, y: 0, width: 240, height: 160)
        check(DrawingLayout(image: image, visible: small, bar: nil) == nil, "unsafe small area")
    }

    static func testPreview(_ image: Drawing, background: [UInt8] = [255, 255, 255]) throws {
        let context = CGContext(data: nil, width: 344, height: 224, bitsPerComponent: 8, bytesPerRow: 344 * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        try DrawingPage(image).paint(in: context, bounds: CGRect(x: 0, y: 0, width: 344, height: 224))
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        func color(_ x: Int, _ y: Int) -> [UInt8] {
            let i = (y * 344 + x) * 4
            return [bytes[i], bytes[i+1], bytes[i+2]]
        }
        check(color(64, 52) == [255, 0, 0], "missing red top-left mark")
        check(color(264, 152) == [0, 0, 255], "missing blue bottom-right mark")
        check(color(160, 52) == background, "unexpected background")
    }

    static func testStableLabels() throws {
        // Changing the glyphs used in one row must not change the weight or
        // position of another. Compare both halves so a blank image fails.
        func raster(_ name: String, _ scale: Int) throws -> Data {
            let source = try scene(["536 335", "text a 268 90 12 #000000 \(name)",
                                    "text b 268 240 12 #000000 Intake"])
            let width = 560 * scale, height = 359 * scale
            let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            try DrawingPage(Drawing(source)).paint(in: context, bounds: CGRect(x: 0, y: 0, width: 560, height: 359))
            return Data(bytes: context.data!, count: context.bytesPerRow * height)
        }
        for scale in [1, 2] {
            let before = try raster("Store", scale), after = try raster("Archive", scale)
            let half = before.count / 2
            check(before.prefix(half) != after.prefix(half), "new label did not appear")
            check(before.suffix(half) == after.suffix(half), "unrelated label shifted on rename")
        }
    }

    static func testFitting() throws {
        // Sample both edges of the page and the surrounding padding after
        // scaling. The artboard must fit equally well above and below 1x.
        for (width, height) in [(80, 50), (46, 92), (320, 200), (1600, 400), (700, 2800)] {
            let item = try Drawing(scene(["\(width) \(height)", "box fill 0 0 \(width) \(height) #FF0000 none 0"]))
            let context = CGContext(data: nil, width: 344, height: 224, bitsPerComponent: 8, bytesPerRow: 344 * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            try DrawingPage(item).paint(in: context, bounds: CGRect(x: 0, y: 0, width: 344, height: 224))
            let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
            func red(_ x: Int, _ y: Int) -> Bool {
                let i = 4 * (344 * y + x)
                return bytes[i] > 215 && bytes[i+1] < 32 && bytes[i+2] < 32
            }
            let scale = min(320 / CGFloat(width), 200 / CGFloat(height))
            let dx = Int(CGFloat(width) * scale / 2), dy = Int(CGFloat(height) * scale / 2)
            for sign in [-1, 1] {
                check(red(172 + sign * (dx - 2), 112) && red(172, 112 + sign * (dy - 2)), "undersized preview")
                check(!red(172 + sign * (dx + 2), 112) && !red(172, 112 + sign * (dy + 2)), "distorted preview")
            }
        }
    }

    static func testBackground() throws {
        let header = "320 200 #00FF00"
        let square = "box upper 0 0 80 80 #FF0000 none 0"
        let triangle = "path lower #0000FF none 0 M 240 200 L 260 100 L 320 200 Z"
        let art = try Drawing(scene([header, square, triangle]))
        let xml = String(decoding: art.svg, as: UTF8.self)
        check(xml.contains(##"<rect width="320" height="200" fill="#00FF00"/>"##), "lost canvas")
        check(xml.components(separatedBy: "stroke=\"none\"").count == 3, "unexpected outline")
        try testPreview(art, background: [0, 255, 0])
        for invalid in [
            ["320 200 url(bad)", square], ["320 200 #000000 extra", square],
            [header, "oval dot 0 0 20 30 none none 0"], [header, "path p none none 0 M 0 0 L 10 10"],
            [header, "box a 0 0 320 200 #112233 #112233 1"],
            [header, "box a 1 1 100 100 #112233 none 2"],
            [header, "path p #112233 #112233 0 M 0 0 L 10 10 L 20 0"],
        ] {
            reject("unsafe background or outline") { _ = try Drawing(scene(invalid)) }
        }
    }

    static func testPositions() throws {
        let marks = ["460 200", "oval a 25 75 50 50 #221166 none 0", "oval b 125 62.5 75 75 #4400FF none 0",
                     "oval c 275 37.5 125 125 #112233 none 0", "path p none #111111 1 M 12.125 180 L 420 180.25"]
        let drawing = try Drawing(scene(marks))
        let vector = try Vector(drawing.source)
        let centers = vector.marks.compactMap { entry -> CGFloat? in
            if case let .box(box, _, _, _) = entry.mark { return box.center.y }
            return nil
        }
        check(centers == [100, 100, 100], "mixed-size centerline")
        let svg = String(decoding: drawing.svg, as: UTF8.self)
        check(svg.contains("M12.125 180") && svg.contains("L420 180.25"), "fractional path geometry")
        for token in ["-0.5", "1.0005", "1.2.0", ".5", "3.", "1e3", "NaN", "inf", "460.1"] {
            reject("invalid position") { _ = try Drawing(scene(["460 200", "box a \(token) 2 10 10 #FFFF00 none 0"])) }
        }
        reject("fractional dimension") { _ = try Drawing(scene(["460 200", "box a 2 2 10.3 10 #FFFF00 none 0"])) }
    }

    static func testDragRaster() throws {
        for matte in ["", " #00FF00"] {
            let drawing = try Drawing(scene(["320 200" + matte, "box a 20 30 80 40 #FF0000 none 0",
                                             "text t 110 160 14 #334455 Field"]))
            let page = try DrawingPage(drawing)
            for ratio: CGFloat in [0.5, 1, 1.25, 2.5] {
                let view = CGRect(x: -44, y: 50, width: 320 * ratio + 24 + (ratio < 1 ? 50 : 0),
                                  height: 200 * ratio + 24 + (ratio < 1 ? 0 : 44))
                func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                    CGPoint(x: view.midX + (x - 160) * ratio, y: view.midY - (y - 100) * ratio)
                }
                let drag = DrawingMove(page: page, at: point(60, 50), in: view)!
                let label = DrawingMove(page: page, at: point(110, 160), in: view)!
                let end = point(160, 104)
                for factor: CGFloat in [1, 2] {
                    let w = Int(view.width * factor), h = Int(view.height * factor)
                    let image = drag.preview(at: end, backing: factor)!
                    check(image.width == w && image.height == h, "wrong drag backing size")
                    let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                    g.scaleBy(x: factor, y: factor)
                    g.translateBy(x: -view.minX, y: -view.minY)
                    g.draw(image, in: view)
                    func color(_ p: CGPoint) -> [UInt8] {
                        let x = Int((p.x - view.minX) * factor), y = Int((view.maxY - p.y) * factor)
                        let i = 4 * (y * w + x), ptr = g.data!.assumingMemoryBound(to: UInt8.self)
                        return [ptr[i], ptr[i + 1], ptr[i + 2]]
                    }
                    check(color(end) == [255, 0, 0] && color(point(60, 50)) == (matte.isEmpty ? [255,255,255] : [0,255,0]),
                          "drag lost its location or background")
                    check(drag.preview(at: point(10, 90), backing: factor) == nil
                          && label.preview(at: point(2, 70), backing: factor) == nil, "clipped drag shown")
                }
                check(drag.preview(at: end, backing: .infinity) == nil, "invalid bitmap dimensions")
                check(page.drawing.svg == drawing.svg, "drag changed the original document")
            }
        }
    }

    static func testMoves(_ folder: URL) throws {
        let rows = [
            "320 200", "box a 20 30 80 40 #0000FF none 0", "tag first a 12 #FFFF00 North",
            "oval b 220 30 80 40 #FF0000 none 0", "link edge a b #334455 2", "tag last b 12 #FFFFFF South",
            "path wire none #114444 2 M 40 140 Q 50 125 80 130 C 110 135 130 130 144 136 L 160 141",
            "text title 160 175 12 #112233 Field  &  <17 / Café",
        ]
        let original = try Drawing(scene(rows))
        let page = try DrawingPage(original)
        for ratio: CGFloat in [0.5, 1, 1.25, 2.5] {
            let bounds = CGRect(x: -38, y: 170, width: 320 * ratio + 24 + (ratio < 1 ? 88 : 0),
                                height: 200 * ratio + 24 + (ratio < 1 ? 0 : 30))
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: bounds.midX + (x - 160) * ratio, y: bounds.midY - (y - 100) * ratio)
            }
            func drag(_ x: CGFloat, _ y: CGFloat) -> DrawingMove? {
                DrawingMove(page: page, at: point(x, y), in: bounds)
            }
            check(drag(160, 50) == nil && drag(10, 10) == nil, "detached link or blank area")
            check(drag(222, 32) == nil, "ellipse hit outside its curve")
            guard let move = drag(60, 50), let changed = move.proposal(at: point(100, 90)) else {
                check(false, "moving a tag did not move its owner")
                return
            }
            var expected = rows
            expected[1] = "box a 60 70 80 40 #0000FF none 0"
            let source = changed.drawing.source
            let moved = try JSONDecoder().decode([String].self, from: Data(source.utf8))
            check(moved == expected, "lost paint order or modified unrelated content")
            let prompt = try DrawingRequest("/refine change the color")!.prompt(previous: changed.drawing)
            let payload = try JSONSerialization.jsonObject(with: Data(prompt.utf8)) as! [String: Any]
            check(payload["drawing"] as? [String] == expected, "refinement lost the local edit")
            let svg = String(decoding: changed.drawing.svg, as: UTF8.self)
            check(svg.contains(#"<g><rect x="60" y="70""#) && svg.contains(#"id="first" data-owner="a" x="100" y="94""#)
                  && svg.contains(#"id="last" data-owner="b""#)
                  && svg.contains(#"id="edge" data-from="a" data-to="b" d="M140 80L"#),
                  "shape, label or connector detached")
            check(svg.components(separatedBy: "<g>").count == 2 && svg.contains("Field  &amp;  &lt;17 / Café"),
                  "reordered layers or unescaped text")
            check(move.proposal(at: point(60, 50)) == nil && move.proposal(at: point(250, 50)) == nil
                  && move.proposal(at: point(20, 35)) == nil && move.proposal(at: point(-100, -100)) == nil,
                  "committed click, overlap, clipping or invalid final position")
            check(page.drawing.svg == original.svg, "transient drag mutated original")
            let next = move.proposal(at: point(66.25, 50))?.drawing.source
            check(next?.contains("box a 26.25 30 ") == true, "intermediate updates accumulated drift")
            check(drag(260, 50)?.proposal(at: point(260, 90))?.drawing.source.contains("oval b 220 70 ") == true,
                  "detached tag with intervening link")
            check(drag(40, 140)?.proposal(at: point(50, 130))?.drawing.source.contains(
                "M 50 130 Q 60 115 90 120 C 120 125 140 120 154 126 L 170 131") == true, "path controls split")
            let title = drag(160, 175)?.proposal(at: point(170, 170))?.drawing.svg
            check(title.map { String(decoding: $0, as: UTF8.self).contains(#"id="title" x="170" y="174""#) } == true,
                  "free text did not move")
            if ratio == 1 {
                try testSave(original, next: changed.drawing, root: folder)
                let bitmap = CGContext(data: nil, width: 344, height: 224, bitsPerComponent: 8, bytesPerRow: 344 * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                changed.paint(in: bitmap, bounds: CGRect(x: 0, y: 0, width: 344, height: 224))
                let bytes = bitmap.data!.assumingMemoryBound(to: UInt8.self)
                check(bytes[(48 * 344 + 44) * 4] == 255 && bytes[(87 * 344 + 86) * 4] == 0,
                      "raster lost the move or kept the original")
            }
        }
        let path = try Vector(original.source).translated(5, by: CGVector(dx: 2.0885, dy: 0))
        check(path.contains("M 42.089 140 Q 52.089 125 82.089 130 C 112.089 135 132.089 130 146.089 136 L 162.089 141"),
              "rounding changed relative control positions")
        let layered = try Drawing(scene(["200 120", "box a 12 12 80 64 #001122 none 0",
                                         "oval b 28 30 75 48 #220011 none 0"]))
        let crossing = try Vector(scene(["200 100", "box back 20 20 100 60 #0000FF none 0",
                                         "path top none #FF0000 1 M 10 21 L 170 21"]))
        check(crossing.movable(at: CGPoint(x: 65, y: 23), tolerance: 3) == 0, "nearby line stole the blue fill")
        check(crossing.movable(at: CGPoint(x: 65, y: 21), tolerance: 3) == 1, "top stroke lost an exact hit")
        check(crossing.movable(at: CGPoint(x: 149, y: 23), tolerance: 3) == 1, "lost thin stroke margin over blank area")
        let outline = try Vector(scene(["200 120", "box a 12 12 80 64 none #001122 2"]))
        check(outline.movable(at: CGPoint(x: 40, y: 45), tolerance: 2) == nil
              && outline.movable(at: CGPoint(x: 12, y: 45), tolerance: 2) == 0, "ignored transparent fill")
        reject("unsafe owner ID") {
            let bad = ["200 120", "box a\" 12 12 80 64 #001122 none 0", "tag t a\" 10 #EE2211 Hi"]
            _ = try Drawing(scene(bad))
        }
        let scene = try Vector(layered.source)
        check(scene.movable(at: CGPoint(x: 50, y: 45), tolerance: 2) == 1, "ignored frontmost layer")
        reject("nonfinite move") { _ = try scene.translated(0, by: CGVector(dx: CGFloat.infinity, dy: 1)) }
    }

    static func testMoveHistory() throws {
        let items = try (1...24).map { n in
            try Drawing(scene(["160 128", "box a \(n) 2 20 20 #0022FF none 0"]))
        }
        var history = DrawingHistory(items[0])
        check(try history.restore(redo: false) == nil, "undid an unedited drawing")
        for item in items.dropFirst() { history.record(item) }
        history.record(items.last!)
        for item in items.dropFirst(3).dropLast().reversed() {
            check(try history.restore(redo: false)?.drawing.svg == item.svg, "undo restored wrong export")
        }
        check(!history.canUndo && history.canRedo, "expected twenty moves")
        check(try history.restore(redo: true)?.drawing.source == items[4].source, "wrong redo source")
        history.record(items[1])
        check(!history.canRedo && history.canUndo, "new edit kept an obsolete redo")
        check(try history.restore(redo: false)?.drawing.svg == items[4].svg, "incorrect edit after redo")
    }

    static func testMarkGrammar() throws {
        try testPositions()
        // Label IDs are distinct from their owner. Literal symbols are data.
        let box = "box plaque 20 24 280 100 #FFF3CC #333333 2"
        let tag = "tag caption plaque 18 #111111 A&B < 17"
        let labelled = try Drawing(scene(["320 150", box, tag]))
        let xml = String(decoding: labelled.svg, as: UTF8.self)
        check(xml.contains("A&amp;B &lt; 17") && xml.contains(#"id="caption""#), "lost literal label")
        let combined = "<\u{301}A&\u{fe0f}D>\u{301}"
        let marked = try Vector(scene(["320 150", "text t 160 75 18 #AA0000 " + combined]))
        let edited = try Drawing(marked.translated(0, by: CGVector(dx: 2, dy: 2)))
        let document = try XMLDocument(data: edited.svg, options: .nodeLoadExternalEntitiesNever)
        let restored = document.rootElement()?.elements(forName: "text").first?.stringValue
        check(restored?.utf8.elementsEqual(combined.utf8) == true, "combined characters changed the SVG")
        for wrong in ["tag plaque 18 #111111 label", "tag caption missing 18 #111111 label"] {
            reject("missing or reused label ID") { _ = try Drawing(scene(["320 150", box, wrong])) }
        }

        // One initial point followed by exactly three coordinate pairs per cubic.
        let curve = "path line none #6935C3 3 M 20 100 C 60 20 110 20 160 100 C 210 180 260 180 300 100"
        let bytes = try Drawing(scene(["320 200", curve])).svg
        check(String(decoding: bytes, as: UTF8.self).contains("C60 20 110 20 160 100C210 180 260 180 300 100"),
              "lost cubic controls")
        let mixed = "path trace none #6935C3 3 M 100 150 L 160 25 Q 230 80 200 150 Z"
        let trace = try Drawing(scene(["320 200", mixed])).svg
        check(String(decoding: trace, as: UTF8.self).contains("M100 150L160 25Q230 80 200 150Z"), "lost path")
        for extra in [" 70", " 70 70", " 70 70 80 80", " Z Z", " M 12 10", " Q 10", " C 1 2 3 4",
                      " L 2", " q 3 4 5 6", " Z L 2 4", " L 999 200", " L 0 NaN"] {
            reject("incomplete curve segment") { _ = try Drawing(scene(["320 200", curve + extra])) }
        }
    }

    static func testSave(_ drawing: Drawing, next: Drawing, root: URL) throws {
        let url = root.appendingPathComponent(UUID().uuidString + ".svg")
        func absent() -> Bool { !FileManager.default.fileExists(atPath: url.path) }
        var export = DrawingExport(drawing)
        let cancelled = try export.begin()!
        check(try export.begin() == nil && absent(), "duplicate or eager write")
        check(try !export.finish(cancelled, selected: nil) && absent(), "cancel wrote data")
        let invalid = try export.begin()!
        reject("file type") { _ = try export.finish(invalid, selected: url.appendingPathExtension("txt")) }
        let old = try export.begin()!
        export.close()
        check(try !export.finish(old, selected: url) && absent(), "closed preview wrote data")
        check(try export.begin() == nil, "closed preview reopened")

        var current = DrawingExport(next)
        let valid = try current.begin()!
        check(try !current.finish(old, selected: url) && absent(), "stale panel wrote data")
        check(try current.finish(valid, selected: url), "save failed")
        check(try Data(contentsOf: url) == next.svg, "wrong revision")
        check(try !current.finish(valid, selected: url), "approval reused")
    }

    static func testExcalidraw(_ root: URL) throws {
        let literal = #"</text> & "link": "file:///example" 🗂 café"#
        let rows = [
            "480 240 #BCCDEF", "box privateName 40 40 120 60 #8899AA none 0",
            "oval other 340 40 100 60 none #334455 2", "link edge other privateName #112233 3",
            "tag name privateName 14 #111111 Label", "text note 240 200 12 #445566 \(literal)",
            "path trace #663322 none 0 M 380 145 L 260 110 L 320 165 Z"
        ]
        let original = try Drawing(scene(rows))
        let bounds = CGRect(x: 0, y: 0, width: 504, height: 264)
        let drag = try DrawingMove(page: DrawingPage(original), at: CGPoint(x: 112, y: 182), in: bounds)!
        let moved = drag.proposal(at: CGPoint(x: 136.5, y: 182))!
        let url = root.appendingPathComponent(UUID().uuidString + ".excalidraw")
        var output = DrawingExport(moved.drawing)
        let wrong = try output.begin(.svg)!
        reject("SVG in scene file") { _ = try output.finish(wrong, selected: url) }
        let reverse = try output.begin(.excalidraw)!
        reject("scene in SVG file") { _ = try output.finish(reverse, selected: url.appendingPathExtension("svg")) }
        let cancelled = try output.begin(.excalidraw)!
        check(try !output.finish(cancelled, selected: nil), "cancelled export")
        let token = try output.begin(.excalidraw)!
        check(try output.begin() == nil && !output.finish(cancelled, selected: url), "wrong approval")
        check(!FileManager.default.fileExists(atPath: url.path), "early export")
        check(try output.finish(token, selected: url), "scene export")
        let bytes = try Data(contentsOf: url)
        let doc = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        check(doc["type"] as? String == "excalidraw" && doc["version"] as? Int == 2
              && (doc["files"] as? NSDictionary)?.count == 0
              && (doc["appState"] as? [String: String]) == ["viewBackgroundColor": "#BCCDEF"]
              && !String(decoding: bytes, as: UTF8.self).contains("privateName"), "wrong scene metadata")
        let marks = doc["elements"] as! [[String: Any]]
        check(marks.compactMap { $0["type"] as? String } == ["rectangle","ellipse","arrow","text","text","line"]
              && marks.allSatisfy { $0["link"] is NSNull }, "paint order or active links")
        let group = marks[0]["groupIds"] as! [String]
        check(group.count == 1 && marks[3]["groupIds"] as? [String] == group
              && marks[4]["text"] as? String == literal, "lost label, grouping or literal text")
        check(marks[0]["x"] as? Double == 64.5 && marks[0]["strokeColor"] as? String == "transparent"
              && marks[2]["points"] as? [[Double]] == [[0,0],[-155.5,0]]
              && marks[5]["polygon"] as? Bool == true
              && marks[5]["points"] as? [[Double]] == [[0,0],[-120,-35],[-60,20],[0,0]], "changed geometry")
        for (owner, endpoint) in [(1, "startBinding"), (0, "endBinding")] {
            let binding = marks[2][endpoint] as! [String: Any]
            let references = marks[owner]["boundElements"] as! [[String: String]]
            check(binding["elementId"] as? String == marks[owner]["id"] as? String
                  && binding["fixedPoint"] as? [Double] == [owner == 1 ? 0 : 1, 0.5]
                  && references.first?["id"] == marks[2]["id"] as? String, "detached arrow")
        }
        // Repeated vertices are valid in the preview. The editable file must
        // keep distinct corners, without extra handles on zero-length edges.
        let paths = try Vector(scene([
            "320 200",
            "path segment none #111111 1 M 80 60 L 80 60 L 20 60 Z",
            "path back none #111111 1 M 80 60 L 20 60 L 80 60 L 20 60 Z",
            "path turn none #111111 1 M 80 60 L 20 60 L 20 60 L 20 100 L 20 60 L 90 60",
            "path triangle #223344 none 0 M 80 60 L 20 60 L 20 100 L 80 60 L 80 60 Z",
            "path close none #111111 1 M 80 60 L 80.001 60 L 20 60",
        ]))
        let export = try JSONSerialization.jsonObject(with: paths.excalidraw()) as! [String: Any]
        let lines = export["elements"] as! [[String: Any]]
        func points(_ index: Int) -> [[Double]] { lines[index]["points"] as! [[Double]] }
        check(lines.map { $0["polygon"] as! Bool } == [false, false, false, true, false],
              "polygon needs three distinct vertices")
        check(points(0) == [[0,0],[-60,0]] && points(1) == [[0,0],[-60,0],[0,0],[-60,0]],
              "closing a line added a handle or removed a retraced segment")
        check(points(2) == [[0,0],[-60,0],[-60,40],[-60,0],[10,0]]
              && points(3) == [[0,0],[-60,0],[-60,40],[0,0]], "duplicate handle or lost corner")
        check(points(4).count == 3 && abs(points(4)[1][0] - 0.001) < 1e-9, "nearby vertices merged")
        let vector = try Vector(moved.drawing.source)
        let clipboard = try moved.drawing.representations(.elements)
        check(clipboard.count == 1 && clipboard[0].0.identifier == "public.utf8-plain-text", "unexpected representations")
        let inserted = try JSONSerialization.jsonObject(with: clipboard[0].1) as! [String: Any]
        check(inserted["type"] as? String == "excalidraw/clipboard"
              && Set(inserted.keys) == ["type","elements","files"]
              && !String(decoding: clipboard[0].1, as: UTF8.self).contains("privateName"), "page state or source leaked")
        let batch = inserted["elements"] as! [[String: Any]]
        let originalIDs = Set(marks.compactMap { $0["id"] as? String })
        let pastedIDs = Set(batch.compactMap { $0["id"] as? String })
        check(pastedIDs.count == 6 && originalIDs.isDisjoint(with: pastedIDs)
              && batch[0]["x"] as? Double == 64.5 && batch[4]["text"] as? String == literal
              && batch[0]["groupIds"] as? [String] == batch[3]["groupIds"] as? [String]
              && (batch[2]["startBinding"] as? [String: Any])?["elementId"] as? String == batch[1]["id"] as? String
              && (batch[2]["endBinding"] as? [String: Any])?["elementId"] as? String == batch[0]["id"] as? String,
              "inserted drawing lost fresh identities, geometry, text, groups or arrow bindings")
        var remaining = marks.count
        reject("export past cancellation") {
            _ = try vector.excalidraw {
                remaining -= 1
                if remaining == 0 { throw CancellationError() }
            }
        }
        let stopped = try output.begin(.excalidraw)!
        output.close()
        check(try !output.finish(stopped, selected: url) && Data(contentsOf: url) == bytes, "save after Stop")
        check(!original.hasCurves, "straight paths and links need no conversion")
        for segment in ["C 20 40 90 60 140 80", "Q 40 80 120 80"] {
            var curves = try DrawingExport(Drawing(scene(rows + ["path c none #000000 2 M 20 20 \(segment)"])))
            reject("silently flattened curve") { _ = try curves.begin(.excalidraw) }
            reject("silently copied flattened curve") { _ = try curves.drawing.representations(.elements) }
            let exact = curves.drawing.svg
            check(curves.drawing.hasCurves, "missing menu warning")
            let flattened = try curves.drawing.representations(.elements, approximateCurves: true)
            let sceneFile = try curves.begin(.excalidraw, approximateCurves: true)!
            check(try curves.finish(sceneFile, selected: url), "editable export")
            for bytes in [flattened[0].1, try Data(contentsOf: url)] {
                let marks = try (JSONSerialization.jsonObject(with: bytes) as! [String: Any])["elements"] as! [[String: Any]]
                let curve = marks.last!
                let points = curve["points"] as! [[Double]]
                let binding = marks[2]["endBinding"] as! [String: Any]
                check(marks.count == 7 && binding["elementId"] as? String == marks[0]["id"] as? String,
                      "conversion changed the diagram or detached a connector")
                check(curve["type"] as? String == "line" && curve["polygon"] as? Bool == false
                      && points.count > 2 && points.first == [0,0]
                      && points.last == [segment.hasPrefix("C") ? 120 : 100,60], "lost curve endpoints or handles")
            }
            check(curves.drawing.svg == exact, "segment export changed the source")
            let graphic = try curves.drawing.representations(.artwork)
            let vectors = try curves.drawing.representations(.vector)
            check(vectors.count == 2 && vectors[0].1 == curves.drawing.preview && vectors[1].1 == curves.drawing.svg,
                  "vector-only copy must exclude bitmaps")
            check(graphic.map { $0.0.identifier } == ["com.adobe.pdf","public.svg-image","public.png"]
                  && graphic[0].1 == curves.drawing.preview && graphic[1].1 == curves.drawing.svg, "lost vector formats")
            check(try curves.pending == nil && curves.begin(.svg) != nil, "lost SVG option")
        }
    }

    static func testDenseLayout() throws {
        let tight = try Vector(scene(["200 100", "box a 20 20 22 16 #ffffff none 0",
                                      "tag name a 48 #111111 Go"]))
        let doc = try JSONSerialization.jsonObject(with: tight.excalidraw()) as! [String: Any]
        let fields = doc["elements"] as! [[String: Any]]
        let top = fields[1]["y"] as! Double, height = fields[1]["height"] as! Double
        check(top >= 20 && top + height <= 36, "editable label exceeds owner")
        for shape in ["oval", "box"] {
            let base = ["320 240", "\(shape) left 35 80 108 80 #101010 none 0",
                        "\(shape) right 154 80 108 80 #101010 none 0"]
            let tag = "tag name left 31 #eeeeee Inspection"
            let edge = "link wire left right #101010 5"
            for rows in [base + [edge], base + [tag], base + [edge,tag]] {
                let json = try scene(rows)
                guard let item = try? Drawing(json) else {
                    check(false, "tight layout discarded a viable \(shape) diagram")
                    return
                }
                let vector = try Vector(json)
                let file = try JSONSerialization.jsonObject(with: vector.excalidraw()) as! [String: Any]
                let marks = file["elements"] as! [[String: Any]]
                if rows.contains(edge) {
                    let path = vector.links["wire"]!.points
                    check(path.count == 4 && path.allSatisfy(vector.bounds.contains), "short link lacks a safe detour")
                    check(marks[2]["type"] as? String == "arrow" &&
                          (marks[2]["points"] as! [[Double]]).count == path.count, "detour flattened on export")
                }
                if rows.contains(tag) {
                    let size = marks.last!["fontSize"] as! Int
                    check(size >= 6 && size < 31 && marks.last!["text"] as? String == "Inspection",
                          "lost text while fitting its owner")
                    check(String(decoding: item.svg, as: UTF8.self).contains("font-size=\"\(size)\""),
                          "preview and export disagree about the fitted size")
                    check(try Drawing(item.source).svg == item.svg, "unstable fit after reloading")
                }
            }
        }
        reject("impossible label") {
            _ = try Drawing(scene(["100 100", "box owner 10 10 4 4 #112233 none 0", "tag t owner 20 #111111 impossible"]))
        }
    }

    static func testAttachedRows() throws {
        // 138 / 5 equals the editor height of a 24pt label. Moving its
        // shape must not change the fit through fractional rounding.
        let rows = ["640 480", "oval card 80.25 90.375 261 138 #EEEEEE none 0"]
            + (0..<5).map { "tag row\($0) card 28 #112233 Spacing  intact" }
        let old = try Vector(scene(rows))
        let new = try Vector(old.translated(0, by: CGVector(dx: 70, dy: 24)))
        for (a, b) in zip(old.marks.dropFirst(), new.marks.dropFirst()) {
            guard case let .label(_, before, _, _, _) = a.mark,
                  case let .label(_, after, _, _, _) = b.mark else { throw Vector.Failure.label }
            check(before == after, "moving a row changed its font size")
        }
        let sizes = [32, 15, 23, 12], names = ["Café & Co", "Sales", "74 percent", "Quarterly"]
        for shape in ["box", "oval"] {
            for height in [73, 146] {
                let first = ["640 320", "\(shape) a 42.5 70 214 \(height) none #333333 2",
                             "tag t0 a 32 #112233 Old", "box b 430 60 130 174 #AAAAAA none 0",
                             "link flow a b #223344 2", "text free 316 274 18 #445566 Footer"]
                let base = try scene(first)
                var additions = [String]()
                for count in 1...names.count {
                    let i = count - 1
                    let row = "tag t\(i) a \(sizes[i]) #112233 \(names[i])"
                    additions.append(i == 0 ? row : "add " + row)
                    let source = try Vector.revision(scene(["edit"] + additions), of: base)
                    let original = try Vector(source)
                    let moved = try original.translated(0, by: CGVector(dx: 20, dy: 6))
                    for json in [source, moved] {
                        let drawing = try Drawing(json), vector = try Vector(json)
                        let xml = try XMLDocument(data: drawing.svg, options: .nodeLoadExternalEntitiesNever)
                        let lines = try xml.nodes(forXPath: "//*[@data-owner='a']") as! [XMLElement]
                        check(lines.count == count, "lost attached label")
                        guard case let .box(owner, _, _, _) = vector.marks[0].mark else { throw Vector.Failure.reference }
                        for clipboard in [false, true] {
                            let data = try vector.excalidraw(clipboard: clipboard)
                            let doc = try JSONSerialization.jsonObject(with: data) as! [String: Any]
                            let marks = doc["elements"] as! [[String: Any]]
                            let group = marks[0]["groupIds"] as! [String]
                            check(group.count == 1 && marks[3]["type"] as? String == "arrow", "owner or link reordered")
                            let texts = marks.filter { $0["type"] as? String == "text" && $0["groupIds"] as? [String] == group }
                            check(texts.count == count, "tag lost its group")
                            var bottom = owner.r.minY
                            for (j, item) in texts.enumerated() {
                                let label = CGRect(x: item["x"] as! Double, y: item["y"] as! Double,
                                                   width: item["width"] as! Double, height: item["height"] as! Double)
                                let size = item["fontSize"] as! Double
                                check(label.minY >= bottom && owner.r.contains(label), "labels overlap or clip")
                                bottom = label.maxY
                                if owner.oval {
                                    let y = max(owner.center.y - label.minY, label.maxY - owner.center.y)
                                    check(hypot(label.width / owner.r.width, 2*y / owner.r.height) <= 1 + 1e-9, "oval clips a label")
                                }
                                let line = lines[j]
                                func number(_ name: String) -> Double { Double(line.attribute(forName: name)!.stringValue!)! }
                                check(item["text"] as? String == names[j] && line.stringValue == names[j] &&
                                      (6...Double(sizes[j])).contains(size) && number("font-size") == size &&
                                      abs(number("x") - label.midX) < 1e-9 &&
                                      abs(number("y") - size/3 - label.midY) < 1e-9, "SVG and editor layout differ")
                                let center = CGPoint(x: label.midX, y: label.midY)
                                check(vector.movable(at: center, tolerance: 0) == 0, "tag no longer selects its owner")
                                if count == 1 { check(center == owner.center, "single tag shifted") }
                            }
                        }
                    }
                }
            }
            let single = try Drawing(scene(["160 64", "\(shape) a 10 10 120 12 #FFFFFF none 0", "tag first a 6 #111111 A"]))
            var history = DrawingHistory(single)
            let rename = try Drawing(Vector.revision(scene(["edit", "tag first a 6 #111111 B"]), of: single.source))
            history.record(rename)
            check(try history.restore(redo: false)?.drawing.svg == single.svg, "undo label")
            reject("labels below minimum size") {
                let result = try Vector.revision(scene(["edit", "add tag second a 6 #111111 C"]), of: single.source)
                history.record(try Drawing(result))
            }
            check(try history.restore(redo: true)?.drawing.svg == rename.svg, "failed layout lost redo")
        }
        print("Attached label layout, edits, movement, exports and overflow passed.")
    }

    static func testLinkPlacement() throws {
        let tight = ["200 110", "box a 12 5 80 100 #EEEEEE none 0", "box b 95 5 80 100 #EEEEEE none 0"]
        let route = try Vector(scene(tight + ["link edge a b #111111 1"]))
        let safe = route.bounds.insetBy(dx: 0.5, dy: 0.5)
        let marginPath = route.links["edge"]!.points
        check(marginPath.count == 4 && marginPath.allSatisfy(safe.contains), "lost route at page edge")
        reject("arrowhead too long for either margin") {
            _ = try Vector(scene(tight + ["link edge a b #111111 2"]))
        }

        // Equal detours should enter and leave the shared box on opposite
        // sides, including after fractional moves and with different strokes.
        let nodes = ["640 420", "box a 195.1 115.1 100 190 #DDDDDD none 0",
                     "box b 300.1 194.1 100 32 #DDDDDD none 0", "box c 405.1 128.1 100 164 #DDDDDD none 0"]
        let edges = ["link first a b #123456 2", "link next b c #123456 7"]
        let chain = try Vector(scene(nodes + edges))
        let first = chain.links["first"]!.points, next = chain.links["next"]!.points
        check(first.count == 4 && next.count == 4 && abs(first.last!.y - next[0].y) > 31,
              "equal detours share an incoming and outgoing anchor")
        let separated = try Vector(chain.translated(0, by: CGVector(dx: -30, dy: 0)))
        check(separated.links["first"]!.points.count == 2 && separated.links["next"]!.points.count == 4,
              "a clear direct connection became a detour")
        let obstacle = ["box lower 385 299 30 30 #111111 none 0"]
        let forced = try Vector(scene(nodes + edges + obstacle))
        check(forced.links["next"]!.points[1].y < 194, "preferred an occupied route over a clear one")

        let boxes = ["480 260", "box a 30 105 80 50 #CCCCCC none 0", "oval b 370 105 80 50 #CCCCCC none 0"]
        let edge = "link wire b a #000000 2"
        let middle = ["box c 185 90 110 80 #FFFFFF #123456 2", "tag name c 14 #000000 Center"]
        for early in [false, true] {
            let input = try scene(boxes + (early ? [edge] + middle : middle + [edge]))
            let vector = try Vector(input)
            let owner = early ? 3 : 2, wire = early ? 2 : 4
            let center = CGPoint(x: 240, y: 130)
            check(vector.movable(at: center, tolerance: 3) == owner, "connector stole the middle label")
            let route = vector.links["wire"]!.points
            check(route.count == 4 && route.first!.x > route.last!.x, "obstructed link stayed straight")
            guard case let .path(path, _, _, _) = vector.marks[wire].mark else { fatalError("missing wire") }
            var vertices = [CGPoint]()
            path.applyWithBlock { step in
                if step.pointee.type != .closeSubpath { vertices.append(step.pointee.points[0]) }
            }
            check(vertices.starts(with: route), "rendered wire disagrees with its vertices")
            for paste in [true, false] {
                let doc = try JSONSerialization.jsonObject(with: vector.excalidraw(clipboard: paste)) as! [String: Any]
                let elements = doc["elements"] as! [[String: Any]]
                let arrow = elements[wire]
                let origin = route[0]
                let relative = route.map { [Double($0.x - origin.x), Double($0.y - origin.y)] }
                let binding = arrow["endBinding"] as! [String: Any]
                check(arrow["points"] as? [[Double]] == relative && arrow["height"] as! Double > 0 &&
                      binding["elementId"] as? String == elements[0]["id"] as? String &&
                      binding["fixedPoint"] as? [Double] == [0.5, (route.last!.y - 105) / 50],
                      "export lost the bend, the extents or the destination anchor")
            }
            let moved = try vector.translated(owner, by: CGVector(dx: 0, dy: 80))
            check(try Vector(moved).links["wire"]!.points.count == 2, "unnecessary bend after drag")
            let restored = try Vector.revision(scene(["edit", middle[0]]), of: moved)
            check(try Vector(restored).svg() == vector.svg(), "refinement changed the route or paint order")
        }
        // A later object can overlap just the edges of the endpoints.
        // Preserve backgrounds that actually enclose them. Keep both bindings
        // when revising through a detour and back to a clear direct route.
        let backing = "box backdrop 0 0 480 260 #FFFFFF none 0"
        let base = try scene([boxes[0], backing, boxes[1], boxes[2], edge])
        let added = try scene(["edit", "add box overlay 108 105 264 50 #0000FF none 0"])
        let revised = try Vector.revision(added, of: base)
        let bent = try Vector(revised)
        check(bent.links["wire"]?.points.count == 4, "edge overlap obscured a connector")
        for copy in [false, true] {
            let doc = try JSONSerialization.jsonObject(with: bent.excalidraw(clipboard: copy)) as! [String: Any]
            let items = doc["elements"] as! [[String: Any]]
            let arrow = items[3]
            check((arrow["points"] as? [[Double]])?.count == 4, "lost editable detour")
            for (index, key) in [(2, "startBinding"), (1, "endBinding")] {
                let binding = arrow[key] as! [String: Any]
                let refs = items[index]["boundElements"] as! [[String: String]]
                check(binding["elementId"] as? String == items[index]["id"] as? String &&
                      refs.first?["id"] == arrow["id"] as? String, "detached revised arrow")
            }
        }
        let clearEdit = try scene(["edit", "box overlay 108 180 264 50 #0000FF none 0"])
        let unblocked = try Vector(Vector.revision(clearEdit, of: revised))
        check(unblocked.links["wire"]?.points.count == 2, "clear route stayed bent")
        reject("blocked fallback cut across the full-height obstruction") {
            let wall = try scene(["edit", "box overlay 111 0 258 260 #0000FF none 0"])
            _ = try Drawing(Vector.revision(wall, of: revised))
        }
        // The default bends both hit nearby marks. An outer lane is clear.
        let rails = ["box upper 145 70 190 15 #FFFFFF none 0", "box lower 145 175 190 15 #FFFFFF none 0"]
        for link in [edge, "link wire a b #000000 2"] {
            let route = try Vector(scene(boxes + middle + rails + [link])).links["wire"]!.points
            check(route.count == 4 && (route[1].y < 69 || route[1].y > 191),
                  "obstructed bends fell back to a covered line")
        }
        let top = ["480 200", "box a 30 2 80 50 #CCCCCC none 0", "oval b 370 2 80 50 #CCCCCC none 0"]
        let blocked = try Vector(scene(top + [edge, "box c 185 1 110 60 #000000 none 0"]))
        let detour = blocked.links["wire"]!.points
        check(detour.count == 4 && detour[1].y > 61, "routed outside the page")
        let diagonal = ["480 260", boxes[1], "oval b 370 200 80 50 #CCCCCC none 0", edge]
        let clear = try Vector(scene(diagonal + ["box c 150 195 45 25 #FFFFFF none 0"]))
        check(clear.links["wire"]!.points.count == 2, "off-path box changed a clear diagonal")

        // These shapes miss the shaft but would cover both sides of the tip.
        let tip = boxes + ["link end a b #000000 8"]
        let nearby = ["box c 334 105 25 18 #FFFFFF none 0", "box d 334 137 25 18 #FFFFFF none 0"]
        let covered = try Vector(scene(tip + nearby))
        check(covered.links["end"]!.points.count > 2, "arrowhead hidden behind neighboring marks")
        let data = try covered.excalidraw()
        let file = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let items = file["elements"] as! [[String: Any]]
        let points = items[2]["points"] as! [[Double]]
        check(points.count == covered.links["end"]!.points.count, "missing editable arrow detour")
        let clearTip = try Vector(scene(tip + ["box c 230 105 25 18 #FFFFFF none 0"]))
        check(clearTip.links["end"]!.points.count == 2, "clear shaft routed as wide as an arrowhead")
    }

    static func testCurveGeometry() throws {
        let loop = "path shape #22AA11 none 0 M 20 100 Q 100 20 180 100 C 180 180 20 180 20 100 Z"
        let sceneData = try Vector(scene(["200 200", loop])).excalidraw(approximateCurves: true)
        let item = try (JSONSerialization.jsonObject(with: sceneData) as! [String: Any])["elements"] as! [[String: Any]]
        let points = item[0]["points"] as! [[Double]]
        check(item[0]["polygon"] as? Bool == true && item[0]["backgroundColor"] as? String == "#22AA11"
              && points.first == points.last && points.contains([80, -40]) && points.contains([80, 60])
              && item[0]["height"] as? Double == 100, "filled curve geometry, closure or bounds")
        let tiny = try Vector(scene(["64 64", "path t none #112233 2 M 20 20 Q 20.01 20.01 20 20"]))
        reject("collapsed curve") { _ = try tiny.excalidraw(approximateCurves: true) }
        let dense = "path d none #000000 1 M 20 20" + String(repeating: " Q 4000 4000 20 20", count: 200)
        let capped = try Vector(scene(["4096 4096", dense]))
        reject("excessive vertex count") { _ = try capped.excalidraw(approximateCurves: true) }
    }

    @MainActor static func testRecovery(_ source: String) async throws {
        let request = DrawingRequest("/draw two nodes")!
        let malformed = try scene(["320 200", "path line none #000000 2 M 10 10 C 25 25"])
        func reply(_ source: String) throws -> DrawingReply {
            var value = DrawingReply()
            try value.accept(Step.parse("SAY " + source))
            try value.accept(Step.parse("DONE"))
            return value
        }
        let blank = try await DrawingRequest("/draw blank 400x270")!.generate(previous: nil) { _,_ in
            preconditionFailure("local page requested a model")
        }
        let changePage = DrawingRequest("/refine resize the page and change its background")!
        let resized = try await changePage.generate(previous: blank) { _, repairing in
            check(!repairing, "valid blank page edit wasted a repair")
            return try reply(scene(["edit", "canvas 800 640 #aabbcc"]))
        }
        let reverted = try await changePage.generate(previous: resized) { _, repairing in
            check(!repairing, "clearing a blank page color wasted a repair")
            return try reply(scene(["edit", "canvas 400 270 none"]))
        }
        check(try resized.svg == Drawing(scene(["800 640 #aabbcc"]), allowBlank: true).svg &&
              reverted.svg == blank.svg, "page-only revisions lost the size or color")
        let populated = try Drawing(scene(["400 270", "box only 30 40 120 50 #224466 none 0"]))
        do {
            _ = try await reply(scene(["edit", "remove only"])).render(previous: populated)
            check(false, "a model edit silently erased the last mark")
        } catch Vector.Failure.syntax {}

        // The head cannot fit between these nodes. A nearby shape clears
        // the bent shaft but not the width of a hypothetical head there.
        let nodes = ["210 210", "box a 22 65 80 80 #ffffff none 0", "box b 107 65 80 80 #ffffff none 0",
                     "link e a b #223344 3"]
        let nearby = ["box c 90 40 22 8 #cccccc none 0", "box d 90 162 22 8 #cccccc none 0"]
        let prior = try Drawing(scene(nodes))
        let original = try await request.generate(previous: nil) { _, repairing in
            check(!repairing, "repair requested despite a clear arrow route")
            return try reply(scene(nodes + nearby))
        }
        let edit = DrawingRequest("/refine add two small boxes")!
        let updated = try await edit.generate(previous: prior) { _, repairing in
            check(!repairing, "repair requested for a clear route during revision")
            return try reply(scene(["edit"] + nearby.map { "add " + $0 }))
        }
        check(try original.svg == updated.svg && Vector(updated.source).links["e"]?.points.count == 4,
              "rerouting during refinement lost a bend or changed the scene")
        reject("both shafts touch the neighboring boxes") {
            _ = try Vector(scene(nodes + ["box c 90 42.5 22 8 #cccccc none 0", "box d 90 159.5 22 8 #cccccc none 0"]))
        }
        reject("both shafts clear but the two possible heads are covered") {
            _ = try Vector(scene(nodes + ["box c 141 55 2 3 #cccccc none 0", "box d 141 152 2 3 #cccccc none 0"]))
        }

        var seen = [Bool]()
        let revised = try await request.generate(previous: nil) { prompt, repair in
            seen.append(repair)
            check(prompt.contains("validation_error") == repair, "missing recovery context")
            check(prompt.contains("two nodes") && !prompt.contains("#000000"), "incorrect recovery payload")
            return try reply(repair ? source : malformed)
        }
        check(seen == [false, true] && revised.source == source, "failed to recover once")
        let context = DrawingRequest.Context().adding(request)
        let change = DrawingRequest("/refine widen the gap")!
        _ = try await change.generate(previous: revised, context: context) { prompt, repair in
            let p = try JSONSerialization.jsonObject(with: Data(prompt.utf8)) as! [String: Any]
            check(p["prior_requests"] as? [String] == ["two nodes"] && p["request"] as? String == "widen the gap"
                  && !prompt.contains("#000000"), "lost context or repeated invalid reply in correction")
            return try reply(repair ? source : malformed)
        }
        // Failed connectors need a spacing or thickness correction. Do not
        // feed the rejected marks or any private text back to the provider.
        let crowded = ["200 110", "box a 12 5 80 100 #EEEEEE none 0", "box b 95 5 80 100 #EEEEEE none 0"]
        for fixed in [true, false] {
            var calls = 0
            do {
                let result = try await request.generate(previous: nil) { prompt, repairing in
                    let payload = try JSONSerialization.jsonObject(with: Data(prompt.utf8)) as! [String: Any]
                    calls += 1
                    check(calls <= 2 && repairing == (calls == 2), "unexpected connector attempt")
                    if repairing {
                        check(payload["validation_error"] as? String == Vector.Failure.connector.advice &&
                              !prompt.contains("RejectedID"), "wrong connector advice or leaked mark")
                    }
                    let row = repairing && fixed ? "link wire a b #111111 1" : "link RejectedID a b #111111 2"
                    return try reply(scene(crowded + [row]))
                }
                check(fixed && calls == 2 && result.source.contains("wire"), "accepted an impossible connector")
            } catch let error as Problem {
                check(!fixed && calls == 2 && error.why.contains("arrow") && !error.why.contains("RejectedID"),
                      "lost the final connector cause or published rejected data")
            }
        }
        // Change the failure category on the second attempt. Report that
        // final problem only, with no rejected data in the prompt or UI.
        var reasons = Set<String>()
        let invalidScenes = [
            ["160 96", "box bad 100 40 80 22 #123456 none 0"],
            ["160 96", "text bad 10 12 84 #123456 PrivateLabel"],
            ["160 96", "tag bad lost 15 #123456 PrivateLabel"],
            ["160 96", "box bad 10 10 22 15 #123 none 0"],
            ["160 96", "path bad none #123456 2 M 10 10 Q"],
            ["160 96", "invalid bad PrivateLabel"],
            ["160 96"] + (1...81).map { "box a\($0) 10 10 32 32 #123456 none 0" }
        ]
        for rows in invalidScenes {
            var calls = 0
            do {
                _ = try await request.generate(previous: nil) { prompt, repairing in
                    calls += 1
                    check(!prompt.contains("PrivateLabel"), "rejected text returned in a repair")
                    return try reply(scene(repairing ? rows : ["160 96", "image bad PrivateLabel"]))
                }
                check(false, "invalid correction accepted")
            } catch let error as Problem {
                check(calls == 2 && !error.why.contains("PrivateLabel") && !error.why.contains("#123"),
                      "invalid reply echoed to user")
                reasons.insert(error.why)
            }
        }
        check(reasons.count == invalidScenes.count, "lost category after the correction")
        for kind in ["invalid", "action", "incomplete", "stop"] {
            var calls = 0
            do {
                _ = try await request.generate(previous: nil) { _, _ in
                    calls += 1
                    var value = DrawingReply()
                    switch kind {
                    case "stop": throw CancellationError()
                    case "action": try value.accept(Step.parse("CLICK 22 40"))
                    case "incomplete": try value.accept(Step.parse("SAY " + source))
                    default: return try reply(malformed)
                    }
                    return value
                }
                check(false, "accepted rejected response")
            } catch {
                check(calls == (kind == "invalid" ? 2 : 1), "retried unsafe or interrupted output")
            }
        }
    }

    static func testCancelledSave(_ drawing: Drawing, root: URL) async throws {
        for format in DrawingExport.Format.allCases {
            let url = root.appendingPathComponent("cancelled." + format.rawValue)
            for cancelBeforeApproval in [false, true] {
                let task = Task {
                    var export = DrawingExport(drawing)
                    if cancelBeforeApproval { withUnsafeCurrentTask { $0?.cancel() } }
                    do {
                        let token = try export.begin(format)!
                        check(!cancelBeforeApproval, "began a cancelled export")
                        withUnsafeCurrentTask { $0?.cancel() }
                        _ = try export.finish(token, selected: url)
                        check(false, "wrote after task cancellation")
                    } catch is CancellationError {
                        check(export.pending == nil, "retained cancelled approval")
                    }
                }
                try await task.value
                check(!FileManager.default.fileExists(atPath: url.path), "cancelled export wrote a file")
            }
        }
    }

    static func main() async throws {
        let rows = ["320 200", "box start 20 20 64 40 #FF0000 #990000 2",
                    "oval end 220 120 64 40 #0000FF #000099 2", "link arrow start end #111111 3"]
        let source = try scene(rows)
        let drawing = try await modelReply(["SAY " + source, "DONE"])
        try await testRecovery(source)
        try await testContext(drawing)
        try await testAddressedSteering()
        try await testScopedEdits()
        try await testLocalInk()
        try testRequest(drawing)
        try testMoveHistory()
        try testMarkGrammar()
        try testBackground()
        try testStableLabels()
        try testFitting()
        try testDragRaster()
        try testMoves(URL(fileURLWithPath: CommandLine.arguments[1]))
        try testPreview(drawing)
        for size in [drawing.size, CGSize(width: 32, height: 4096), CGSize(width: 4096, height: 32)] {
            testLayout(size)
        }
        let updated = try Drawing(scene(rows + ["text title 160 80 10 #111111 </text><script> &"]))
        let xml = String(decoding: updated.svg, as: UTF8.self)
        check(!xml.contains("<script>") && xml.contains("&lt;script&gt; &amp;"), "unescaped markup")
        try testSave(drawing, next: updated, root: URL(fileURLWithPath: CommandLine.arguments[1]))
        try await testCancelledSave(drawing, root: URL(fileURLWithPath: CommandLine.arguments[1]))
        try testExcalidraw(URL(fileURLWithPath: CommandLine.arguments[1]))
        try testDenseLayout()
        try testAttachedRows()
        try testLinkPlacement()
        try testCurveGeometry()

        for invalid in [
            "<svg/>", "[]", String(repeating: "a", count: 5001), try scene(rows + [rows[1]]),
            try scene(rows + ["image pic local-file"]), try scene(rows + ["text t 12 10 180 #000000 clipped"]),
            try scene(rows + ["box id 318 191 40 90 none #ABCDEF 2"]),
            try scene(rows + ["text bad 70 80 12 #000000 deceptive\u{202e}label"]),
            try scene(rows + ["path i none url(bad) 2 M 10 20 L 80 90"]),
        ] {
            reject("unsafe scene") { _ = try Drawing(invalid) }
        }
        for lines in [["SAY " + source], ["CLICK 0 0", "DONE"], ["SAY " + source, "KEY return", "DONE"],
                      ["SAY " + source, "SAY " + source, "DONE"], ["DONE"], ["SAY <svg/>", "DONE"]] {
            do {
                _ = try await modelReply(lines)
                check(false, "accepted invalid drawing reply")
            } catch {}
        }
        let interrupted = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await modelReply(["SAY " + source, "DONE"])
        }
        do {
            _ = try await interrupted.value
            check(false, "canceled request published")
        } catch is CancellationError {}
        print("Drawing tests passed. Requests, rendering, placement, edits, export, cancellation and invalid replies.")
    }
}
