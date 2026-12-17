import CoreVideo
import Foundation
import ScreenCaptureKit
import ApplicationServices

/// Synthetic pixels only. No screen access, input events or windows.
@main struct FrameTests {
    static func timeCopies() {
        for (w, h) in [(600, 700), (1920, 1080), (1920, 1440)] {
            var src: CVPixelBuffer?
            precondition(CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, nil, &src) == kCVReturnSuccess)
            let buffer = src!
            CVPixelBufferLockBaseAddress(buffer, [])
            memset(CVPixelBufferGetBaseAddress(buffer)!, 21, CVPixelBufferGetBytesPerRow(buffer)*h)
            CVPixelBufferUnlockBaseAddress(buffer, [])
            let owner = CaptureFrames()
            var times = [Double](), held = [CVPixelBuffer]()
            for i in 0..<330 {
                let t = clockMS()
                let copy = owner.copy(buffer)!
                let cost = clockMS() - t
                if i >= 30 { times.append(cost) }
                held.append(copy)
                if held.count >= 5 { held.removeFirst() }
            }
            times.sort()
            print(w, h, "ms (p50/95/99,max)", times[149], times[284], times[296], times[299])
        }
    }

    static func checkStorage() {
        func image(_ width: Int, _ height: Int, _ format: OSType = kCVPixelFormatType_32BGRA) -> CVPixelBuffer {
            var result: CVPixelBuffer?
            let attributes = [kCVPixelBufferBytesPerRowAlignmentKey: 256] as CFDictionary
            precondition(CVPixelBufferCreate(nil, width, height, format, attributes, &result) == kCVReturnSuccess)
            return result!
        }
        let frames = CaptureFrames()
        let src = image(17, 11)
        func visit(_ pixels: CVPixelBuffer, _ f: (UnsafeMutableRawPointer, Int32) -> Void) {
            precondition(CVPixelBufferLockBaseAddress(pixels, []) == kCVReturnSuccess)
            defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
            let bytes = CVPixelBufferGetBaseAddress(pixels)!
            for row in 0..<11 { f(bytes + row * CVPixelBufferGetBytesPerRow(pixels), Int32(row)) }
        }
        var held = [CVPixelBuffer]()
        for i in 0..<10 {
            visit(src) { ptr, y in memset(ptr, Int32(i * 12) + y, 17 * 4) }
            let copied = frames.copy(src)!
            precondition(copied !== src)
            held.append(copied)
        }
        visit(src) { ptr, _ in memset(ptr, 255, 17 * 4) }
        precondition(frames.copy(src) == nil)
        for (i, pixels) in held.enumerated() {
            visit(pixels) { ptr, y in
                for x in 0..<(17 * 4) {
                    precondition(ptr.load(fromByteOffset: x, as: UInt8.self) == UInt8(Int32(i * 12) + y))
                }
            }
        }
        held.removeFirst()
        precondition(frames.copy(src) != nil)
        precondition(frames.copy(image(17, 11, kCVPixelFormatType_32ARGB)) == nil)
        let rotated = frames.copy(image(11, 17))!
        precondition(CVPixelBufferGetWidth(rotated) == 11 && CVPixelBufferGetHeight(rotated) == 17)
        withExtendedLifetime(held) {}
        print("Capture storage, stride, exhaustion, recovery, format and size changes passed.")
    }

    static func checkClock() {
        var storage: CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil, 24, 24, kCVPixelFormatType_32BGRA, nil, &storage) == kCVReturnSuccess)
        let img = storage!
        let region = CGRect(x: 42, y: -50, width: 24, height: 24)
        func frame(_ state: SCFrameStatus, _ value: Any?, _ prior: Frame? = nil) -> Frame? {
            Sight.received(state, image: state == .complete ? img : nil, region: region,
                           number: (prior?.number ?? 0) + 1, displayTime: value, at: clockMS(), previous: prior)
        }
        let before = mach_absolute_time()
        Thread.sleep(forTimeInterval: 0.003)
        let inputEvent = clockMS()
        Thread.sleep(forTimeInterval: 0.003)
        let after = mach_absolute_time()
        let previous = frame(.complete, NSNumber(value: before))!
        let idle = frame(.idle, after, previous)!
        let next = frame(.complete, after, previous)!
        precondition(previous.ms < inputEvent && inputEvent < next.ms)
        var scaled: CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil, 48, 48, kCVPixelFormatType_32BGRA, nil, &scaled) == 0)
        let changedScale = Frame(buffer: scaled!, rect: region, number: next.number, ms: next.ms)
        precondition(!previous.shareable(since: 0, latest: changedScale, at: next.ms))
        for other in [changedScale,
                      Frame(buffer: img, rect: region, number: previous.number, ms: next.ms),
                      Frame(buffer: img, rect: region, number: previous.number - 1, ms: next.ms),
                      Frame(buffer: img, rect: region, number: next.number, ms: previous.ms - 1)] {
            precondition(other.changed(from: previous) && other.pixelChange(from: previous) == nil)
        }
        precondition(previous.number == idle.number && previous.ms == idle.ms && idle.freshnessMS == next.ms)
        precondition(previous.number != next.number)
        precondition(!idle.changed(from: previous))
        // Planning saw A. A different B arrived before the action and then
        // received an idle heartbeat after it. B must not verify the action.
        var blank: CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil, 24, 24, kCVPixelFormatType_32BGRA, nil, &blank) == kCVReturnSuccess)
        for (pixels, fill) in [(blank!, UInt8(255)), (img, UInt8(0))] {
            precondition(CVPixelBufferLockBaseAddress(pixels, []) == kCVReturnSuccess)
            memset(CVPixelBufferGetBaseAddress(pixels)!, Int32(fill), CVPixelBufferGetBytesPerRow(pixels) * 24)
            CVPixelBufferUnlockBaseAddress(pixels, [])
        }
        let plan = Frame(buffer: blank!, rect: region, number: 0, ms: previous.ms - 1)
        precondition(idle.number != plan.number && idle.changed(from: plan))
        precondition(idle.freshnessMS >= inputEvent && idle.ms < inputEvent)
        precondition(next.ms >= inputEvent && next.number != plan.number && next.changed(from: plan))
        precondition(!idle.confirmsChange(from: plan, after: inputEvent))
        precondition(next.confirmsChange(from: plan, after: inputEvent))
        precondition(!next.confirmsChange(from: previous, after: inputEvent))
        let moved = Frame(buffer: blank!, rect: region.offsetBy(dx: -50, dy: 0), number: 50, ms: next.ms)
        precondition(moved.changed(from: next) && !moved.confirmsChange(from: next, after: inputEvent))
        let noTime = frame(.complete, nil)!
        precondition(!noTime.confirmsChange(from: plan, after: inputEvent))
        precondition(frame(.idle, after, noTime)?.ms == -.infinity)
        precondition(frame(.idle, after) == nil)
        precondition(frame(.complete, before, next)?.ms == next.ms)
        for invalid: Any? in [nil, -1, 0, "123", after + 1_000_000_000] {
            precondition(frame(.complete, invalid)?.ms == -.infinity)
            precondition(frame(.idle, invalid, previous)?.ms == previous.ms)
        }
        for status in [SCFrameStatus.blank, .suspended, .stopped] {
            precondition(frame(status, after, previous) == nil)
            precondition(frame(status, before, next) == nil)
        }
        // A complete sample delivered 7 ms early has a real upcoming
        // presentation, but cannot prove input posted in the meantime.
        let display = CMClockMakeHostTimeFromSystemUnits(after)
        let time = display.seconds * 1000, arrival = time - 7
        func allowed(_ state: SCFrameStatus, _ sample: CMTime, _ at: Double) -> Bool {
            Sight.presentation(state, displayTime: after, sample: sample, at: at) == after
        }
        for state in [SCFrameStatus.complete, .started, .idle] {
            precondition(allowed(state, display, arrival))
            precondition(allowed(state, .invalid, time + 1))
            precondition(!allowed(state, .invalid, arrival))
            precondition(!allowed(state, display, time - 40))
            precondition(!allowed(state, display + CMTime(value: 1, timescale: 1000), arrival))
        }
        precondition(!allowed(.blank, display, arrival) && !allowed(.stopped, display, arrival))
        for value: Any? in [nil, 0, -1, "0"] {
            precondition(Sight.presentation(.complete, displayTime: value, sample: display, at: arrival) == nil)
        }
        func early(_ at: Double) -> Frame {
            Sight.received(.complete, image: img, region: region, number: 42, displayTime: after,
                           at: at, previous: nil, observedAt: arrival)!
        }
        precondition(!early(time - 1).ms.isFinite)
        let shown = early(time + 1)
        precondition(shown.ms == time && shown.evidenceMS == arrival)
        precondition(!shown.fresh(since: arrival, at: time - 1))
        precondition(!shown.fresh(since: arrival + 1, at: time + 1))
        precondition(shown.fresh(since: arrival, at: time + 1))
        precondition(shown.confirmsChange(from: plan, after: arrival - 1, in: region))
        precondition(!shown.confirmsChange(from: plan, after: arrival + 1))
        let later = CMClockConvertHostTimeToSystemUnits(display + CMTime(value: 1, timescale: 10))
        let repeatImage = Sight.received(.idle, image: nil, region: region, number: 43, displayTime: later,
                                         at: time + 101, previous: shown, observedAt: time + 94)!
        precondition(repeatImage.fresh(since: time + 93, at: time + 101))
        precondition(!repeatImage.fresh(since: time + 95, at: time + 101))
        precondition(repeatImage.evidenceMS == arrival && repeatImage.ms == time)
        precondition(shown.reference.sameImage(repeatImage))
        var redated = repeatImage
        redated.observedMS = time
        precondition(!shown.reference.permits(redated), "An idle confirmation cannot replace the capture time of its image")
        precondition(!repeatImage.confirmsChange(from: plan, after: arrival + 1, in: region))
        var detector = ChangeDetector()
        precondition(!detector.settled(repeatImage, from: plan, since: arrival + 1, in: region, now: time + 101))
        print("Capture timestamp, stale, missing, idle and interrupted-state checks passed.")
    }
    static func checkMarks() {
        let size = CGRect(x: 0, y: 0, width: 390, height: 80)
        let a = CGPoint(x: 35, y: 40), b = CGPoint(x: 355, y: 40)
        func image(_ n: Int, _ t: Double, _ fraction: Double, _ idle: Double? = nil, _ offset: Int = 0,
                   mode: String = "") -> Frame {
            var storage: CVPixelBuffer?
            precondition(CVPixelBufferCreate(nil, 390, 80, kCVPixelFormatType_32BGRA, nil, &storage) == kCVReturnSuccess)
            let pixels = storage!
            precondition(CVPixelBufferLockBaseAddress(pixels, []) == kCVReturnSuccess)
            let row = CVPixelBufferGetBytesPerRow(pixels)
            let data = CVPixelBufferGetBaseAddress(pixels)!
            memset(data, 255, 80*row)
            if fraction > 0 {
                for y in (37+offset)..<(44+offset) {
                    memset(data + y*row + 35*4, 60, 4*(Int(fraction*320)+1))
                }
            }
            // Earlier ink at a checkpoint or endpoint, partial pixel
            // coverage on the same trajectory, and missing or noisy caps.
            if mode == "crossing" {
                for y in 0..<80 { memset(data + y*row + 108*4, 60, 10*4) }
            }
            let start = data + 40*row + 35*4
            if mode == "join" { memset(start, 30, 3) }
            if fraction > 0 {
                switch mode {
                case "thin":
                    memset(start, 231, 3)
                    if fraction == 1 { memset(start + 320*4, 231, 3) }
                case "wrong-color":
                    memset(start, 255, 3)
                    start.storeBytes(of: UInt8(193), as: UInt8.self)
                case "faint": memset(start, 251, 3)
                case "absent": memset(start, 255, 3)
                case "gap" where fraction == 0.25: memset(start + 73*4, 255, 8*4)
                // The tip reaches both holds, but a short strip between
                // them has no ink, loses it on release, or is only tinted.
                case "break" where fraction >= 0.5, "late-break" where fraction == 1, "soft" where fraction >= 0.5:
                    for y in 37..<44 { memset(data + y*row + 138*4, mode == "soft" ? 235 : 255, 8*4) }
                default: break
                }
            }
            CVPixelBufferUnlockBaseAddress(pixels, [])
            return Frame(buffer: pixels, rect: size, number: n, ms: t, confirmedMS: idle)
        }
        func verify(_ mode: String) throws -> Bool {
            let trace = try StrokeEvidence(image(1,995,0, mode: mode), from:a, to:b, inside:size, checkpoints:[0.25,0.75], now:1000)
            for (i,f) in [0.25,0.5,0.75,1.0].enumerated() {
                let sent = 1020 + Double(i)*80
                trace.dispatched(f, at:sent)
                let time = sent + (mode == "stale" && i == 3 ? 1 : 12)
                let ink = mode == "static" ? 0 : mode == "flash" ? 1 : f
                let done = i == 3 ? sent+5 : nil
                let delayed = i == 3 && mode.hasPrefix("lag")
                var sample = image(i+2, time, delayed ? 0.88 : ink, nil, mode == "nearby" ? 4 : 0, mode: mode)
                // A frame already received before release cannot prove completion,
                // even when its presentation and next idle confirmation are later.
                if mode == "early" && i == 3 { sample.observedMS = sent + 2 }
                _ = try trace.observe(sample, released:done, now:time+8)
                if trace.waiting && mode == "missing" { continue }
                var retained = sample
                if delayed && mode == "lag" || i == 3 && mode == "retracted" {
                    retained = image(i+3, time+35, delayed ? 1 : 0.88)
                    _ = try trace.observe(retained, released: done, now: time+38)
                }
                if mode == "swapped", i == 3 { retained = image(retained.number, retained.ms, 0) }
                retained.confirmedMS = retained.ms + (i == 3 ? 105 : 32)
                let ok = try trace.observe(retained, released:done, now:retained.freshnessMS)
                if trace.waiting { return false }
                if ok { return i == 3 }
            }
            return false
        }
        let empty = image(1, 995, 0), ink = image(2, 1020, 1)
        precondition(empty.retainsSurface(empty, area: size))
        precondition(ink.retainsSurface(empty, area: size, allowing: (a,b)))
        precondition(!ink.retainsSurface(empty, area: size))
        func retained(_ next: Frame, observed: Frame = ink) -> Bool {
            next.retainsStroke(from: empty, observed: observed, after: 1010, area: size, line: (a,b))
        }
        precondition(retained(ink) && retained(image(3, 1030, 1)))
        precondition(!retained(image(3, 1030, 0))) // erased between verification and next action
        precondition(!retained(image(3, 1030, 0.5)))
        precondition(!retained(image(3, 1030, 1, nil, 3)))
        precondition(!retained(image(3, 1030, 1), observed: image(2, 1010, 1)))
        precondition(!retained(image(3, 1030, 1), observed: image(2, 1020, 1, 1040)))
        precondition(!image(3,1030,1,nil,17).retainsSurface(empty, area: size, allowing: (a,b)))
        precondition(!empty.retainsSurface(ink, area: size))
        precondition(!ink.retainsSurface(empty, area: size.offsetBy(dx: 1, dy: 0)))
        // A single unrelated pixel changed at release. Never use it to approve a second line.
        let mutation = image(3, 1030, 1)
        precondition(CVPixelBufferLockBaseAddress(mutation.buffer, []) == kCVReturnSuccess)
        CVPixelBufferGetBaseAddress(mutation.buffer)!.storeBytes(of: UInt8(231), as: UInt8.self)
        CVPixelBufferUnlockBaseAddress(mutation.buffer, [])
        precondition(!mutation.retainsSurface(empty, area: size, allowing: (a,b)))
        precondition(!mutation.retainsSurface(ink, area: size))
        let pad = size.insetBy(dx: 6, dy: 6)
        precondition(mutation.retainsSurface(empty, area: pad, allowing: (a,b)))
        // A single mutation on either side of a block boundary, including
        // the short last block in a crop with an unaligned origin.
        let crop = CGRect(x: 3, y: 3, width: 385, height: 74)
        for x in [3, 66, 67, 68, 322, 323, 386, 387] {
            let shifted = image(3, 1030, 1)
            precondition(CVPixelBufferLockBaseAddress(shifted.buffer, []) == kCVReturnSuccess)
            let offset = 4 * x + 4 * CVPixelBufferGetBytesPerRow(shifted.buffer)
            CVPixelBufferGetBaseAddress(shifted.buffer)!.storeBytes(of: UInt8(200), toByteOffset: offset, as: UInt8.self)
            CVPixelBufferUnlockBaseAddress(shifted.buffer, [])
            precondition(!shifted.retainsSurface(empty, area: crop, allowing: (a,b)))
        }
        // Mixed-sign color deltas on an unaligned crop straddle full
        // blocks and the short tail. Alpha alone must never count.
        for delta in [0, 45, 46, 120, 121] {
            let first = image(1, 995, 0), next = image(2, 1020, 0)
            for (frame, amount) in [(first, 0), (next, delta)] {
                let buffer = frame.buffer
                precondition(CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess)
                let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
                let stride = CVPixelBufferGetBytesPerRow(buffer)
                for y in 5..<15 {
                    for x in 15..<388 where x < 25 || x >= 378 {
                        let i = y * stride + 4 * x
                        base[i] = UInt8(80 + amount / 3)
                        base[i+1] = UInt8(156 - amount / 3)
                        base[i+2] = UInt8(208 - (amount - 2 * (amount / 3)))
                        base[i+3] = frame.number == 1 ? 255 : 0
                    }
                }
                CVPixelBufferUnlockBaseAddress(buffer, [])
            }
            precondition(next.confirmsChange(from: first, after: 1000, in: crop, requireSpread: true) == (delta > 45))
        }
        let noise = image(4, 1040, 1)
        precondition(CVPixelBufferLockBaseAddress(noise.buffer, []) == kCVReturnSuccess)
        CVPixelBufferGetBaseAddress(noise.buffer)!.storeBytes(of: UInt8(253), as: UInt8.self)
        CVPixelBufferUnlockBaseAddress(noise.buffer, [])
        precondition(noise.retainsSurface(ink, area: size))
        let accepted = try! verify("ink")
        precondition(accepted)
        let lagged = try! verify("lag")
        precondition(lagged)
        for mode in ["thin", "join", "crossing", "soft"] {
            precondition((try? verify(mode)) == true, mode)
        }
        for mode in ["static", "stale", "early", "missing", "flash", "nearby", "lag-no-final", "retracted",
                     "wrong-color", "faint", "absent", "gap", "break", "late-break", "swapped"] {
            precondition((try? verify(mode)) != true, mode)
        }
    }

    static func checkSelection() {
        // One capture pixel of raster spill can surround real native
        // selection highlights. Reject a change beyond that margin.
        for scale: CGFloat in [0.5, 1, 2] {
            let window = CGRect(x: -41, y: 87, width: 112 * scale, height: 64 * scale)
            func sample(_ y: Int?, rows: Int = 1, number: Int = 2, shade: Int32 = 0) -> Frame {
                var storage: CVPixelBuffer?
                precondition(CVPixelBufferCreate(nil, 112, 64, kCVPixelFormatType_32BGRA, nil, &storage) == kCVReturnSuccess)
                let buffer = storage!
                precondition(CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess)
                let data = CVPixelBufferGetBaseAddress(buffer)!, stride = CVPixelBufferGetBytesPerRow(buffer)
                memset(data, 255, 64 * stride)
                if let y {
                    for j in y..<(y + rows) { memset(data + j * stride + 32 * 4, shade, 36 * 4) }
                }
                CVPixelBufferUnlockBaseAddress(buffer, [])
                return Frame(buffer: buffer, rect: window, number: number, ms: Double(number) * 10)
            }
            let top = CGRect(x: window.minX + 8 * scale, y: window.minY + 12 * scale,
                             width: 96 * scale, height: 18 * scale)
            let bottom = top.offsetBy(dx: 0, dy: top.height)
            let first = sample(nil, number: 1)
            let other = sample(18)
            precondition(!other.retainsSurface(first, area: window, moved: (top, top)))
            precondition(!other.retainsSurface(first, area: window, moved: (top, .zero)))
            precondition(!other.retainsSurface(first, area: window, allowing: (.zero, .zero), moved: (top, bottom)))
            precondition(!first.retainsSurface(first, area: window, moved: (top, bottom)))
            for y in [10, 11, 12, 47, 48, 49] {
                let allowed = sample(y).retainsSurface(first, area: window, moved: (top, bottom))
                precondition(allowed == (11...48).contains(y))
            }
            let start = sample(16, rows: 14, number: 1)
            let mid = sample(34, rows: 10, shade: 80), end = sample(34, rows: 10, number: 3)
            var evidence = SelectionEvidence()
            func moved(_ frame: Frame, at time: Double, idle: Double? = nil, sent: Double = 15) -> Bool? {
                var f = frame
                f.confirmedMS = idle
                return try? evidence.settled(f, from: start, since: sent, window: window,
                                             source: top, destination: bottom, now: time)
            }
            precondition(moved(start, at: 16) == false)
            precondition(moved(mid, at: 21) == false)
            precondition(moved(mid, at: 99) == false) // A stalled callback proves nothing.
            precondition(moved(end, at: 100) == false) // Same destination, still animating.
            precondition(moved(end, at: 101, idle: 59) == false)
            precondition(moved(end, at: 102, idle: 60) == true)
            precondition(moved(mid, at: 103) == nil) // Never adopt older content.
            evidence = SelectionEvidence()
            precondition(moved(end, at: 36) == false)
            precondition(moved(sample(34, rows: 10, number: 7), at: 76) == true)
            for frame in [sample(nil), sample(16, rows: 28), sample(16, rows: 14)] {
                evidence = SelectionEvidence()
                precondition(moved(frame, at: 91, idle: 90) == false) // Require both changes.
            }
            evidence = SelectionEvidence()
            precondition(moved(mid, at: 93, idle: 92, sent: 21) == false) // Pre-dispatch.
            evidence = SelectionEvidence()
            var early = mid
            early.observedMS = 13
            precondition(moved(early, at: 66, idle: 65) == false) // Received before input.
            precondition(moved(early, at: 94, idle: 92) == false)
            evidence = SelectionEvidence()
            precondition(moved(mid, at: 24) == false)
            precondition(moved(sample(8, number: 3), at: 31) == nil) // Immediate unrelated movement.
            evidence = SelectionEvidence()
            precondition(moved(end, at: 580) == nil)
        }
        let arrows = try! SelectionRoute.decode(#"["keys","right","down"]"#)
        precondition(arrows == [.right, .down])
        for bad in [#"["keys","cmd+up"]"#, #"["ask"]"#, #"["keys","left","return"]"#,
                    #"["left"]"#, #"["already"]"#, #"["keys","right","look"]"#, #"["keys",1]"#] {
            precondition((try? SelectionRoute.decode(bad)) == nil)
        }
        for (text, goal) in [("/arrows choose Next", "choose Next"),
                             ("Plan arrow keys, select row five", "select row five"),
                             ("Use the arrow keys to select Violet", "select Violet"),
                             ("Please,  use  arrow keys to select item C", "select item C"),
                             ("Plan arrow keys. Move up", "Move up")] {
            precondition((try? SelectionRoute.request(text)) == goal)
            precondition(Local.commands(text) == nil)
        }
        for text in ["type /arrows choose", "/arrows", "/arrows who is here?", "/arrows send it",
                     "/arrows do not move the selection", "show arrow keys", "press right",
                     "/arrows stop", "/arrows mute", "/arrows select password", "/arrows go\u{202e}here", "Plan arrow keys, which one?",
                     "/arrows move then do not move", "/arrows move\npress right"] {
            precondition((try? SelectionRoute.request(text)) == nil)
        }
        for prefix in ["/arrows", "Please,  plan arrow keys", "Use the  arrow keys to"] {
            for suffix in ["", ".txt", " use local processing", " select offline", " move on device",
                           " select a row then press return", " select while never moving", " keep this local",
                           " select an item without sharing", " select a private key"] {
                let value = prefix + suffix
                precondition(SelectionRoute.claims(value))
                precondition((try? SelectionRoute.request(value)) == nil)
            }
        }
        for expression in ["/arrows", "Plan arrow keys", "Use the arrow keys to"] {
            for prefix in ["Do not ", "Never ", "Please don’t ", "Please, no ", "Actually, don’t "] {
                let text = prefix + expression + " select a row"
                precondition(SelectionRoute.claims(text) && (try? SelectionRoute.request(text)) == nil)
            }
            for suffix in [" select nothing without review", " move, no changes", " move. Stop", " move but not yet"] {
                precondition((try? SelectionRoute.request(expression + suffix)) == nil)
            }
            precondition(!SelectionRoute.claims("type " + expression + " select a row"))
        }
        for scale: CGFloat in [0.5, 1, 1.25, 2] {
            var boxes = [CGRect]()
            for y in 0..<4 {
                for x in 0..<5 {
                    boxes.append(CGRect(x: CGFloat(x * 108) * scale - 841, y: CGFloat(y * 49) * scale + 12,
                                        width: 104 * scale, height: 42 * scale))
                }
            }
            let path = try! SelectionRoute.path(arrows, boxes: boxes, from: 0)
            precondition(path == [0, 1, 6])
            let right = CGPoint(x: boxes[4].midX, y: boxes[4].midY)
            let down = CGPoint(x: boxes[15].midX, y: boxes[15].midY)
            let diagonal = CGPoint(x: boxes[6].midX, y: boxes[6].midY)
            let horizontal = try! SelectionRoute.path(to: right, boxes: boxes, from: 0, limit: 4)
            let vertical = try! SelectionRoute.path(to: down, boxes: Array(boxes.reversed()), from: 19, limit: 3)
            precondition(horizontal.keys == [.right, .right, .right, .right] && horizontal.indices == [0, 1, 2, 3, 4])
            precondition(vertical.keys == [.down, .down, .down] && vertical.indices == [19, 14, 9, 4])
            let still = try! SelectionRoute.path(to: right, boxes: boxes, from: 4, limit: 1)
            precondition(still.keys.isEmpty && still.indices == [4])
            let edge = CGPoint(x: boxes[4].minX, y: boxes[4].midY)
            for (point, limit) in [(right, 3), (diagonal, 12), (edge, 12), (CGPoint(x: -5000, y: 5000), 12)] {
                precondition((try? SelectionRoute.path(to: point, boxes: boxes, from: 0, limit: limit)) == nil)
            }
            precondition((try? SelectionRoute.path(to: right, boxes: boxes + [boxes[4]], from: 0, limit: 12)) == nil)
            let negative = [boxes[0], CGRect(x: boxes[1].maxX, y: boxes[1].maxY, width: -boxes[1].width,
                                             height: -boxes[1].height)]
            precondition((try? SelectionRoute.path([.right], boxes: negative, from: 0)) == nil)
            precondition((try? SelectionRoute.path(to: CGPoint(x: boxes[1].midX, y: boxes[1].midY),
                                                  boxes: negative, from: 0, limit: 1)) == nil)
            for invalid: [SelectionRoute.Arrow] in [[], [.up], [.left], [.right, .left],
                                                      Array(repeating: .right, count: 13)] {
                precondition((try? SelectionRoute.path(invalid, boxes: boxes, from: 0)) == nil)
            }
            precondition((try? SelectionRoute.path(arrows, boxes: boxes + [boxes[1]], from: 0)) == nil)
            // AX order can differ from display order.
            for layout in [boxes, Array(boxes.reversed())] {
                for i in boxes.indices {
                    let origin = layout.firstIndex(of: boxes[i])!
                    let choices: [(SelectionRoute.Arrow, Int?)] = [
                        (.left, i % 5 == 0 ? nil : i - 1), (.right, i % 5 == 4 ? nil : i + 1),
                        (.up, i < 5 ? nil : i - 5), (.down, i >= 15 ? nil : i + 5),
                    ]
                    for (key, expected) in choices {
                        let visit = try? SelectionRoute.path([key], boxes: layout, from: origin)
                        guard let j = expected else { precondition(visit == nil); continue }
                        precondition(visit == [origin, layout.firstIndex(of: boxes[j])!])
                    }
                }
            }
            boxes.remove(at: 1)
            precondition((try? SelectionRoute.path(arrows, boxes: boxes, from: 0)) == nil)
        }
    }

    static func main() {
        checkSelection()
        print("Selection requests, proposals, 640 moves or edges, and off-path protection passed.")
        checkMarks()
        checkClock()
        checkStorage()
        if CommandLine.arguments.contains("--measure") { timeCopies() }
        let screen = CGRect(x: -880, y: 120, width: 480, height: 300)
        let window = screen.insetBy(dx: 40, dy: 25)
        let colors: [(String, UInt32)] = [
            ("blue", 0x0000ff), ("blue", 0x167cf6), ("purple", 0x8000ff),
            ("green", 0x00ff00), ("red", 0xe53935), ("orange", 0xf57c00), ("yellow", 0xffd600),
        ]
        var checks = 0
        var failed = 0
        func check(_ pass: Bool, _ label: String) {
            checks += 1
            if !pass { print("Failed \(label)"); failed += 1 }
        }
        // A real AX value encoding with no desktop query.
        var pos = window.origin, size = window.size
        let origin = AXValueCreate(.cgPoint, &pos)!, dimensions = AXValueCreate(.cgSize, &size)!
        let role = kAXButtonRole as NSString
        // Opaque identities only. No Accessibility reads or event posting.
        let host = AXUIElementCreateApplication(getpid())
        let otherHost = AXUIElementCreateApplication(pid_t.max)
        let focus: [AnyObject] = [host, role, NSNumber(value: true)]
        check(AX.SteeringField.keys == [kAXWindowAttribute, kAXRoleAttribute, kAXFocusedAttribute],
              "bulk focus check cannot request content")
        let metadata = AX.SteeringField(focus, window: host)
        check(metadata?.role == kAXButtonRole && metadata?.focused == true, "focused host metadata")
        check(AX.SteeringField(focus, window: otherHost) == nil, "different host")
        check(AX.SteeringField([host, role, NSNumber(value: false)], window: host)?.focused == false, "lost focus remains false")
        for partial: [AnyObject] in [[host, role], focus + [NSNull()], [origin, role, NSNumber(value: true)],
                                     [host, origin, NSNumber(value: true)], [host, role, NSNull()]] {
            check(AX.SteeringField(partial, window: host) == nil, "reject malformed focus metadata")
        }
        let leaf: [AnyObject] = [role, origin, dimensions, NSArray()]
        check(AX.Layout(leaf)?.rect == window && AX.Layout(leaf)?.role == kAXButtonRole,
              "decode grouped layout at a negative origin")
        check(AX.Layout.keys as? [String] == [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute],
              "no title or content in bulk layout read")
        for status in [AXError.noValue, .attributeUnsupported, .cannotComplete, .failure, .invalidUIElement] {
            var value = status
            let failure = AXValueCreate(.axError, &value)!
            let node = AX.Layout([role, origin, dimensions, failure])
            check((node?.children.isEmpty == true) == (status == .noValue || status == .attributeUnsupported),
                  "only missing child attributes describe a leaf")
            let missing = status == .noValue || status == .attributeUnsupported
            let failed = AX.Layout([role, failure, dimensions, NSArray()])
            check(failed?.rect == nil && (failed != nil) == missing, "failed geometry cannot count as a read")
            var timeout = AXError.cannotComplete
            check(AX.Layout([role, failure, AXValueCreate(.axError, &timeout)!, NSArray()]) == nil,
                  "absent geometry cannot conceal a timeout")
        }
        check(AX.Layout([role, origin, dimensions]) == nil && AX.Layout([role, origin, dimensions, role]) == nil,
              "malformed bulk replies need individual reads")
        check(AX.Layout([role, origin, dimensions, [role] as NSArray]) == nil,
              "do not enqueue non-elements in the Accessibility tree")
        check(AX.Layout([role, dimensions, origin, NSArray()]) == nil,
              "do not interpret size as position")
        let partial = [Target(name: "Destination", rect: window)]
        check((try? AX.completeLabels((partial, false))) == nil, "partial results cannot authorize a hit")
        check((try? AX.completeLabels(([], false))) == nil, "failed scan cannot authorize OCR fallback")
        check((try? AX.completeLabels((partial, true)))?.count == 1, "completed scan usable")
        check(!partial[0].isControl, "visual observations cannot arm a click")
        let buttonRole = NSAccessibility.Role.button
        let localized = buttonRole.description(with: .init(rawValue: kAXMinimizeButtonSubrole))!
        let standard = AX.WindowButton(subrole: kAXMinimizeButtonSubrole, description: localized)
        check(standard != nil, "recognized standard icon-only window button")
        let english = ["minimize", "minimise"].contains(standard?.name ?? "")
        let alternate = AX.WindowButton(subrole: kAXMinimizeButtonSubrole,
            description: english ? "minimise button" : localized)!
        check(AX.WindowButton(subrole: kAXMinimizeButtonSubrole, description: "") == nil &&
              AX.WindowButton(subrole: kAXMinimizeButtonSubrole, description: buttonRole.description(with: nil)!) == nil &&
              AX.WindowButton(subrole: "AXUnknownActionButton", description: "other") == nil &&
              AX.WindowButton(subrole: "AXButton", description: "untitled") == nil,
              "generic or unverified role cannot supply a command")
        for other in ["minimize button", "minimise button", "zoom", "go back", "files", "close all", "close\nbutton"] {
            check(AX.WindowButton(subrole: kAXCloseButtonSubrole, description: other) == nil,
                  "receiver description cannot relabel the window close button")
        }
        if english {
            check(alternate.accepts("minimize") && alternate.accepts("minimise") && !alternate.accepts("maximize"),
                  "only exact system action and its English spelling variant")
        }
        let chrome = Target(name: alternate.name, rect: window, windowButton: alternate)
        check((try? Target.choose([chrome], alternate.localized))?.rect == window &&
              (try? Target.choose([chrome], alternate.name))?.rect == window &&
              (try? Target.choose([chrome], "wrong")) == nil, "exact local and system role names only")
        let overlap = Target(name: alternate.name, rect: window)
        check((try? Target.choose([chrome, overlap], alternate.name)) == nil,
              "an overlapping ordinary label must not authorize an icon")
        let duplicate = Target(name: alternate.localized, rect: window.offsetBy(dx: 700, dy: 0))
        check((try? Target.choose([chrome, duplicate], alternate.localized)) == nil,
              "a localized icon name cannot override a duplicate")
        let other = Target(name: partial[0].name, rect: window.offsetBy(dx: window.width + 10, dy: 0))
        let clipped = Target(name: other.name, rect: window.offsetBy(dx: -1, dy: 0))
        check((try? Target.choose([other], other.name, within: window)) == nil, "background-only guidance")
        check((try? Target.choose([clipped], other.name, within: window)) == nil, "clipped guidance")
        check((try? Target.choose([other] + partial, other.name, within: window))?.rect == window,
              "a background duplicate must not hide the focused label")
        check((try? Target.choose([other] + partial, other.name)) == nil, "unscoped clicks remain ambiguous")
        check(Target.textRegion(screen, window: window, field: screen) == window,
              "visible text on a display with negative origin")
        check(Target.textRegion(screen, window: window, field: window.offsetBy(dx: 700, dy: 0)) == nil,
              "off-screen editor cannot supply text")
        for malformed in [CGRect(x: -670, y: 190, width: -8, height: 10),
                          CGRect(x: -670, y: 190, width: 10, height: -8), .zero, .infinite, .null] {
            check(!Target.validTextBounds(malformed)
                  && Target.textRegion(screen, window: window, field: malformed) == nil,
                  "invalid text geometry")
        }
        check((try? Target.phrase("🚀", in: "👩‍🚀 and 🚀", startingAt: 7)) == NSRange(location: 17, length: 2),
              "do not split a joined emoji")
        check((try? Target.phrase("blue", in: "blue_2 red_blue BLUE!", startingAt: 1)) == NSRange(location: 17, length: 4),
              "skip embedded identifier components")
        check((try? Target.phrase("café", in: "🚲 cafe\u{301} shop", startingAt: 15)) == NSRange(location: 18, length: 5),
              "visible offset and combining accents")
        check((try? Target.phrase("blue", in: "blueberry BLUE!", startingAt: 6)) == NSRange(location: 16, length: 4),
              "skip embedded word")
        check((try? Target.phrase("20", in: "120 201", startingAt: 0)) == nil, "skip partial numbers")
        check((try? Target.phrase("x", in: "x", startingAt: .max)) == nil, "invalid visible range")
        do {
            _ = try Target.phrase("token", in: "Token and TOKEN", startingAt: 2)
            check(false, "ambiguous phrase accepted")
        } catch { check(error is Problem, "ambiguous phrase refused") }
        for scale: CGFloat in [1, 0.75, 0.5] {
            func image(_ patches: [(CGRect, UInt32)], number: Int = 1) -> Frame {
                let w = Int(screen.width * scale), h = Int(screen.height * scale)
                var storage: CVPixelBuffer?
                let result = CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, nil, &storage)
                guard result == kCVReturnSuccess, let buffer = storage else { fatalError("Buffer creation") }
                precondition(CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess)
                defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
                let ptr = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt32.self)
                let row = CVPixelBufferGetBytesPerRow(buffer) / 4
                ptr.initialize(repeating: 0xfff4f4f4, count: row * h)
                for (box, rgb) in patches {
                    let x = Int((box.minX - screen.minX) * scale), y = Int((box.minY - screen.minY) * scale)
                    let width = Int(box.width * scale), height = Int(box.height * scale)
                    precondition(x >= 0 && y >= 0 && x + width <= w && y + height <= h)
                    for j in y..<(y + height) {
                        ptr.advanced(by: j * row + x).update(repeating: 0xff000000 | rgb, count: width)
                    }
                }
                return Frame(buffer: buffer, rect: screen, number: number, ms: 0)
            }
            let primary = CGRect(x: -756, y: 224, width: 40, height: 40)
            let other = CGRect(x: -580, y: 208, width: 16, height: 16)
            let outside = CGRect(x: -876, y: 160, width: 24, height: 24)
            // Tracking may reuse a relocation only on the same pixels.
            let originalAim = image([(primary, 0x167cf6)])
            let aim = originalAim.reference
            var idleAim = originalAim
            idleAim.confirmedMS = 75
            let swapped = image([(other, 0x167cf6)])
            let advanced = image([(other, 0x167cf6)], number: 2)
            check(aim.sameImage(idleAim) && aim.permitsTracking(idleAim, at: 76, maximumAge: 30),
                  "fresh idle tracking image")
            check(!aim.sameImage(swapped) && !aim.permitsTracking(swapped, at: 1, maximumAge: 30),
                  "replaced pixels under an unchanged counter")
            check(aim.permits(advanced) && !aim.sameImage(advanced) &&
                  !aim.permitsTracking(advanced, at: 1, maximumAge: 30), "new target needs its own scan")
            check(!aim.permitsTracking(idleAim, at: 74, maximumAge: 30) &&
                  !aim.permitsTracking(idleAim, at: 105, maximumAge: 30), "future or expired tracking confirmation")
            check(!idleAim.reference.sameImage(originalAim), "rolled back idle confirmation")
            var queued = idleAim
            queued.confirmedObservationMS = 60
            check(!aim.permitsTracking(queued, since: 65, at: 76, maximumAge: 30),
                  "queued confirmation cannot renew a withdrawn Stop")
            check(aim.permitsTracking(idleAim, since: 65, at: 76, maximumAge: 30),
                  "post-resume idle confirmation renews unchanged tracking pixels")
            for (color, rgb) in colors {
                let note = "\(color) \(rgb) at \(scale)x"
                let visible = image([(outside, rgb), (primary, rgb)])
                let point = visible.target(color: color, inside: window)
                check(point.map(primary.contains) == true, "visible \(note)")
                let small = image([(other, rgb)]).target(color: color, inside: window)
                check(small.map(other.contains) == true, "small \(note)")
                let moved = primary.offsetBy(dx: 101, dy: 31)
                let first = visible.swatch(color: color, inside: window)
                let same = image([(moved, rgb)]).swatch(color: color, inside: window)
                let changed = image([(other, rgb)]).swatch(color: color, inside: window)
                let cut = moved.insetBy(dx: 0, dy: 7)
                let cut2 = moved.insetBy(dx: 7, dy: 0)
                let different = image([(cut, rgb), (cut2, rgb)]).swatch(color: color, inside: window)
                if let first, let same, let changed, let different {
                    check(first.resembles(same), "same appearance \(note)")
                    // ScreenCaptureKit may include or drop a pixel from both
                    // antialiased edges. Use capture pixels at every scale.
                    let unit = CGFloat(1) / scale
                    let fringe = image([(moved.insetBy(dx: -unit, dy: -unit), rgb)])
                        .swatch(color: color, inside: window)
                    let larger = image([(moved.insetBy(dx: -2 * unit, dy: -2 * unit), rgb)])
                        .swatch(color: color, inside: window)
                    check(fringe.map(first.resembles) == true, "one pixel per edge \(note)")
                    check(larger.map(first.resembles) == false, "substantial size change \(note)")
                    check(!first.resembles(changed), "replacement size \(note)")
                    check(!first.resembles(different), "replacement outline \(note)")
                } else { check(false, "missing visual reference \(note)") }
                let duplicate = image([(primary, rgb), (other, rgb)])
                check(duplicate.target(color: color, inside: window) == nil, "duplicate \(note)")
                let covered = image([(primary, rgb), (primary.insetBy(dx: 14, dy: 14), 0xffffff)])
                check(covered.target(color: color, inside: window) == nil, "covered \(note)")
                for (wrong, _) in colors where wrong != color {
                    check(visible.target(color: wrong, inside: window) == nil, "color \(note) as \(wrong)")
                }
            }
            let light = image([(primary, 0x167cf6)]).swatch(color: "blue", inside: window)
            let dark = image([(primary, 0x0438aa)]).swatch(color: "blue", inside: window)
            if let light, let dark {
                check(!light.resembles(dark), "replacement blue \(scale)")
            } else { check(false, "missing blue references \(scale)") }
            let blank = image([])
            // A changing label elsewhere in the window must not count toward the requested sequence.
            let watch = WatchRequest("Watch for three changes in the upper right.")!
            let area = watch.area(in: window, visibleIn: screen)!
            let mark = CGRect(x: -516, y: 164, width: 32, height: 20)
            let status = CGRect(x: -676, y: 168, width: 48, height: 18)
            let first = image([(mark, 0x153555)])
            let label = image([(mark, 0x153555), (status, 0x263749)], number: 2)
            let value = image([(mark, 0xaaba54), (status, 0x263749)], number: 3)
            check(label.confirmsChange(from: first, after: 0), "visible distractor")
            check(!label.confirmsChange(from: first, after: 0, in: area), "off-region status change")
            check(value.confirmsChange(from: first, after: 0, in: area), "in-region update")
            check(!value.confirmsChange(from: first, after: 1, in: area), "stale scoped frame")
            func timed(_ source: Frame, _ n: Int, _ at: Double) -> Frame {
                Frame(buffer: source.buffer, rect: source.rect, number: n, ms: at)
            }
            // A moving panel can share the window with an independent control.
            let panel = CGRect(x: -880, y: 270, width: 480, height: 150)
            let stable = timed(blank, 1, 100)
            let video = timed(image([(CGRect(x: -870, y: 130, width: 460, height: 138), 0x222222)]), 2, 140)
            let tap = Step("click", "", [500, 500])
            let drag = Step("drag", "", [200, 500, 800, 500])
            func stalePanel(_ frame: Frame?, _ step: Step, first: Bool = true, at now: Double = 150,
                            scope: CGRect? = nil) -> Bool {
                stable.needsRefresh(for: step, checkInput: first, latest: frame, after: first ? nil : 110,
                                    now: now, coordinateArea: scope ?? panel)
            }
            check(stable.point(500, 500, in: panel) == CGPoint(x: -640, y: 345), "relative to approved area")
            check(stable.point(1000, 1000, in: panel) == CGPoint(x: -401, y: 419), "last point stays inside area")
            check(stable.needsRefresh(for: tap, checkInput: true, latest: video, now: 150), "full-frame default")
            for action in [tap, drag, Step("right", "", [0, 0]), Step("move", "", [1000, 1000])] {
                check(!stalePanel(video, action), "animation outside approved area")
                check(!stalePanel(video, action, first: false), "bounded path after earlier input")
            }
            let panelNoise = timed(image([(CGRect(x: -855, y: 375, width: 8, height: 8), 0xf4f4f5)]), 2, 140)
            let crossing = timed(image([(CGRect(x: -644, y: 341, width: 8, height: 8), 0xf4f4f5)]), 2, 140)
            check(stalePanel(panelNoise, tap), "even slight motion elsewhere in the panel blocks first input")
            check(!stalePanel(panelNoise, tap, first: false), "later input still checks its own target")
            check(stalePanel(crossing, tap, first: false) && stalePanel(crossing, drag, first: false),
                  "one-level difference over target or drag path")
            check(stalePanel(nil, tap) && stalePanel(video, tap, at: 661), "missing or stale panel sample")
            check(stalePanel(video, Step("key", "up")), "non-pointer action forbidden")
            check(stalePanel(video, Step("drag", "", [0, 0, 1001, 0])), "invalid endpoint")
            check(stalePanel(timed(video, 1, 100), tap), "swapped buffer at old serial")
            check(stalePanel(timed(video, 2, 109), tap, first: false), "stale follow-up")
            for bad in [CGRect.null, .zero, .infinite, panel.offsetBy(dx: -1, dy: 0),
                        CGRect(x: -600, y: 300, width: -1, height: 3)] {
                check(!stable.point(5, 5, in: bad).x.isFinite && stalePanel(video, tap, scope: bad),
                      "invalid area cannot fall back to display")
            }
            var detector = ChangeDetector()
            let one = timed(value, 2, 90)
            let two = timed(first, 3, 180)
            var late = ChangeDetector()
            var confirmed = one
            confirmed.confirmedMS = 900
            var unknown = timed(first, 1, -.infinity)
            unknown.confirmedMS = 40
            check(!unknown.fresh(since: 0, at: 41), "idle cannot date an unknown baseline")
            check(one.shareable(since: 80, latest: one, at: 100), "new planning frame")
            check(one.shareable(since: 80, latest: two, at: 200), "recent animation frame")
            check(one.shareable(since: 700, latest: confirmed, at: 902), "exact frame reconfirmed")
            check(!one.shareable(since: 100, latest: two, at: 200), "earlier focus epoch")
            check(!one.shareable(since: 0, latest: nil, at: 151), "stopped stream")
            check(!one.shareable(since: 0, latest: one, at: 89), "future source")
            check(!one.shareable(since: 0, latest: confirmed, at: 1490), "expired confirmation")
            check(!one.shareable(since: 0, latest: timed(first, 2, 90), at: 91), "reused frame number")
            let swappedFrame = timed(first, 2, 90)
            check(swappedFrame.changed(from: one) && swappedFrame.pixelChange(from: one) == nil,
                  "a reused frame number invalidates prior decisions without proving a change")
            check(!one.shareable(since: 0, latest: timed(first, 3, 700), at: 710), "unrelated fresh content")
            check(!one.shareable(since: 0, latest: timed(first, 1, 200), at: 210), "regressed counter")
            check(!one.shareable(since: 0, latest: timed(first, 3, 89), at: 105), "regressed clock")
            check(!unknown.shareable(since: 0, latest: confirmed, at: 902), "unknown original image")
            let shifted = Frame(buffer: one.buffer, rect: one.rect.offsetBy(dx: 1, dy: 0), number: 2, ms: 90)
            check(!one.shareable(since: 0, latest: shifted, at: 100), "changed display origin")
            check(!late.settled(one, from: unknown, since: 0, in: area, now: 135), "unknown baseline")
            check(!late.settled(one, from: first, since: 0, in: area, now: 900), "expired watch frame")
            check(!late.settled(confirmed, from: first, since: 100, in: area, now: 902), "pre-watch change")
            check(late.settled(confirmed, from: first, since: 0, in: area, now: 902), "confirmed current view")
            var idle = first
            idle.confirmedMS = 98
            check(!late.settled(one, from: idle, since: 0, in: area, now: 132), "out-of-order view")
            let three = timed(value, 4, 270)
            check(!detector.settled(one, from: first, since: 0, in: area, now: 101), "transition still settling")
            check(detector.settled(one, from: first, since: 0, in: area, now: 138), "first stable change")
            detector = ChangeDetector()
            check(detector.settled(two, from: one, since: 0, in: area, now: 225), "rapid second update")
            detector = ChangeDetector()
            check(detector.settled(three, from: two, since: 0, in: area, now: 315), "rapid third update")
            detector = ChangeDetector()
            check(!detector.settled(one, from: first, since: 0, in: area, now: 101), "brief transient")
            check(!detector.settled(timed(first, 3, 110), from: first, since: 0, in: area, now: 156), "reverted")
            check(!detector.settled(one, from: first, since: 91, in: area, now: 172), "stale change")
            check(!detector.settled(one, from: first, since: 0, in: area, now: 105), "tentative change")
            let outsideChange = timed(image([(mark, 0xaaba54)]), 3, 120)
            check(detector.settled(outsideChange, from: first, since: 0, in: area, now: 137), "ignore outside movement")
            let below = CGRect(x: mark.minX, y: mark.minY + 31, width: 30, height: 17)
            let distraction = image([(mark, 0x153555), (below, 0x213441)], number: 3)
            let changed = image([(mark, 0xaaba54), (below, 0x213441)], number: 4)
            var location = WatchAnchor()
            check(location.choose(timed(first, 2, 10).footprint(from: blank, in: area), readOnly: true) == .count, "first change")
            check(location.choose(distraction.footprint(from: first, in: area), readOnly: true) == .deferOther,
                  "different update within the same corner")
            check(location.choose(changed.footprint(from: distraction, in: area), readOnly: true) == .count,
                  "return to original location")
            let behind = image([(outside, 0x426129)], number: 2)
            check(!behind.confirmsChange(from: blank, after: 0, in: window), "outside focused window")
            let original = image([(primary, 0x167cf6)])
            let center = CGPoint(x: primary.midX, y: primary.midY)
            let unrelated = image([(primary, 0x167cf6), (other, 0x123456)], number: 2)
            let relocated = image([(other, 0x167cf6)], number: 2)
            let stream = UUID()
            let initial = Sight.CaptureIdentity(stream: stream, gaps: 1)
            let proposal = Sight.Snapshot(frame: timed(original, 12, 1_000), capture: initial)
            let later = timed(original, 13, 1_080)
            let restoredCapture = Sight.Snapshot(frame: later, capture: .init(stream: stream, gaps: 2))
            let reopened = Sight.Snapshot(frame: later, capture: .init(stream: UUID(), gaps: 1))
            let animated = Sight.Snapshot(frame: timed(unrelated, 13, 1_080), capture: initial)
            check(proposal.frame.shareable(since: 999, latest: later, at: 1_100)
                    && !proposal.frame.needsRefresh(for: Step("key", "right"), checkInput: true, latest: later),
                  "identical restored pixels remain eligible without the capture check")
            check(!restoredCapture.follows(proposal) && !reopened.follows(proposal), "gap or stream restart revokes a proposed action")
            check(animated.follows(proposal), "ordinary animation keeps capture continuity")
            let afterRecovery = Sight.Snapshot(frame: timed(original, 14, 1_110), capture: restoredCapture.capture)
            check(afterRecovery.follows(restoredCapture), "a fresh plan can bind a recovered capture")
            check(unrelated.confirmsChange(from: original, after: 0), "unrelated update detected")
            check(!unrelated.confirmsChange(from: original, after: 0, near: center), "unrelated update ignored at tap")
            check(relocated.confirmsChange(from: original, after: 0, near: center), "visible response near target")
            check(!relocated.confirmsChange(from: original, after: 1, near: center), "late delivery ignored")
            check(relocated.confirmsDeparture(from: original, after: 0, at: center, color: "blue"), "moved")
            for (name, bright, dim) in [("blue", 0x167cf6, 0x0d4f9d), ("orange", 0xff8e0a, 0x9c4a08)] as [(String, UInt32, UInt32)] {
                let start = image([(primary, bright)])
                let pulse = image([(primary, dim)], number: 2)
                check(pulse.confirmsChange(from: start, after: 0, near: center), "visible brightness change")
                check(!pulse.confirmsDeparture(from: start, after: 0, at: center, color: name), "still present")
                check(!relocated.confirmsDeparture(from: start, after: 1, at: center, color: name), "too early")
            }
            // A delayed planner may answer after a control moved. Keep
            // feedback responsive to unrelated motion around a stable cue.
            for mark in [Step("arrow", "", [800, 100, 300, 413]), Step("circle", "", [300, 413]),
                         Step("note", "annotation", [300, 413]), Step("box", "", [345, 490, 255, 335])] {
                for pending in [false, true] {
                    check(original.needsRefresh(for: mark, checkInput: pending, latest: relocated),
                          "target moved before drawing")
                    check(!original.needsRefresh(for: mark, checkInput: pending, latest: unrelated),
                          "unrelated animation interfered with a stable mark")
                    check(original.needsRefresh(for: mark, checkInput: pending, latest: nil),
                          "stream stopped before drawing")
                }
            }
            // A single provider response can contain multiple coordinate actions.
            // Keep the first screen-wide check. A later action still belongs to
            // the target and path from the image on which it was proposed.
            let gestures = ["click", "right", "double", "move"].map { Step($0, "", [300, 413]) }
                + [Step("drag", "", [300, 413, 710, 413])]
            let crossed = timed(image([(primary, 0x167cf6), (CGRect(x: -650, y: 234, width: 14, height: 24), 0x222222)]), 2, 140)
            for gesture in gestures {
                let moved = timed(relocated, 2, 140)
                let separate = timed(unrelated, 2, 140)
                func refresh(_ sample: Frame?, first: Bool = false) -> Bool {
                    original.needsRefresh(for: gesture, checkInput: first, latest: sample, after: first ? nil : 110, now: 150)
                }
                check(refresh(moved), "subsequent \(gesture.op) must not use a relocated target")
                check(refresh(nil), "subsequent \(gesture.op) without a live image")
                check(refresh(separate, first: true), "first \(gesture.op) requires complete unchanged view")
                check(refresh(crossed) == (gesture.op == "drag"), "only a planned path crosses the changed region")
                check(!refresh(timed(image([(primary, 0x167cf6), (outside, 0x123456)]),2, 140)),
                      "animation beyond the path should not require a new model request")
                var earlier = separate
                earlier.observedMS = 102
                check(refresh(earlier), "sample arrived before input")
                check(refresh(timed(unrelated, 2, 110)), "no observation after input")
                var heartbeat = original
                heartbeat.confirmedMS = 145
                check(!refresh(heartbeat), "idle heartbeat reconfirms the original target")
                let replaced = timed(unrelated, 1, 138)
                check(refresh(replaced), "different buffer under original frame number")
                check(original.needsRefresh(for: gesture, checkInput: false, latest: separate, after: 110, now: 665),
                      "expired follow-up")
                check(original.needsRefresh(for: gesture, checkInput: false, latest: separate, now: 150),
                      "missing previous dispatch")
            }
            check(!original.needsRefresh(for: Step("type", "abc"), checkInput: false, latest: relocated),
                  "target changes cannot break normal typing bursts")
            check(!original.needsRefresh(for: Step("hit", "Search"), checkInput: false, latest: relocated),
                  "named controls still resolve against the live screen")
            check(original.needsRefresh(for: Step("click"), checkInput: true, latest: unrelated),
                  "first input still requires the complete view")
            check(!original.needsRefresh(for: Step("say"), checkInput: true, latest: unrelated),
                  "answer independent of mark placement")
            // A verified local shortcut stays in the same complete window.
            let clock = CGRect(x: -458, y: 124, width: 18, height: 15)
            let tick = timed(image([(clock, 0x101010)]), 2, 2300)
            func reviewed(_ f: Frame, bounds: CGRect = window, field: CGRect = primary, at: Double = 2310) -> Bool {
                var check = Frame.Review(window: bounds, field: field, selection: nil)
                return check.check(f, against: blank, field: field, selection: nil, since: 10, now: at) == .ready
            }
            check(tick.changed(from: blank) && reviewed(tick), "menu-only change at \(scale)")
            check(reviewed(timed(image([(outside, 0x101010)]), 2, 2300)), "different window animated at \(scale)")
            check(!reviewed(tick, at: 3000) && !reviewed(timed(tick, 1, 2300)) && !reviewed(timed(tick, 2, 7)),
                  "expired or inconsistent review image")
            check(!reviewed(tick, bounds: screen.offsetBy(dx: 1, dy: 0)) && !reviewed(tick, bounds: other) &&
                  !reviewed(tick, field: .zero) && !reviewed(tick, bounds: screen), "invalid or changed recipient")
            check(reviewed(timed(image([]), 2, 2300), bounds: screen), "unchanged fullscreen recipient")
            let menu = CGRect(x: -490, y: 120, width: 48, height: 80)
            let selection = CGRect(x: -730, y: 175, width: 140, height: 24)
            let tiny = CGRect(x: -510, y: 180, width: 2, height: 2)
            for change in [menu, selection, other, tiny] {
                let update = timed(image([(clock, 0x101010), (change, 0x101010)]), 2, 2300)
                check(!reviewed(update), "changed or obstructed recipient at \(scale)")
            }
            let onePixel = timed(image([(tiny, 0x101010)]), 2, 2300)
            check(!onePixel.changed(from: blank) && !reviewed(onePixel), "tiny edit missed by desktop scan at \(scale)")
            // A complete window match is required even after an apparent
            // insertion-point blink. A changed pixel can never authorize a key.
            let range = NSRange(location: 7, length: 0)
            let movedRange = NSRange(location: 8, length: 0)
            let beam = CGRect(x: -744, y: 232, width: 2, height: 24)
            let flashing = timed(image([(beam, 0x181818)]), 2, 2300)
            let restored = timed(image([]), 3, 2460)
            let review = Frame.Review(window: window, field: primary, selection: range)
            func inspect(_ sample: Frame, from state: Frame.Review = review, live: CGRect = primary,
                         cursor: NSRange? = range, at now: Double = 2470) -> Frame.Review.Result {
                var copy = state
                return copy.check(sample, against: blank, field: live, selection: cursor, since: 10, now: now)
            }
            check(inspect(tick) == .ready && inspect(restored) == .ready, "stable review never waits")
            let differentAtApproval = timed(image([(selection, 0x181818)]), 2, 2300)
            check(inspect(differentAtApproval, at: 2310) == .reject && inspect(restored) == .ready,
                  "checking only at delivery would miss the changed window at approval")
            var pending = review
            check(pending.check(flashing, against: blank, field: primary, selection: range,
                                since: 10, now: 2310) == .wait, "transient insertion mark")
            check(inspect(flashing, from: pending) == .wait && inspect(restored, from: pending) == .ready,
                  "wait for all receiver pixels to return")
            if scale == 1 {
                // Different raster coverage at the two tips can leave the
                // insertion mark with a narrower opaque center at its ends.
                let core = CGRect(x: beam.minX, y: beam.minY, width: 1, height: beam.height)
                let edge = CGRect(x: core.maxX, y: core.minY + 1, width: 1, height: core.height - 2)
                for fringe: UInt32 in [0x848484, 0xf3f4f4] {
                    let rounded = timed(image([(core, 0x181818), (edge, fringe)]), 2, 2300)
                    let repeated = timed(image([(core, 0x181818), (edge, fringe)]), 3, 2400)
                    var roundedWait = review
                    check(roundedWait.check(rounded, against: blank, field: primary, selection: range,
                                            since: 10, now: 2310) == .wait &&
                          inspect(repeated, from: roundedWait) == .wait && inspect(restored, from: roundedWait) == .ready,
                          "a rasterized caret can wait, and only a matching window can authorize the key")
                }
                let top = CGRect(x: core.minX, y: core.minY, width: 1, height: 12)
                for bottom in [top.offsetBy(dx: 0, dy: 14), top.offsetBy(dx: 1, dy: 12)] {
                    let split = timed(image([(top, 0x181818), (bottom, 0x181818)]), 2, 2300)
                    check(inspect(split) == .reject, "the changed rows must share one continuous vertical column")
                }
                let faint = timed(image([(tiny, 0xf3f4f4)]), 2, 2300)
                check(inspect(faint) == .reject, "a low-contrast change cannot authorize a reviewed key")
            }
            check(inspect(restored, from: pending, at: 2871) == .reject, "bounded wait")
            check(inspect(restored, from: pending, live: primary.offsetBy(dx: 1, dy: 0)) == .reject &&
                  inspect(restored, from: pending, cursor: movedRange) == .reject &&
                  inspect(restored, from: pending, cursor: nil) == .reject, "field or selection changed")
            check(inspect(timed(restored, 2, 2300), from: pending) == .reject &&
                  inspect(timed(blank, 3, 2460), from: pending) == .reject &&
                  inspect(timed(restored, 3, 2308), from: pending) == .reject, "replayed buffers and stale evidence")
            for area in [tiny, other, primary, beam.offsetBy(dx: 8, dy: 0)] {
                let observed = timed(image([(area, 0x181818)]), 3, 2460)
                check(inspect(observed, from: pending) == .reject, "edit, toolbar or shifted mark during wait")
            }
            for area in [tiny, other, primary, beam.offsetBy(dx: 8, dy: 0)] {
                let observed = timed(image([(area, 0x181818), (beam, 0x181818)]), 2, 2300)
                check(inspect(observed) == .reject, "changes escape one narrow strip")
            }
            let noiseAfter = timed(image([(tiny, 0xf3f4f4)]), 3, 2460)
            check(inspect(noiseAfter, from: pending) == .reject, "exact equality upon recovery")
            let selected = NSRange(location: 7, length: 2)
            for cursor in [nil, selected] as [NSRange?] {
                let invalid = Frame.Review(window: window, field: primary, selection: cursor)
                check(inspect(flashing, from: invalid, cursor: cursor) == .reject, "requires a collapsed selection")
            }
            var recovery = pending
            check(recovery.check(restored, against: blank, field: primary, selection: range,
                                 since: 10, now: 2470) == .ready &&
                  inspect(timed(image([(beam, 0x181818)]), 4, 2480), from: recovery, at: 2490) == .reject,
                  "only one wait per reviewed command")
            let next = image([(primary, 0x123456)], number: 2)
            check(next.changed(from: blank, area: primary), "new content \(scale)")
            check(!next.changed(from: blank, area: other), "outside selected area \(scale)")
            check(!blank.changed(from: blank), "same frame \(scale)")
            let cue = image([(other, 0xc0c0c0)], number: 2)
            check(cue.changed(from: blank), "small muted indicator \(scale)")
            let caret = image([(CGRect(x: -510, y: 180, width: 2, height: 22), 0x111111)], number: 2)
            check(!caret.changed(from: blank), "blinking caret \(scale)")
            // A moved caret can have no detectable change even near the intended click.
            // Selection success requires an independent check of the editor's range.
            let priorCaret = image([(CGRect(x: -720, y: 180, width: 2, height: 22), 0x111111)])
            let target = CGRect(x: -558, y: 166, width: 96, height: 48)
            check(!caret.changed(from: priorCaret, area: target), "moved narrow caret \(scale)")
            let noise = image([(screen, 0xeeeeee)], number: 2)
            check(!noise.changed(from: blank), "minor contrast \(scale)")
        }
        print("Frame checks passed \(checks - failed)/\(checks)")
        if failed > 0 { exit(1) }
    }
}
