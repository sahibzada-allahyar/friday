import AppKit
import CoreImage
import ScreenCaptureKit
import Vision
import simd

/// Coalesce an animation into a single observation once the requested
/// pixels settle. Keep at most one candidate in addition to the reference.
/// A new frame elsewhere on the display must not restart this interval.
struct ChangeDetector {
    private var candidate: Frame?
    private var checked: Int?
    mutating func settled(_ next: Frame, from prior: Frame, since start: Double, in area: CGRect,
                          now: Double = clockMS()) -> Bool {
        guard prior.ms.isFinite, next.number > prior.number, next.rect == prior.rect,
              next.evidenceMS >= start, next.ms > prior.freshnessMS, next.fresh(since: start, at: now) else {
            candidate = nil
            checked = nil
            return false
        }
        if next.number != checked {
            checked = next.number
            if candidate.map({ next.changed(from: $0, area: area) }) != false {
                candidate = next.confirmsChange(from: prior, after: start, in: area) ? next : nil
            }
        }
        // One capture interval plus a short scheduling margin lets a change
        // settle without discarding the next distinct update for a fixed time.
        guard let candidate, now - candidate.ms >= 40 else { return false }
        return next.confirmsChange(from: prior, after: start, in: area)
    }
}

/// Global Quartz points. Each distinct frame owns its pixels. Idle callbacks reuse the last image.
struct Frame: @unchecked Sendable {
    let buffer: CVPixelBuffer
    let rect: CGRect
    let number: Int
    let ms: Double
    // Tracking can use the latest unchanged-display confirmation. A content
    // change must always use the original image presentation time above.
    var confirmedMS: Double? = nil
    var freshnessMS: Double { confirmedMS ?? ms }
    // A frame can arrive just before WindowServer presents it. The original
    // pixels cannot prove a response to input sent between those two events.
    var observedMS: Double? = nil
    var confirmedObservationMS: Double? = nil
    var evidenceMS: Double { min(ms, observedMS ?? ms) }
    var latestObservationMS: Double {
        guard let confirmedMS else { return evidenceMS }
        return min(confirmedMS, confirmedObservationMS ?? confirmedMS)
    }
    // An idle heartbeat confirms a known image remains visible. It cannot
    // date an unknown image or establish when a content change happened.
    func fresh(since start: Double, at now: Double) -> Bool {
        ms.isFinite && freshnessMS >= ms && latestObservationMS >= start &&
            (0...520).contains(now - freshnessMS)
    }
    /// Retain the coordinate space and frame identity across the request,
    /// without keeping a capture buffer alive while a response is pending.
    struct Reference {
        fileprivate let rect: CGRect
        fileprivate let width, height, number: Int
        fileprivate let ms, evidenceMS, freshnessMS: Double
        fileprivate let buffer: ObjectIdentifier

        func permits(_ next: Frame?) -> Bool {
            guard let next, rect == next.rect, width == CVPixelBufferGetWidth(next.buffer),
                  height == CVPixelBufferGetHeight(next.buffer), number <= next.number,
                  ms.isFinite, next.ms.isFinite, freshnessMS <= next.freshnessMS else { return false }
            if number == next.number {
                return ms == next.ms && evidenceMS == next.evidenceMS && buffer == ObjectIdentifier(next.buffer)
            }
            return next.ms >= freshnessMS
        }

        // An idle heartbeat can refresh the exact pixels already examined.
        // A new frame, even with the same color and bounds, needs a new scan.
        func sameImage(_ next: Frame) -> Bool {
            next.number == number && permits(next)
        }

        func permitsTracking(_ next: Frame?, since start: Double = -.infinity, at now: Double, maximumAge: Double) -> Bool {
            guard let next, sameImage(next), next.fresh(since: start, at: now) else { return false }
            return now - next.freshnessMS < maximumAge
        }
    }

    var reference: Reference {
        Reference(rect: rect, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
                  number: number, ms: ms, evidenceMS: evidenceMS, freshnessMS: freshnessMS,
                  buffer: ObjectIdentifier(buffer))
    }

    /// Newer content cannot refresh an expired image. An idle confirmation
    /// can only extend the lifetime of the exact frame it accompanied.
    func shareable(since start: Double, latest: Frame?, at now: Double) -> Bool {
        guard let latest, reference.permits(latest), latest.fresh(since: start, at: now) else { return false }
        return latest.number == number || fresh(since: start, at: now)
    }
    static let ci = CIContext(options: [.cacheIntermediates: false])
    func point(_ x: Int, _ y: Int, in area: CGRect? = nil) -> CGPoint {
        if let area {
            guard WorkArea.valid(rect), WorkArea.valid(area), rect.contains(area),
                  (0...1000).contains(x), (0...1000).contains(y) else {
                return CGPoint(x: CGFloat.nan, y: CGFloat.nan)
            }
        }
        let rect = area ?? self.rect
        return CGPoint(
            x: rect.minX + min(rect.width - 1, CGFloat(x) * rect.width / 1000),
            y: rect.minY + min(rect.height - 1, CGFloat(y) * rect.height / 1000))
    }
    func jpeg(_ width: Int = 1344) -> Data? {
        let image = CIImage(cvPixelBuffer: buffer)
        let scale = min(1, CGFloat(width) / image.extent.width)
        return Self.ci.jpegRepresentation(
            of: image.transformed(by: .init(scaleX: scale, y: scale)),
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.76])
    }
    // Ignore the blinking insertion caret and compression noise while detecting real changes.
    // A bounded scan avoids holding old screen surfaces in long observation loops.
    func changed(from prior: Frame, area: CGRect? = nil, threshold: Int = 22) -> Bool {
        // Unreadable or incompatible frames invalidate any stale decision.
        pixelChange(from: prior, area: area, threshold: threshold) ?? true
    }
    /// A thin transient difference in an editor may justify waiting once.
    /// Only an exact match of the entire recipient can end that wait.
    struct Review {
        enum Result { case ready, wait, reject }
        let window, field: CGRect
        let selection: NSRange?
        private(set) var waiting: (start: Double, strip: CGRect)?
        private(set) var last: Reference?
        private(set) var recovered = false

        // Only the first mismatch starts this budget. Check both before
        // another round of AX reads and after the round has completed.
        func withinBudget(at now: Double) -> Bool {
            guard let waiting else { return true }
            return (0...560).contains(now - waiting.start)
        }

        mutating func check(_ current: Frame, against prior: Frame, field live: CGRect, selection range: NSRange?,
                            since start: Double, now: Double) -> Result {
            guard !Task.isCancelled, field == live, selection == nil || selection == range,
                  prior.fresh(since: -.infinity, at: start), current.fresh(since: start, at: now),
                  Target.validTextBounds(window), Target.validTextBounds(field), window.contains(field),
                  last?.permits(current) != false else { return .reject }
            guard withinBudget(at: now) else { return .reject }
            let sx = current.rect.width / CGFloat(CVPixelBufferGetWidth(current.buffer))
            let sy = current.rect.height / CGFloat(CVPixelBufferGetHeight(current.buffer))
            var strip = CGRect.null
            var row: (y: Int, first: Int, last: Int)?
            var column: ClosedRange<Int>?
            let canWait = !recovered && selection?.length == 0 && selection?.location != NSNotFound
            guard current.compare(prior, area: window, exact: true, difference: { x, y in
                guard canWait else { return false }
                if let previous = row {
                    if y == previous.y {
                        guard x == previous.last + 1 else { return false }
                        row?.last = x
                    } else {
                        // A rounded beam can narrow at its tips, but each row
                        // must touch the same uninterrupted vertical core.
                        guard y == previous.y + 1 else { return false }
                        let first = max(column?.lowerBound ?? previous.first, previous.first)
                        let last = min(column?.upperBound ?? previous.last, previous.last)
                        guard first <= last else { return false }
                        column = first...last
                        row = (y, x, x)
                    }
                } else {
                    row = (y, x, x)
                }
                strip = strip.union(CGRect(x: x, y: y, width: 1, height: 1))
                return strip.width * sx <= 2 && strip.height * sy <= 96
            }) else { return .reject }
            guard let row else {
                if let waiting {
                    guard current.evidenceMS > waiting.start, current.number > prior.number,
                          current.buffer !== prior.buffer else { return .reject }
                    recovered = true
                }
                last = current.reference
                return .ready
            }
            let box = CGRect(x: current.rect.minX + strip.minX * sx, y: current.rect.minY + strip.minY * sy,
                             width: strip.width * sx, height: strip.height * sy)
            guard box.height >= 8, column?.overlaps(row.first...row.last) == true, field.contains(box),
                  waiting == nil || waiting?.strip == strip else { return .reject }
            if waiting == nil { waiting = (now, strip) }
            last = current.reference
            return .wait
        }
    }

    func retainsOCRLabel(_ box: CGRect, in latest: Frame, now: Double = clockMS()) -> Bool {
        guard !Task.isCancelled, Target.validTextBounds(box), rect.contains(box),
              latest.fresh(since: latestObservationMS, at: now) else { return false }
        let area = box.insetBy(dx: -3, dy: -3).intersection(rect)
        return latest.retainsSurface(self, area: area, exact: true)
    }

    /// A coordinate mark describes one image region. Moving pixels in
    /// that region invalidate it even without a focus change. An unrelated
    /// animation elsewhere can continue while the mark is being prepared.
    func retainsPointerTarget(for step: Step, in latest: Frame, coordinateArea: CGRect? = nil,
                              now: Double = clockMS()) -> Bool {
        if let coordinateArea {
            guard WorkArea.valid(coordinateArea), rect.contains(coordinateArea), WorkArea.permits(step),
                  latest.fresh(since: latestObservationMS, at: now) else { return false }
        }
        let n = step.nums
        guard step.positionedPointer, !Task.isCancelled else { return false }
        let positions = step.op == "scroll" ? n.dropLast() : n[...]
        guard positions.count == (step.op == "drag" ? 4 : 2),
              positions.allSatisfy({ (0...1000).contains($0) }) else { return false }
        let a = point(n[0], n[1], in: coordinateArea)
        let b = n.count == 4 ? point(n[2], n[3], in: coordinateArea) : a
        let target = CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
                            width: abs(a.x-b.x), height: abs(a.y-b.y))
            .insetBy(dx: -48, dy: -24).intersection(coordinateArea ?? rect)
        return target.contains(a) && target.contains(b) &&
            latest.retainsSurface(self, area: target, exact: coordinateArea != nil)
    }

    func needsRefresh(for step: Step, checkInput: Bool, latest: Frame?,
                      after dispatch: Double? = nil, now: Double = clockMS(), coordinateArea: CGRect? = nil) -> Bool {
        if let coordinateArea {
            guard WorkArea.valid(rect), WorkArea.valid(coordinateArea), rect.contains(coordinateArea),
                  WorkArea.permits(step), let latest, reference.permits(latest),
                  latest.fresh(since: latestObservationMS, at: now) else { return true }
        }
        if step.positionedPointer {
            // Later coordinates in one plan still refer to the original
            // image. A previous write may have moved the control or exposed
            // another item, even in the same focused document.
            guard let latest else { return true }
            if checkInput {
                if let coordinateArea {
                    guard latest.retainsSurface(self, area: coordinateArea, exact: true) else { return true }
                } else if latest.changed(from: self) { return true }
            } else {
                guard let dispatch, latest.latestObservationMS > dispatch,
                      latest.fresh(since: dispatch, at: now) else { return true }
            }
            return !retainsPointerTarget(for: step, in: latest, coordinateArea: coordinateArea, now: now)
        }
        let n = step.nums
        let area: CGRect
        switch step.op {
        case "arrow", "circle", "note":
            let i = step.op == "arrow" ? 2 : 0
            guard n.count == i + 2 else { return true }
            area = CGRect(origin: point(n[i], n[i+1]), size: .zero).insetBy(dx: -34, dy: -25)
        case "box":
            guard n.count == 4 else { return true }
            let a = point(n[0], n[1]), b = point(n[2], n[3])
            area = CGRect(x: a.x, y: a.y, width: b.x-a.x, height: b.y-a.y).standardized.insetBy(dx: -1, dy: -1)
        default:
            return step.writes && checkInput && latest?.changed(from: self) != false
        }
        return latest?.changed(from: self, area: area) != false
    }

    // Only the frame checked by the stroke tracker may differ along the
    // proposed line. A later redraw must also preserve the verified ink.
    func retainsStroke(from approved: Frame, observed: Frame, after release: Double,
                       area: CGRect, line: (CGPoint, CGPoint)) -> Bool {
        observed.evidenceMS > release &&
            observed.retainsSurface(approved, area: area, allowing: line) &&
            retainsSurface(observed, area: area)
    }

    /// A batch approval covers only the original surface and the delivered
    /// stroke or selection change. Never adopt unrelated changes.
    func retainsSurface(_ prior: Frame, area: CGRect, allowing line: (CGPoint, CGPoint)? = nil,
                        moved: (CGRect, CGRect)? = nil, exact: Bool = false,
                        containedPixelsOnly: Bool = false) -> Bool {
        compare(prior, area: area, allowing: line, moved: moved, exact: exact,
                containedPixelsOnly: containedPixelsOnly)
    }

    private func compare(_ prior: Frame, area: CGRect, allowing line: (CGPoint, CGPoint)? = nil,
                         moved: (CGRect, CGRect)? = nil, exact: Bool = false,
                         containedPixelsOnly: Bool = false,
                         difference: ((Int, Int) -> Bool)? = nil) -> Bool {
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        guard prior.reference.permits(self), !area.isEmpty, rect.contains(area), w > 0, h > 0,
              CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferGetPixelFormatType(prior.buffer) == kCVPixelFormatType_32BGRA else { return false }
        if let (a,b) = moved {
            guard line == nil, !a.isEmpty, !b.isEmpty, area.contains(a), area.contains(b), !a.intersects(b)
            else { return false }
        }
        let crop = containedPixelsOnly ? enclosedPixels(in: area) : nil
        guard !containedPixelsOnly || crop != nil else { return false }
        if buffer === prior.buffer { return moved == nil && line == nil && number == prior.number && ms == prior.ms }
        guard number > prior.number, ms > prior.ms,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard CVPixelBufferLockBaseAddress(prior.buffer, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(prior.buffer, .readOnly) }
        guard let after = CVPixelBufferGetBaseAddress(buffer),
              let before = CVPixelBufferGetBaseAddress(prior.buffer) else { return false }
        let sx = CGFloat(w)/rect.width, sy = CGFloat(h)/rect.height
        // Native highlights can extend a single sample past their AX
        // edges. Match full pixel cells to limit this tolerance at any scale.
        func raster(_ box: CGRect) -> CGRect {
            let bounds = box.offsetBy(dx: -rect.minX, dy: -rect.minY)
            return bounds.applying(CGAffineTransform(scaleX: sx, y: sy)).insetBy(dx: -1, dy: -1)
        }
        let highlights = moved.map { (raster($0.0), raster($0.1)) }
        let x0 = crop.map { Int($0.minX) } ?? max(0, Int(floor((area.minX - rect.minX) * sx)))
        let x1 = crop.map { Int($0.maxX) } ?? min(w, Int(ceil((area.maxX - rect.minX) * sx)))
        let y0 = crop.map { Int($0.minY) } ?? max(0, Int(floor((area.minY - rect.minY) * sy)))
        let y1 = crop.map { Int($0.maxY) } ?? min(h, Int(ceil((area.maxY - rect.minY) * sy)))
        let row = CVPixelBufferGetBytesPerRow(buffer), old = CVPixelBufferGetBytesPerRow(prior.buffer)
        guard x1 > x0, y1 > y0, min(row, old) >= 4*w else { return false }
        for y in y0..<y1 {
            if Task.isCancelled { return false }
            let a = after + row*y, b = before + old*y
            if memcmp(a + 4*x0, b + 4*x0, 4*(x1-x0)) == 0 { continue }
            let (p,q) = line ?? (.zero,.zero)
            let dx = q.x-p.x, dy = q.y-p.y, length2 = dx*dx + dy*dy

            let v = rect.minY + (CGFloat(y)+0.5)/sy - p.y
            // A diagonal may touch every row but only change a few pixels
            // per row. Skip exact matches in blocks, never by subsampling.
            for start in stride(from: x0, to: x1, by: 64) {
                let end = min(start + 64, x1)
                if memcmp(a + 4*start, b + 4*start, 4*(end-start)) == 0 { continue }
                for x in start..<end {
                    if a.loadUnaligned(fromByteOffset: 4*x, as: UInt32.self) ==
                        b.loadUnaligned(fromByteOffset: 4*x, as: UInt32.self) { continue }
                    if let (from, to) = highlights {
                        let sample = CGRect(x: x, y: y, width: 1, height: 1)
                        if from.contains(sample) || to.contains(sample) { continue }
                    }
                    // Ignore small conversion noise and the unused alpha channel.
                    let i = 4*x
                    let diff = (0..<3).reduce(0) { d,k in
                        d + abs(Int(a.load(fromByteOffset: i+k, as: UInt8.self)) - Int(b.load(fromByteOffset: i+k, as: UInt8.self)))
                    }
                    if !exact && diff <= 12 { continue }
                    if let difference {
                        guard difference(x, y) else { return false }
                        continue
                    }
                    guard length2 > 0, length2.isFinite else { return false }
                    let u = rect.minX + (CGFloat(x)+0.5)/sx - p.x
                    let t = min(1, max(0, (u*dx + v*dy)/length2))
                    guard hypot(u-t*dx, v-t*dy) <= 12 else { return false }
                }
            }
        }
        return true
    }

    func confirmsChange(from prior: Frame, after time: Double, near point: CGPoint? = nil) -> Bool {
        guard ms.isFinite, evidenceMS >= time else { return false }
        let area = point.map { CGRect(x: $0.x - 10, y: $0.y - 10, width: 20, height: 20) }
        return pixelChange(from: prior, area: area, threshold: point == nil ? 22 : 4) == true
    }
    func enclosedPixels(in area: CGRect) -> CGRect? {
        let w = CGFloat(CVPixelBufferGetWidth(buffer)), h = CGFloat(CVPixelBufferGetHeight(buffer))
        guard !area.isEmpty, rect.contains(area), rect.width > 0, rect.height > 0, w > 0, h > 0 else { return nil }
        let sx = w / rect.width, sy = h / rect.height
        let left = ceil((area.minX - rect.minX) * sx), right = floor((area.maxX - rect.minX) * sx)
        let top = ceil((area.minY - rect.minY) * sy), bottom = floor((area.maxY - rect.minY) * sy)
        guard left >= 0, right <= w, top >= 0, bottom <= h, right > left, bottom > top else { return nil }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    func confirmsChange(from prior: Frame, after time: Double, in area: CGRect, requireSpread: Bool = false,
                        containedPixelsOnly: Bool = false) -> Bool {
        guard ms.isFinite, evidenceMS >= time, !area.isEmpty, rect.contains(area) else { return false }
        let scale = min(CGFloat(CVPixelBufferGetWidth(buffer)) / rect.width, CGFloat(CVPixelBufferGetHeight(buffer)) / rect.height)
        guard scale.isFinite, scale > 0 else { return false }
        let threshold = max(8, Int(22 * min(scale, 1)))
        return difference(from: prior, area: area == rect ? nil : area, threshold: threshold,
                          requireSpread: requireSpread, containedPixelsOnly: containedPixelsOnly)?.isNull == false
    }
    // Incompatible images invalidate a decision but cannot confirm that a
    // click or observed scene changed. Callers requiring evidence need true.
    func pixelChange(from prior: Frame, area: CGRect? = nil, threshold: Int = 22) -> Bool? {
        difference(from: prior, area: area, threshold: threshold).map { !$0.isNull }
    }

    /// Estimate the location of a settled change. Unlike a yes/no comparison,
    /// this makes one complete pass through the requested area.
    func footprint(from prior: Frame, in area: CGRect) -> CGRect? {
        guard let bounds = difference(from: prior, area: area, threshold: nil),
              !bounds.isEmpty else { return nil }
        return bounds
    }

    // Test 16 BGRA pixels with the same RGB threshold as the scalar path.
    // On little-endian Macs alpha occupies the high byte of each UInt32.
    // Subtract smaller from larger. The channel sum is at most 765.
    @inline(__always) private static func quietBlock(_ a: UnsafeRawPointer, _ b: UnsafeRawPointer) -> Bool {
        var high = SIMD4<UInt32>.zero
        for i in 0..<4 {
            let p = a.loadUnaligned(fromByteOffset: 16*i, as: SIMD16<UInt8>.self)
            let q = b.loadUnaligned(fromByteOffset: 16*i, as: SIMD16<UInt8>.self)
            let d = unsafeBitCast(simd_max(p, q) &- simd_min(p, q), to: SIMD4<UInt32>.self)
            let sum = (d & 255) &+ ((d &>> 8) & 255) &+ ((d &>> 16) & 255)
            high = simd_max(high, sum)
        }
        return simd_reduce_max(high) <= 45
    }

    // nil means incompatible, null means unchanged. A threshold enables early
    // exit. Without it, two small histograms suppress isolated changed pixels.
    private func difference(from prior: Frame, area: CGRect?, threshold: Int?, requireSpread: Bool = false,
                            containedPixelsOnly: Bool = false) -> CGRect? {
        guard !rect.isEmpty, prior.reference.permits(self) else { return nil }
        if prior.number == number { return .null }
        let w = CVPixelBufferGetWidth(buffer)
        let h = CVPixelBufferGetHeight(buffer)
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferGetPixelFormatType(prior.buffer) == kCVPixelFormatType_32BGRA else { return nil }
        let b = area.map { rect.intersection($0) } ?? rect
        if b.isEmpty { return nil }
        let x0, x1, y0, y1: Int
        if containedPixelsOnly {
            guard let crop = enclosedPixels(in: b) else { return nil }
            (x0, x1, y0, y1) = (Int(crop.minX), Int(crop.maxX), Int(crop.minY), Int(crop.maxY))
        } else {
            x0 = max(0, Int((b.minX - rect.minX) * CGFloat(w) / rect.width))
            x1 = min(w, Int((b.maxX - rect.minX) * CGFloat(w) / rect.width))
            y0 = max(0, Int((b.minY - rect.minY) * CGFloat(h) / rect.height))
            y1 = min(h, Int((b.maxY - rect.minY) * CGFloat(h) / rect.height))
        }
        guard x1 > x0, y1 > y0 else { return nil }
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard CVPixelBufferLockBaseAddress(prior.buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(prior.buffer, .readOnly) }
        guard let a = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self),
            let c = CVPixelBufferGetBaseAddress(prior.buffer)?.assumingMemoryBound(to: UInt8.self)
        else { return nil }
        let row = CVPixelBufferGetBytesPerRow(buffer)
        let old = CVPixelBufferGetBytesPerRow(prior.buffer)
        let sampleStep = area == nil ? 3 : 2
        let step = requireSpread ? 1 : sampleStep
        // Split only full-resolution rows. Preserve the original sampling
        // grid for the coarser change and footprint checks.
        let blockWidth = requireSpread ? 16 : w
        // A coarse count misses a small state indicator on a scaled display.
        // Require coherent contrast in both axes so a blinking caret or sparse
        // pixel noise cannot qualify by itself.
        let spanX = max(1, Int((6 * CGFloat(w) / rect.width).rounded()))
        let spanY = max(1, Int((6 * CGFloat(h) / rect.height).rounded()))
        @inline(__always) func delta(_ x: Int, _ y: Int) -> Int {
            let i = y * row + x * 4
            let j = y * old + x * 4
            return abs(Int(a[i]) - Int(c[j])) + abs(Int(a[i + 1]) - Int(c[j + 1]))
                + abs(Int(a[i + 2]) - Int(c[j + 2]))
        }
        let sx = CGFloat(w) / rect.width, sy = CGFloat(h) / rect.height
        let dx = max(1, Int(ceil(max(8, b.width / 48) * sx)))
        let dy = max(1, Int(ceil(max(8, b.height / 48) * sy)))
        var columns = [Int](repeating: 0, count: threshold == nil ? (x1 - x0) / dx + 1 : 0)
        var rows = [Int](repeating: 0, count: threshold == nil ? (y1 - y0) / dy + 1 : 0)
        var count = 0, firstX = x1, lastX = x0, firstY = y1
        for y in stride(from: y0, to: y1, by: step) {
            // Sample every pixel on changed rows for steering. A fixed
            // stride can miss one edge of a genuine move.
            if requireSpread, memcmp(a + y * row + 4 * x0, c + y * old + 4 * x0, 4 * (x1 - x0)) == 0 { continue }
            for start in stride(from: x0, to: x1, by: blockWidth) {
                let end = min(start + blockWidth, x1)
                if requireSpread, end - start == 16,
                   Self.quietBlock(a + y * row + 4*start, c + y * old + 4*start) { continue }
                for x in stride(from: start, to: end, by: step) {
                    let change = delta(x, y)
                    guard change > 45 else { continue }
                    // Keep the original sample grid for all count and block
                    // tests. Extra pixels can only verify the extent of a change.
                    let sampled = !requireSpread || ((x - x0) % sampleStep == 0 && (y - y0) % sampleStep == 0)
                    if let threshold, change > 120 {
                        if sampled { count += 1 }
                        // A single caret or divider can hit the count by
                        // itself. Steering also needs extent in both axes.
                        if requireSpread {
                            firstX = min(firstX, x)
                            lastX = max(lastX, x)
                            firstY = min(firstY, y)
                        }
                        if count >= threshold && (!requireSpread || lastX - firstX >= spanX && y - firstY >= spanY) { return b }
                    }
                    guard sampled else { continue }
                    let block = x + spanX < x1 && y + spanY < y1
                        && delta(x + spanX, y) > 45 && delta(x, y + spanY) > 45
                        && delta(x + spanX, y + spanY) > 45
                        && delta(x + spanX / 2, y + spanY / 2) > 45
                    if threshold != nil {
                        if block { return b }
                    } else if change > 120 || block {
                        columns[(x - x0) / dx] += block ? 4 : 1
                        rows[(y - y0) / dy] += block ? 4 : 1
                    }
                }
            }
        }
        guard threshold == nil, let left = columns.firstIndex(where: { $0 >= 4 }),
              let right = columns.lastIndex(where: { $0 >= 4 }),
              let top = rows.firstIndex(where: { $0 >= 4 }),
              let bottom = rows.lastIndex(where: { $0 >= 4 }) else { return .null }
        return CGRect(x: rect.minX + CGFloat(x0 + left * dx) / sx,
                      y: rect.minY + CGFloat(y0 + top * dy) / sy,
                      width: CGFloat((1 + right - left) * dx) / sx,
                      height: CGFloat((1 + bottom - top) * dy) / sy).intersection(b)
    }

    /// Accessibility can expose a native control beneath an opaque panel belonging
    /// to the same process. For a named text button check its *visible pixels* too.
    func displays(_ target: Target) -> Bool {
        let box = target.rect.insetBy(dx: -3, dy: -3).intersection(rect)
        guard !box.isNull, box.width >= 8, box.height >= 8 else { return false }
        let screen = CIImage(cvPixelBuffer: buffer)
        let sx = screen.extent.width / rect.width
        let sy = screen.extent.height / rect.height
        let area = CGRect(
            x: (box.minX - rect.minX) * sx, y: (rect.maxY - box.maxY) * sy, width: box.width * sx,
            height: box.height * sy
        ).integral
        let crop = screen.cropped(to: area).transformed(by: .init(translationX: -area.minX, y: -area.minY))
        let factor = min(3, 1024 / area.width)
        let image = crop.transformed(by: .init(scaleX: factor, y: factor))
        guard let cg = Self.ci.createCGImage(image, from: image.extent) else { return false }
        let q = VNRecognizeTextRequest()
        q.recognitionLevel = .fast
        q.usesLanguageCorrection = false
        func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let expected = key(target.name)
        guard !expected.isEmpty else { return false }
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        for level in [VNRequestTextRecognitionLevel.fast, .accurate] {
            q.recognitionLevel = level
            do { try handler.perform([q]) } catch { continue }
            let reads = q.results ?? []
            if reads.contains(where: { $0.topCandidates(3).contains(where: { key($0.string) == expected }) }) {
                return true
            }
            if reads.map({ key($0.topCandidates(1).first?.string ?? "") }).joined() == expected { return true }
        }
        return false
    }
    func labels(accurateIn area: CGRect? = nil) -> [Target] {
        let q = VNRecognizeTextRequest()
        q.usesLanguageCorrection = false
        let source: CGRect
        let handler: VNImageRequestHandler
        if let area {
            guard let pixels = enclosedPixels(in: area) else { return [] }
            let image = CIImage(cvPixelBuffer: buffer)
            let crop = CGRect(x: pixels.minX, y: image.extent.height - pixels.maxY,
                              width: pixels.width, height: pixels.height)
            guard let focused = Self.ci.createCGImage(image, from: crop) else { return [] }
            let sx = rect.width / image.extent.width, sy = rect.height / image.extent.height
            source = CGRect(x: rect.minX + pixels.minX * sx, y: rect.minY + pixels.minY * sy,
                            width: pixels.width * sx, height: pixels.height * sy)
            q.recognitionLevel = .accurate
            handler = VNImageRequestHandler(cgImage: focused, options: [:])
        } else {
            source = rect
            q.recognitionLevel = .fast
            handler = VNImageRequestHandler(cvPixelBuffer: buffer, options: [:])
        }
        try? handler.perform([q])
        return (q.results ?? []).compactMap { o in
            guard let s = o.topCandidates(1).first?.string else { return nil }
            let r = o.boundingBox
            return Target(
                name: s,
                rect: CGRect(
                    x: source.minX + r.minX * source.width, y: source.minY + (1 - r.maxY) * source.height,
                    width: r.width * source.width, height: r.height * source.height))
        }
    }
    private enum Hue: String {
        case blue, red, green, yellow, purple, orange

        @inline(__always) func matches(_ r: Int, _ g: Int, _ b: Int) -> Bool {
            let peak = max(r, g, b), range = peak - min(r, g, b)
            guard peak >= 125, range * 5 >= peak * 2 else { return false }
            // Hue in degrees. Leave ambiguous boundaries unassigned.
            let hue: Int
            if peak == r { hue = 60 * (g - b) / range }
            else if peak == g { hue = 120 + 60 * (b - r) / range }
            else { hue = 240 + 60 * (r - g) / range }
            switch self {
            case .blue: return (197...253).contains(hue)
            case .red: return (-20...16).contains(hue)
            case .green: return (84...162).contains(hue)
            case .yellow: return (46...72).contains(hue)
            case .purple: return (254...300).contains(hue) || hue <= -45
            case .orange: return (20...43).contains(hue)
            }
        }
    }

    /// A change in brightness alone can be an idle animation. Require the
    /// tracked color to leave the aim before following it to a new position.
    func confirmsDeparture(from prior: Frame, after time: Double, at point: CGPoint, color: String) -> Bool {
        guard let hue = Hue(rawValue: color), rect.contains(point),
            confirmsChange(from: prior, after: time, near: point),
            CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else {
            return false
        }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let x = Int((point.x - rect.minX) * CGFloat(w) / rect.width)
        let y = Int((point.y - rect.minY) * CGFloat(h) / rect.height)
        guard x > 0, x + 1 < w, y > 0, y + 1 < h else { return false }
        let row = CVPixelBufferGetBytesPerRow(buffer)
        for j in y-1...y+1 {
            for i in x-1...x+1 {
                let p = base.advanced(by: j * row + i * 4)
                if hue.matches(Int(p[2]), Int(p[1]), Int(p[0])) { return false }
            }
        }
        return true
    }

    struct Swatch: Sendable {
        let center: CGPoint
        let width, height: Int
        let red, green, blue: Int
        let diagonal: Double
        // Keep the first appearance as the reference. Never drift via a series
        // of small changes. Each of the two antialiased edges may shift
        // independently by one capture pixel as the object moves.
        func resembles(_ other: Self) -> Bool {
            abs(width - other.width) <= 2 && abs(height - other.height) <= 2
                && max(abs(red - other.red), abs(green - other.green), abs(blue - other.blue)) <= 32
                && abs(diagonal - other.diagonal) <= max(1.75, Double(min(width, height)) * 0.20)
        }
    }
    func target(color: String, inside bounds: CGRect) -> CGPoint? {
        swatch(color: color, inside: bounds)?.center
    }

    // Downsampled connected components. Require one compact, solid, separated color island.
    // No knowledge of grid positions, shape of the app, target coordinates, or future frames.
    func swatch(color: String, inside bounds: CGRect) -> Swatch? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let ptr = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else {
            return nil
        }
        let w = CVPixelBufferGetWidth(buffer)
        let h = CVPixelBufferGetHeight(buffer)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        let clip = rect.intersection(bounds)
        guard !clip.isNull else { return nil }
        let sx = rect.width / CGFloat(w)
        let sy = rect.height / CGFloat(h)
        let x0 = max(0, Int((clip.minX - rect.minX) / sx))
        let y0 = max(0, Int((clip.minY - rect.minY) / sy))
        let x1 = min(w, Int((clip.maxX - rect.minX) / sx))
        let y1 = min(h, Int((clip.maxY - rect.minY) / sy))
        // Sample approximately every three logical points across display scales.
        let stride = max(1, min(3, Int(3 / max(sx, sy))))
        let width = (x1 - x0) / stride
        let height = (y1 - y0) / stride
        guard width > 3, height > 3 else { return nil }
        var map = [UInt8](repeating: 0, count: width * height)
        guard let wanted = Hue(rawValue: color) else { return nil }
        for y in 0..<height {
            if y.isMultiple(of: 32) && Task.isCancelled { return nil }
            let p = ptr.advanced(by: (y0 + y * stride) * row + x0 * 4)
            for x in 0..<width {
                let i = x * stride * 4
                let b = Int(p[i])
                let g = Int(p[i + 1])
                let r = Int(p[i + 2])
                if wanted.matches(r, g, b) { map[y * width + x] = 1 }
            }
        }
        var candidate: Swatch?
        var nextCheck = 0
        for index in map.indices where map[index] == 1 {
            if index >= nextCheck {
                if Task.isCancelled { return nil }
                nextCheck = index + 4096
            }
            var q = [index]
            map[index] = 0
            var lo = width
            var hi = 0
            var top = height
            var bottom = 0
            var head = 0
            while head < q.count {
                if head > 0 && head.isMultiple(of: 4096) && Task.isCancelled { return nil }
                let k = q[head]
                head += 1
                let x = k % width
                let y = k / width
                lo = min(lo, x)
                hi = max(hi, x)
                top = min(top, y)
                bottom = max(bottom, y)
                if x > 0 && map[k - 1] > 0 {
                    map[k - 1] = 0
                    q.append(k - 1)
                }
                if x + 1 < width && map[k + 1] > 0 {
                    map[k + 1] = 0
                    q.append(k + 1)
                }
                if y > 0 && map[k - width] > 0 {
                    map[k - width] = 0
                    q.append(k - width)
                }
                if y + 1 < height && map[k + width] > 0 {
                    map[k + width] = 0
                    q.append(k + width)
                }
            }
            let dx = hi - lo + 1
            let dy = bottom - top + 1
            if min(dx, dy) >= 4 && max(dx, dy) * 10 <= min(dx, dy) * 14 && q.count * 10 >= dx * dy * 6
                && max(dx, dy) * stride < min(x1 - x0, y1 - y0) / 2
            {
                // Relative size alone does not disambiguate two eligible targets.
                guard candidate == nil else { return nil }
                let x = x0 + (lo + hi) * stride / 2
                let y = y0 + (top + bottom) * stride / 2
                // A compact island can still have a covered or empty center.
                for dy in -1...1 {
                    for dx in -1...1 {
                        let pixel = ptr.advanced(by: (y + dy) * row + (x + dx) * 4)
                        guard wanted.matches(Int(pixel[2]), Int(pixel[1]), Int(pixel[0])) else { return nil }
                    }
                }
                let center = CGPoint(x: rect.minX + (CGFloat(x) + 0.5) * sx,
                                     y: rect.minY + (CGFloat(y) + 0.5) * sy)
                let rgb = ptr.advanced(by: y * row + x * 4)
                // Refine the outline on the original pixels. A coarse component area
                // varies with the sample lattice on small circular markers.
                func matches(_ a: Int, _ b: Int) -> Bool {
                    let pixel = ptr.advanced(by: b * row + a * 4)
                    return wanted.matches(Int(pixel[2]), Int(pixel[1]), Int(pixel[0]))
                }
                var l = x, r = x, t = y, b = y
                while l > x0 && matches(l - 1, y) { l -= 1 }
                while r + 1 < x1 && matches(r + 1, y) { r += 1 }
                while t > y0 && matches(x, t - 1) { t -= 1 }
                while b + 1 < y1 && matches(x, b + 1) { b += 1 }
                // Average the four diagonal insets. Testing a single corner
                // pixel is unstable under subpixel translation of rounded edges.
                let limit = min(r - l, b - t) / 4
                func inset(_ a: Int, _ c: Int, _ da: Int, _ dc: Int) -> Int {
                    var n = 0
                    while n < limit && !matches(a + n * da, c + n * dc) { n += 1 }
                    return n
                }
                let corners = inset(l, t, 1, 1) + inset(r, t, -1, 1)
                    + inset(l, b, 1, -1) + inset(r, b, -1, -1)
                let diagonal = Double(r - l + b - t - corners) / 2
                candidate = Swatch(center: center, width: r - l, height: b - t,
                                   red: Int(rgb[2]), green: Int(rgb[1]), blue: Int(rgb[0]),
                                   diagonal: diagonal)
            }
        }
        return candidate
    }
}
/// An explicit drawing gesture needs a growing mark in the order of the
/// actual input. A change elsewhere, a flash or just the final image cannot
/// confirm the stroke. Keep a narrow pixel trace, never a capture surface.
final class StrokeEvidence {
    private struct Color {
        let b, g, r: Int
        func differs(_ other: Color) -> Bool {
            abs(other.b - b) + abs(other.g - g) + abs(other.r - r) > 72
        }

        // A thin, antialiased cap can cover only a fraction of a pixel.
        // Require a change above conversion noise in the direction of the ink.
        func blends(from base: Color, toward ink: Color) -> Bool {
            let x = r - base.r, y = g - base.g, z = b - base.b
            let a = ink.r - base.r, b = ink.g - base.g, c = ink.b - base.b
            guard abs(x) + abs(y) + abs(z) > 12, ink.differs(base) else { return false }
            let dot = x*a + y*b + z*c
            return dot > 0 && 100 * dot*dot >= 98 * (x*x + y*y + z*z) * (a*a + b*b + c*c)
        }
    }
    private let rect: CGRect
    private let width, height, count: Int
    private let samples: [(Int, Int)]
    private static let offsets: [Double] = [0, -12, 12, -10, 10, -8, 8, -6, 6, -4, 4, -2, 2]
    private var before = [Color]()
    private var sent = [(time: Double, progress: Double)]()
    private var number: Int, stamp: Double, fresh: Double
    private var identity: ObjectIdentifier
    private var checkpoints: [Double]
    private var heldAt: Double?, visibleAt: Double?, tip = 0
    var waiting: Bool { heldAt != nil }
    private var painted = 0, lastPartial = 0, advances = 0
    private var settled: Double?, previous = [Color]()
    // A dispatch and the receiving app's redraw can span two display samples.
    private static let presentMS = 2 * 1000.0 / 30
    private static let uncertain = Problem("Could not verify a stable stroke. Check the drawing before continuing.")

    init(_ frame: Frame, from a: CGPoint, to b: CGPoint, inside area: CGRect,
         checkpoints: [Double] = [.random(in: 0.17...0.38), .random(in: 0.55...0.78)],
         now: Double = clockMS()) throws {
        rect = frame.rect
        number = frame.number
        stamp = frame.ms
        identity = ObjectIdentifier(frame.buffer)
        fresh = frame.freshnessMS
        width = CVPixelBufferGetWidth(frame.buffer)
        height = CVPixelBufferGetHeight(frame.buffer)
        let scope = rect.intersection(area)
        guard !scope.isEmpty, scope.contains(a), scope.contains(b), frame.ms.isFinite, frame.ms <= fresh,
              fresh <= now, now - fresh <= 100 else { throw Self.uncertain }
        let sx = Double(width) / rect.width, sy = Double(height) / rect.height
        let dx = b.x - a.x, dy = b.y - a.y, distance = hypot(dx, dy)
        let pixels = hypot(dx*sx, dy*sy)
        guard pixels.isFinite, pixels >= 48 else { throw Self.uncertain }
        count = min(Int(pixels), 512)
        self.checkpoints = checkpoints
        var positions = [(Int, Int)]()
        for i in 0..<count {
            let t = Double(i) / Double(count - 1)
            // Cross sections distinguish centered marks from nearby motion.
            for offset in Self.offsets {
                let p = CGPoint(x: a.x + t*dx - offset*dy/distance, y: a.y + t*dy + offset*dx/distance)
                let x = Int((p.x - rect.minX) * sx), y = Int((p.y - rect.minY) * sy)
                guard scope.contains(p), (0..<width).contains(x), (0..<height).contains(y) else { throw Self.uncertain }
                positions.append((x, y))
            }
        }
        samples = positions
        before = try colors(frame)
    }

    private func colors(_ frame: Frame) throws -> [Color] {
        let buffer = frame.buffer
        guard frame.rect == rect, CVPixelBufferGetWidth(buffer) == width, CVPixelBufferGetHeight(buffer) == height,
              CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { throw Self.uncertain }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let data = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { throw Self.uncertain }
        let row = CVPixelBufferGetBytesPerRow(buffer)
        return samples.map { x, y in
            let i = y * row + 4 * x
            return Color(b: Int(data[i]), g: Int(data[i+1]), r: Int(data[i+2]))
        }
    }

    // Pause briefly at two unpredictable interior points. A concurrent animation
    // would also have to pause there and then grow in step with later input.
    func dispatched(_ progress: Double, at time: Double) {
        sent.append((time, progress))
        if let next = checkpoints.first, progress >= next, heldAt == nil { heldAt = time }
    }

    func observe(_ frame: Frame?, released: Double? = nil, now: Double = clockMS()) throws -> Bool {
        try Task.checkCancellation()
        guard let frame, frame.rect == rect, frame.number >= number, frame.ms.isFinite,
              frame.freshnessMS >= fresh, frame.ms <= frame.freshnessMS, frame.freshnessMS <= now,
              now - frame.freshnessMS <= 120 else { throw Self.uncertain }
        if frame.number != number {
            guard frame.ms > stamp, frame.ms >= fresh else { throw Self.uncertain }
            let current = try colors(frame)
            let pitch = Self.offsets.count
            var changed = 0, extent = 0, sides = 0, drift = 0
            for i in 0..<count {
                let j = pitch * i
                if current[j].differs(before[j]) { extent = i + 1; changed += 1 }
                var balance = 0
                for k in 1..<pitch where current[j+k].differs(before[j+k]) {
                    balance += k % 2 == 1 ? -1 : 1
                }
                if abs(balance) > 1 || current[j+1].differs(before[j+1]) || current[j+2].differs(before[j+2]) {
                    sides += 1
                }
                if i + 4 < painted, (j..<j+pitch).contains(where: { current[$0].differs(previous[$0]) }) {
                    drift += 1
                }
            }
            let latest = sent.last { $0.time <= frame.evidenceMS }?.progress ?? 0
            let due = sent.last { $0.time <= frame.evidenceMS - Self.presentMS }?.progress ?? 0
            let fraction = Double(extent) / Double(count)
            let slack = min(0.07, 0.015 + 6 / Double(count))
            guard sides <= count/32, drift <= count/32, extent - changed <= count/14,
                  extent + 2 >= painted, fraction <= latest + slack, fraction + slack >= due
            else { throw Self.uncertain }
            if fraction >= 0.06, fraction <= 0.94, extent - lastPartial >= count/10 {
                advances += 1
                lastPartial = extent
            }
            // The tip may enter earlier ink. Only bridge a short gap that
            // already matched the newly drawn part and still matches it.
            func crossesInk() -> Bool {
                guard (0...1).contains(latest) else { return false }
                let next = Int(ceil(latest * Double(count - 1))) + 1
                guard extent > 1, extent < next, next <= count, next - extent <= count/14 else { return false }
                let ink = current[(extent - 1) * pitch]
                return (extent..<next).allSatisfy {
                    !before[$0 * pitch].differs(ink) && !current[$0 * pitch].differs(ink)
                }
            }
            if waiting, let heldAt, frame.evidenceMS > heldAt, fraction + 0.018 >= latest || crossesInk() {
                if visibleAt == nil || tip != extent {
                    visibleAt = frame.ms
                    tip = extent
                }
            }
            painted = max(painted, extent)
            if let released, frame.evidenceMS > released {
                // A join can begin on existing ink. An unchanged endpoint
                // must already match the adjacent part of the new mark.
                func endpoint(_ i: Int, _ neighbor: Int) -> Bool {
                    let cap = current[pitch*i]
                    if cap.differs(before[pitch*i]) || !cap.differs(current[pitch*neighbor]) { return true }
                    let adjacent = pitch * (i == 0 ? 1 : count - 2)
                    guard current[adjacent].differs(before[adjacent]) else { return false }
                    return cap.blends(from: before[pitch*i], toward: current[adjacent])
                        || (before[pitch*i].differs(before[adjacent])
                            && cap.blends(from: before[adjacent], toward: current[adjacent]))
                }
                // The coverage percentage alone can hide a broken line.
                // Verify every interval with no strong center change
                // against the ink bordering it. Keep the outer caps on
                // their stricter, independent endpoint checks.
                func connected() -> Bool {
                    var i = 1
                    while i < count - 1 {
                        if current[i*pitch].differs(before[i*pitch]) { i += 1; continue }
                        let first = i
                        repeat { i += 1 } while i < count - 1 && !current[i*pitch].differs(before[i*pitch])
                        let inks = [first - 1, i].compactMap { n -> Color? in
                            let j = n * pitch
                            return current[j].differs(before[j]) ? current[j] : nil
                        }
                        for n in first..<i {
                            let j = n * pitch
                            // An earlier crossing may already match. A thin
                            // mark may only tint the sampled center pixel.
                            guard inks.contains(where: {
                                !current[j].differs($0) || current[j].blends(from: before[j], toward: $0)
                            }) else { return false }
                        }
                    }
                    return true
                }
                guard checkpoints.isEmpty, advances >= 2, sent.last?.progress == 1 else { throw Self.uncertain }
                let complete = changed * 100 >= count * 92
                    && endpoint(0, count/10) && endpoint(count-1, count-1-count/10) && connected()
                if complete && settled == nil { settled = frame.ms }
                // A late intermediate image is never evidence of completion.
                // Require a new complete image. Once seen, never accept retraction.
                if !complete && (settled != nil || frame.ms - released > Self.presentMS) {
                    throw Self.uncertain
                }
            }
            previous = current
            number = frame.number
            stamp = frame.ms
            identity = ObjectIdentifier(frame.buffer)
        } else if stamp != frame.ms || identity != ObjectIdentifier(frame.buffer) { throw Self.uncertain }
        fresh = frame.freshnessMS
        if let visibleAt, fresh - visibleAt >= 24 {
            checkpoints.removeFirst()
            heldAt = nil
            self.visibleAt = nil
        }
        // Idle confirmation can establish persistence only after an actual
        // post-release image. Never promote stale content to a new image.
        guard let settled else { return false }
        return fresh - settled >= 100
    }
}

/// Keep WindowServer surfaces inside the capture callback. Long-running
/// comparisons can retain pixels without occupying the stream's queue.
/// Access only from the serial capture queue, never from the UI.
final class CaptureFrames {
    private var pool: CVPixelBufferPool?
    private var width = 0, height = 0
    private let limit = [kCVPixelBufferPoolAllocationThresholdKey: 10] as CFDictionary

    func copy(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        let w = CVPixelBufferGetWidth(source), h = CVPixelBufferGetHeight(source)
        guard w > 0, h > 0, w <= 16_000_000 / h,
              CVPixelBufferGetPixelFormatType(source) == kCVPixelFormatType_32BGRA else { return nil }
        if pool == nil || width != w || height != h {
            let attributes: [CFString: Any] = [
                kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h,
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            ]
            var fresh: CVPixelBufferPool?
            guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &fresh) == kCVReturnSuccess
            else { return nil }
            pool = fresh
            width = w
            height = h
        }
        var result: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, limit, &result) == kCVReturnSuccess,
              let result, CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
        guard CVPixelBufferLockBaseAddress(result, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(result, []) }
        let a = CVPixelBufferGetBytesPerRow(source), b = CVPixelBufferGetBytesPerRow(result)
        guard let input = CVPixelBufferGetBaseAddress(source), let output = CVPixelBufferGetBaseAddress(result),
              a >= w * 4, b >= w * 4 else { return nil }
        for y in 0..<h { memcpy(output + y * b, input + y * a, w * 4) }
        CVBufferPropagateAttachments(source, result)
        return result
    }
}

final class Sight: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let captureQueue = DispatchQueue(label: "takeoff.frames", qos: .userInteractive)
    private var frames: CaptureFrames?
    private var stream: SCStream?
    private var captureID = UUID()
    private var observation = Observation()
    private var region = CGRect.zero
    private var counter = 0
    private var failure: String?
    var onFailure: (() -> Void)?
    var latest: Frame? { lock.withLock { observation.latest } }
    var error: String? { lock.withLock { failure } }
    struct Observation {
        private(set) var newest: Frame?
        private(set) var gaps = 0
        var latest: Frame? { newest?.ms.isFinite == true ? newest : nil }

        mutating func receive(_ next: Frame?) {
            // A drop and recovery can both happen between reader polls.
            if latest != nil && next?.ms.isFinite != true { gaps += 1 }
            newest = next
        }

        func uninterruptedFrame() throws -> Frame? {
            guard gaps == 0 else { throw CancellationError() }
            return latest
        }
    }
    func uninterruptedFrame() throws -> Frame? {
        try lock.withLock {
            guard failure == nil else { throw CancellationError() }
            return try observation.uninterruptedFrame()
        }
    }
    struct Snapshot {
        let frame: Frame
        let capture: CaptureIdentity

        func follows(_ previous: Self) -> Bool {
            capture == previous.capture && previous.frame.reference.permits(frame)
        }
    }
    struct CaptureIdentity: Equatable {
        let stream: UUID
        let gaps: Int
    }
    var snapshot: Snapshot? {
        lock.withLock {
            guard let frame = observation.latest, stream != nil, failure == nil else { return nil }
            return Snapshot(frame: frame, capture: CaptureIdentity(stream: captureID, gaps: observation.gaps))
        }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let notify = lock.withLock {
            guard self.stream === stream else { return false }
            failure = error.localizedDescription
            observation.receive(nil)
            self.stream = nil
            frames = nil
            return true
        }
        if notify { onFailure?() }
    }
    private static let interval = CMTime(value: 1, timescale: 30)

    // Trust an upcoming presentation only if its sample time corroborates
    // the host clock within one microsecond and it is at most one frame away.
    static func presentation(_ status: SCFrameStatus, displayTime: Any?, sample: CMTime, at arrival: Double) -> UInt64? {
        guard status == .complete || status == .started || status == .idle,
              let ticks = (displayTime as? NSNumber)?.uint64Value, ticks > 0, arrival.isFinite else { return nil }
        let time = CMClockMakeHostTimeFromSystemUnits(ticks).seconds * 1000
        guard time.isFinite, time > 0 else { return nil }
        if time > arrival {
            guard time - arrival <= interval.seconds * 1000,
                  sample.isNumeric, abs(sample.seconds * 1000 - time) <= 0.001 else { return nil }
        }
        return ticks
    }

    // The display timestamp belongs to the image. The callback may be
    // delivered after a later input event, especially on a busy machine.
    static func received(_ status: SCFrameStatus, image: CVPixelBuffer?, region: CGRect, number: Int,
                         displayTime: Any?, at now: Double, previous: Frame?, observedAt: Double? = nil) -> Frame? {
        let ticks = (displayTime as? NSNumber)?.uint64Value ?? 0
        let time = CMClockMakeHostTimeFromSystemUnits(ticks).seconds * 1000
        let observed = observedAt ?? now
        let known = time.isFinite && time > 0 && time <= now && observed.isFinite && observed <= now
        switch status {
        case .started, .complete:
            if known, let previous, time < previous.freshnessMS { return previous }
            guard let image else { return nil }
            // Unknown presentation time cannot establish post-input progress.
            return Frame(buffer: image, rect: region, number: number, ms: known ? time : -.infinity,
                         observedMS: observed)
        case .idle:
            // WindowServer confirms the previous pixels are still current.
            // No new frame number or changed-pixels notification.
            guard known, let prior = previous, time > prior.freshnessMS else { return previous }
            var confirmed = prior
            confirmed.confirmedMS = time
            confirmed.confirmedObservationMS = observed
            return confirmed
        default:
            // Blank, suspended and stopped streams have no trustworthy image.
            return nil
        }
    }
    func stream(
        _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType
    ) {
        let arrival = clockMS()
        guard type == .screen, sampleBuffer.isValid,
            let a = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
            let info = a.first, let raw = info[.status] as? Int, let status = SCFrameStatus(rawValue: raw)
        else { return }
        guard let frames = lock.withLock({ self.stream === stream ? self.frames : nil }) else { return }
        let changed = status == .complete || status == .started
        let captured = changed ? sampleBuffer.imageBuffer.flatMap(frames.copy) : nil
        let stamp = Self.presentation(status, displayTime: info[.displayTime],
                                      sample: CMSampleBufferGetPresentationTimeStamp(sampleBuffer), at: arrival)
        // Only the serial capture queue waits. Leave the previous image in
        // place until actual presentation. Stop and replacement never wait.
        if let stamp, stamp > mach_absolute_time() { _ = mach_wait_until(stamp) }
        lock.withLock {
            guard self.stream === stream, self.frames === frames else { return }
            if changed { counter += 1 }
            let next = Self.received(status, image: captured, region: region, number: counter,
                                     displayTime: stamp, at: clockMS(), previous: observation.newest, observedAt: arrival)
            observation.receive(next)
        }
    }
    func start(window: CGWindowID? = nil, owner: pid_t? = nil, display: CGDirectDisplayID = CGMainDisplayID()) async throws {
        guard CGPreflightScreenCaptureAccess() else {
            throw Problem("Allow Screen Recording in Privacy & Security.", setup: .screen)
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let filter: SCContentFilter
        let rect: CGRect
        if let id = window {
            guard let target = content.windows.first(where: { $0.windowID == id }),
                  owner == nil || target.owningApplication?.processID == owner else {
                throw Problem("The selected window is unavailable.")
            }
            filter = SCContentFilter(desktopIndependentWindow: target)
            rect = target.frame
        } else {
            guard let screen = content.displays.first(where: { $0.displayID == display }) else {
                throw Problem("Display disconnected.")
            }
            let own = content.applications.filter { $0.processID == getpid() }
            filter = SCContentFilter(display: screen, excludingApplications: own, exceptingWindows: [])
            filter.includeMenuBar = true
            rect = CGDisplayBounds(display)
        }
        let config = SCStreamConfiguration()
        let scale = min(1, 1920 / rect.width)
        config.width = Int(rect.width * scale)
        config.height = Int(rect.height * scale)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.minimumFrameInterval = Self.interval
        config.queueDepth = 4
        config.showsCursor = false
        config.capturesAudio = false
        if window != nil { config.includeChildWindows = false }
        config.ignoreShadowsSingleWindow = true
        config.ignoreShadowsDisplay = true
        let s = SCStream(filter: filter, configuration: config, delegate: self)
        try s.addStreamOutput(
            self, type: .screen,
            sampleHandlerQueue: captureQueue)
        try Task.checkCancellation()
        lock.withLock {
            region = rect
            failure = nil
            observation = Observation()
            captureID = UUID()
            frames = CaptureFrames()
            stream = s
        }
        try await s.startCapture()
        if Task.isCancelled {
            try? await s.stopCapture()
            throw CancellationError()
        }
    }
    func stop() {
        let old = lock.withLock {
            let s = stream
            stream = nil
            frames = nil
            observation.receive(nil)
            return s
        }
        if let old { Task { try? await old.stopCapture() } }
    }
}
struct Target: Sendable {
    let name: String
    let rect: CGRect
    var titledButton = false
    var formatMatch = false
    var isTab = false
    var isEditor = false
    var isStaticText = false
    // OCR and text ranges provide visual guidance only. A later "click it"
    // also requires a unique match from a complete control scan.
    var isControl = false
    // Only native labels can identify an item for semantic selection.
    var selectableRole: String?
    var windowButton: AX.WindowButton?

    static func tab(_ items: [Target], named name: String, side: Int?, window: CGRect) throws -> Target? {
        try choose(items.filter {
            guard $0.isTab, window.contains($0.center) else { return false }
            guard let side else { return true }
            return side < 0 ? $0.center.x < window.midX : $0.center.x > window.midX
        }, name)
    }
    var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }
    static func validTextBounds(_ rect: CGRect) -> Bool {
        // CGRect.contains standardizes a negative width or height.
        rect.size.width > 0 && rect.size.height > 0 && !rect.isInfinite &&
            rect.minX.isFinite && rect.minY.isFinite && rect.maxX.isFinite && rect.maxY.isFinite
    }
    static func textRegion(_ scope: CGRect, window: CGRect, field: CGRect) -> CGRect? {
        guard validTextBounds(scope), validTextBounds(window), validTextBounds(field) else { return nil }
        let region = scope.intersection(window).intersection(field)
        return region.isEmpty ? nil : region
    }
    // Editor range offsets are UTF-16, including when a match follows an emoji
    // or uses a different Unicode normalization from the request.
    static func phrase(_ name: String, in visible: String, startingAt base: Int) throws -> NSRange? {
        let needle = name.trim
        guard !needle.isEmpty, !needle.contains(where: { $0.isNewline }), base >= 0,
              visible.utf16.count <= 32768, base <= Int.max - visible.utf16.count else { return nil }
        func word(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }
        var start = visible.startIndex, found: NSRange?
        while let r = visible.range(of: needle, options: .caseInsensitive, range: start..<visible.endIndex) {
            try Task.checkCancellation()
            guard !r.isEmpty else { return nil }
            start = visible.index(after: r.lowerBound)
            if word(needle.first!), r.lowerBound > visible.startIndex, word(visible[visible.index(before: r.lowerBound)]) { continue }
            if word(needle.last!), r.upperBound < visible.endIndex, word(visible[r.upperBound]) { continue }
            guard found == nil else { throw Problem("That phrase appears more than once. Use a longer phrase.") }
            let local = NSRange(r, in: visible)
            found = NSRange(location: base + local.location, length: local.length)
        }
        return found
    }

    static func choose(_ items: [Target], _ name: String, within region: CGRect? = nil) throws -> Target? {
        let requested = name.canonical
        let matches = items.filter { item in
            if let region {
                guard validTextBounds(region), validTextBounds(item.rect), region.contains(item.rect) else { return false }
            }
            return item.name.canonical == requested || item.windowButton?.accepts(requested) == true
        }
        // A same-position label or another control isn't proof of a duplicate
        // observation of the window's action. Do not coalesce by geometry.
        if matches.count > 1, matches.contains(where: { $0.windowButton != nil }) {
            throw Problem("More than one “\(name)” is visible. Specify which one.")
        }
        let unique = matches.reduce(into: [Target]()) { acc, t in
            if !acc.contains(where: { $0.rect.contains(t.center) || t.rect.contains($0.center) }) {
                acc.append(t)
            }
        }
        guard unique.count <= 1 else { throw Problem("More than one “\(name)” is visible. Specify which one.") }
        return unique.first
    }
}
enum AX {
    /// A standard window button can have neither title nor description.
    /// Require the window's own control reference, a specific subrole and
    /// a meaningful spoken name. Never substitute generic role text.
    struct WindowButton: Equatable, Sendable {
        // Geometry and role can repeat in another document in the same app.
        struct Origin: Equatable, @unchecked Sendable {
            let window, element: AXUIElement
            static func == (lhs: Self, rhs: Self) -> Bool {
                CFEqual(lhs.window, rhs.window) && CFEqual(lhs.element, rhs.element)
            }
        }
        let subrole, name, localized: String
        let origin: Origin?
        static func supported(_ subrole: String?) -> Bool {
            guard let subrole else { return false }
            return [kAXCloseButtonSubrole, kAXMinimizeButtonSubrole, kAXZoomButtonSubrole,
                    kAXFullScreenButtonSubrole, kAXToolbarButtonSubrole].contains(subrole)
        }
        // The receiver's AXRoleDescription is not an independent source of commands.
        // Accept English -ise/-ize variants only when the whole remaining stem agrees.
        private static func spelling(_ name: String) -> String {
            name.hasSuffix("ise") ? String(name.dropLast(3)) + "ize" : name
        }
        init?(subrole: String, description: String, origin: Origin? = nil) {
            let role = NSAccessibility.Role.button
            guard Self.supported(subrole),
                  let generic = role.description(with: nil)?.canonical,
                  let standard = role.description(with: .init(rawValue: subrole))?.canonical,
                  !standard.isEmpty, standard != generic,
                  description.utf8.count < 100, !description.contains(where: \.isNewline)
            else { return nil }
            func short(_ label: String) -> String {
                let suffix = " " + generic
                return label.hasSuffix(suffix) ? String(label.dropLast(suffix.count)).trim : label
            }
            let spoken = short(description.canonical)
            guard !spoken.isEmpty, spoken != generic, spoken != "unknown",
                  Self.spelling(spoken) == Self.spelling(short(standard)) else { return nil }
            self.origin = origin
            self.subrole = subrole
            self.localized = spoken
            name = short(standard)
        }
        func accepts(_ request: String) -> Bool { Self.spelling(request) == Self.spelling(name) }
    }

    private static func windowButton(_ element: AXUIElement, in window: AXUIElement,
                                     read: (AXUIElement, String) -> CFTypeRef?) -> WindowButton? {
        guard let subrole = read(element, kAXSubroleAttribute) as? String, WindowButton.supported(subrole),
              let description = read(element, kAXRoleDescriptionAttribute) as? String,
              let child = read(window, subrole), CFGetTypeID(child) == AXUIElementGetTypeID(),
              CFEqual(child, element) else { return nil }
        return WindowButton(subrole: subrole, description: description,
                            origin: .init(window: window, element: element))
    }

    static func value(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }
    static func frame(_ el: AXUIElement) -> CGRect? {
        guard let a = value(el, kAXPositionAttribute), let b = value(el, kAXSizeAttribute) else { return nil }
        return bounds(a, b)
    }
    // Keep steering reads in their original order, grouping only attributes
    // of one element. Never retry a partial result or a timed-out read.
    private static func required(_ el: AXUIElement, _ names: [String]) -> [AnyObject]? {
        guard !Task.isCancelled else { return nil }
        var values: CFArray?
        let status = AXUIElementCopyMultipleAttributeValues(el, names as CFArray, [], &values)
        if status == .notImplemented {
            var fields = [AnyObject]()
            for name in names {
                guard !Task.isCancelled, let item = value(el, name) else { return nil }
                fields.append(item)
            }
            return fields
        }
        guard status == .success, let fields = values as? [AnyObject], fields.count == names.count else { return nil }
        return fields
    }

    struct SteeringField {
        static let keys = [kAXWindowAttribute, kAXRoleAttribute, kAXFocusedAttribute]
        let role: String
        let focused: Bool

        init?(_ parts: [AnyObject], window: AXUIElement) {
            guard parts.count == Self.keys.count, CFGetTypeID(parts[0]) == AXUIElementGetTypeID(),
                  CFEqual(parts[0], window), let role = parts[1] as? String, let focused = parts[2] as? Bool else { return nil }
            self.role = role
            self.focused = focused
        }
    }
    static func steeringField(_ field: AXUIElement, in window: AXUIElement) -> SteeringField? {
        required(field, SteeringField.keys).flatMap { SteeringField($0, window: window) }
    }
    static func steeringFrame(_ el: AXUIElement) -> CGRect? {
        guard let parts = required(el, [kAXPositionAttribute, kAXSizeAttribute]) else { return nil }
        return bounds(parts[0], parts[1])
    }
    private static func bounds(_ a: CFTypeRef, _ b: CFTypeRef) -> CGRect? {
        guard
            CFGetTypeID(a) == AXValueGetTypeID(), CFGetTypeID(b) == AXValueGetTypeID()
        else { return nil }
        var p = CGPoint.zero
        var s = CGSize.zero
        guard AXValueGetValue(a as! AXValue, .cgPoint, &p), AXValueGetValue(b as! AXValue, .cgSize, &s) else {
            return nil
        }
        return CGRect(origin: p, size: s)
    }
    static func focused(_ pid: pid_t) -> AXUIElement? {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.12)
        guard let el = value(root, kAXFocusedWindowAttribute), CFGetTypeID(el) == AXUIElementGetTypeID() else { return nil }
        return (el as! AXUIElement)
    }
    static func labels(_ pid: pid_t, rect: CGRect) -> [Target] {
        (try? controlLabels(pid, rect: rect)) ?? []
    }
    static func controlLabels(_ pid: pid_t, rect: CGRect) throws -> [Target] {
        try completeLabels(scan(pid, rect: rect, valuesOnly: false, format: nil))
    }
    static func completeLabels(_ result: (items: [Target], complete: Bool)) throws -> [Target] {
        guard result.complete else { throw Problem("Couldn’t check every control. Narrow the view or try again.") }
        return result.items
    }
    // Read-only guidance. Never use editor contents as a click target or
    // return the document text to the planner. Require a visible, stable hit.
    static func visiblePhrase(_ name: String, pid: pid_t, scope: CGRect) throws -> Target? {
        let focused = KeyboardTarget.read(pid)
        guard !focused.secure, let field = focused.field, let window = focused.window,
              value(field, kAXRoleAttribute) as? String == kAXTextAreaRole,
              let windowRect = frame(window), let fieldRect = frame(field),
              let region = Target.textRegion(scope, window: windowRect, field: fieldRect) else { return nil }
        func query(_ key: String, _ range: NSRange) -> AnyObject? {
            var r = CFRange(location: range.location, length: range.length)
            var raw: CFTypeRef?
            guard let arg = AXValueCreate(.cfRange, &r),
                  AXUIElementCopyParameterizedAttributeValue(field, key as CFString, arg, &raw) == .success else { return nil }
            return raw
        }
        func snapshot() throws -> (NSRange, CGRect)? {
            try Task.checkCancellation()
            var range = CFRange(), rect = CGRect.zero
            guard let raw = value(field, kAXVisibleCharacterRangeAttribute),
                  CFGetTypeID(raw) == AXValueGetTypeID(), AXValueGetValue(raw as! AXValue, .cfRange, &range),
                  (1...32768).contains(range.length), (0...(Int.max - range.length)).contains(range.location),
                  let text = query(kAXStringForRangeParameterizedAttribute, NSRange(location: range.location, length: range.length)) as? String,
                  text.utf16.count == range.length,
                  let match = try Target.phrase(name, in: text, startingAt: range.location),
                  let box = query(kAXBoundsForRangeParameterizedAttribute, match), CFGetTypeID(box) == AXValueGetTypeID(),
                  AXValueGetValue(box as! AXValue, .cgRect, &rect),
                  Target.validTextBounds(rect), region.contains(rect) else { return nil }
            return (match, rect)
        }
        guard let (match, rect) = try snapshot() else { return nil }
        let target = Target(name: name, rect: rect)
        guard let hit = element(at: target.center), CFEqual(field, hit),
              let (next, bounds) = try snapshot(), next == match, bounds == rect else {
            throw Problem("The visible text changed or is covered. Check the window.")
        }
        try focused.verifyEditor(KeyboardTarget.read(pid))
        return target
    }
    // Reading layout one attribute at a time can exhaust the scan deadline
    // before a late sibling is reached. Never bulk-read names or field values.
    struct Layout {
        let role: String
        let rect: CGRect?
        let children: [AXUIElement]

        static let names = [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute]
        static let keys = names as CFArray
        init?(_ fields: [AnyObject]) {
            guard fields.count == 4, let role = fields[0] as? String else { return nil }
            self.role = role
            func missing(_ item: AnyObject) -> Bool {
                var error = AXError.success
                return CFGetTypeID(item) == AXValueGetTypeID() &&
                    AXValueGetValue(item as! AXValue, .axError, &error) &&
                    (error == .attributeUnsupported || error == .noValue)
            }
            rect = AX.bounds(fields[1], fields[2])
            if rect == nil {
                // One missing bound must not mask a timeout in the other.
                for (value, type) in [(fields[1], AXValueType.cgPoint), (fields[2], .cgSize)] where !missing(value) {
                    guard CFGetTypeID(value) == AXValueGetTypeID(), AXValueGetType(value as! AXValue) == type else {
                        return nil
                    }
                }
            }
            if let list = fields[3] as? [AXUIElement] {
                // An NSArray can bridge to [AXUIElement] even with non-AX members.
                guard list.prefix(450).allSatisfy({ CFGetTypeID($0) == AXUIElementGetTypeID() }) else { return nil }
                children = list
            } else {
                guard missing(fields[3]) else { return nil }
                children = []
            }
        }
    }
    private static func layout(_ el: AXUIElement, grouped: inout Bool) -> Layout? {
        if grouped {
            var values: CFArray?
            let status = AXUIElementCopyMultipleAttributeValues(el, Layout.keys, [], &values)
            if status == .success, let fields = values as? [AnyObject], let node = Layout(fields) { return node }
            if status == .notImplemented { grouped = false }
        }
        // Preserve the error on each individual read so a failed child query
        // cannot look like a leaf.
        let fields: [AnyObject] = Layout.names.map { key in
            var raw: CFTypeRef?
            var status = AXUIElementCopyAttributeValue(el, key as CFString, &raw)
            if status == .success, let raw { return raw }
            return AXValueCreate(.axError, &status) ?? NSNull()
        }
        return Layout(fields)
    }
    private static func scan(_ pid: pid_t, rect: CGRect, valuesOnly: Bool,
                             format: WatchRequest.Format?) -> (items: [Target], complete: Bool) {
        guard let root = focused(pid) else { return ([], false) }
        let began = clockMS()
        var list = [Target]()
        var queue = [root]
        var truncated = false, grouped = true
        var i = 0
        func read(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
            var raw: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(el, name as CFString, &raw)
            if result == .success { return raw }
            if result != .noValue && result != .attributeUnsupported && result != .failure { truncated = true }
            return nil
        }
        while i < queue.count && i < 450 && clockMS() - began < 180 && !Task.isCancelled {
            let el = queue[i]
            i += 1
            guard let node = layout(el, grouped: &grouped) else { truncated = true; continue }
            let role = node.role
            // For a watch, match a control's own name. Never mistake its
            // changing value or a neighboring static caption for that name.
            if (!valuesOnly || isValueRole(role)), let r = node.rect,
               Target.validTextBounds(r), rect.intersects(r),
               (r.width < rect.width * 0.98 || (textRole(role) && rect.contains(r))) {
                var name = (read(el, kAXTitleAttribute) as? String) ?? ""
                let hasTitle = !name.isEmpty && role == kAXButtonRole
                if name.isEmpty { name = (read(el, kAXDescriptionAttribute) as? String) ?? "" }
                let button = !valuesOnly && name.isEmpty && role == kAXButtonRole
                    ? windowButton(el, in: root, read: read) : nil
                if let button { name = button.name }
                if !valuesOnly && name.isEmpty && role == kAXStaticTextRole {
                    name = (read(el, kAXValueAttribute) as? String) ?? ""
                }
                let matches = format.map { role == kAXStaticTextRole && accepts(el, $0) } ?? false
                if matches || (!name.isEmpty && name.count < 100) {
                    let tab = role == "AXTab" || (role == kAXRadioButtonRole &&
                        (read(el, kAXSubroleAttribute) as? String == "AXTabButton" ||
                         read(el, kAXRoleDescriptionAttribute) as? String == "tab"))
                    list.append(Target(name: name, rect: r, titledButton: hasTitle, formatMatch: matches,
                                       isTab: tab, isEditor: textRole(role), isStaticText: role == kAXStaticTextRole,
                                       selectableRole: selectableRole(role),
                                       windowButton: button))
                }
            }
            let slots = max(0, 450 - queue.count)
            if node.children.count > slots { truncated = true }
            queue.append(contentsOf: node.children.prefix(slots))
        }
        return (list, !truncated && i == queue.count && !Task.isCancelled && clockMS() - began < 180)
    }
    private static func isValueRole(_ role: String) -> Bool {
        [kAXStaticTextRole, kAXProgressIndicatorRole, kAXSliderRole, kAXCheckBoxRole,
         kAXPopUpButtonRole, kAXValueIndicatorRole].contains(role)
    }

    private static func accepts(_ element: AXUIElement, _ format: WatchRequest.Format) -> Bool {
        guard let text = value(element, kAXValueAttribute) as? String else { return false }
        return format.accepts(text)
    }

    struct ObservedValue: @unchecked Sendable {
        let target: PointerTarget
        let name: String
        let area: CGRect
        var bounds: CGRect { target.bounds }

        // A transient, per-process comparison. Never log or upload AX text.
        let reading: Int?

        func refreshed(in pid: pid_t) throws -> Self {
            // A duplicate may have appeared alongside the original control.
            guard let now = try AX.watchedValue(name, in: area, pid: pid),
                  target.matches(now.target), (reading == nil) == (now.reading == nil) else {
                throw Problem("The watched value moved, changed identity or lost its format. Observation stopped.")
            }
            return now
        }
    }

    static func watchedValue(_ name: String, in area: CGRect, pid: pid_t) throws -> ObservedValue? {
        let format = WatchRequest.Format(name)
        guard format != .unsupported else { throw Problem("Use a digit count from 1 to 32.") }
        let (values, complete) = scan(pid, rect: area, valuesOnly: true, format: format)
        let named = values.filter { $0.name.canonical == name.canonical }
        let candidates = named.isEmpty ? values.filter(\.formatMatch) : named
        guard candidates.count <= 1 else { throw Problem("Multiple values have that name or format. Specify a smaller area.") }
        guard let item = candidates.first else { return nil }
        guard complete else { throw Problem("Could not confirm a unique watched value.") }
        let target = try pointerTarget(at: item.center, pid: pid)
        guard area.contains(item.rect), target.bounds == item.rect, target.label == item.name,
              isValueRole(value(target.element, kAXRoleAttribute) as? String ?? "") else {
            throw Problem("The watched value is covered or outside the selected area.")
        }
        var reading: Int?
        if value(target.element, kAXRoleAttribute) as? String == kAXStaticTextRole {
            guard let text = value(target.element, kAXValueAttribute) as? String,
                  named.isEmpty ? (format?.accepts(text) == true) : true else {
                throw Problem("The watched value is no longer readable.")
            }
            reading = text.hashValue
        }
        return ObservedValue(target: target, name: name, area: area, reading: reading)
    }

    static func at(_ p: CGPoint) -> (pid_t, String) {
        let (pid, label, _) = inspect(p, checkEnabled: false)
        return (pid, label)
    }
    static func element(at p: CGPoint) -> AXUIElement? {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.08)
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(sys, Float(p.x), Float(p.y), &found) == .success else { return nil }
        return found
    }

    struct ScrollPane: @unchecked Sendable {
        let window, hit, area, bar, content: AXUIElement
        let viewport, document: CGRect
        let low, high, current: Double

        private var travel: Double { document.height - viewport.height }
        func destination(for pixels: Int) -> Double {
            min(high, max(low, current - Double(pixels) / travel * (high - low)))
        }

        // Read the actual content position too. A moving thumb alone can
        // report progress before the document has scrolled.
        func confirms(target: Double, value: Double, viewport visible: CGRect, document moved: CGRect) -> Bool {
            let requested = target - current
            let displacement = document.minY - moved.minY
            guard visible == viewport, moved.size == document.size, moved.minX == document.minX,
                  (value - current) * requested > 0, displacement * requested > 0 else { return false }
            let fraction = (target - low) / (high - low)
            return abs(value - target) / (high - low) * travel <= 1
                && abs(fraction * travel - (viewport.minY - moved.minY)) <= 2
        }

        func matches(_ other: Self) -> Bool {
            CFEqual(window, other.window) && CFEqual(hit, other.hit) && CFEqual(area, other.area)
                && CFEqual(bar, other.bar) && CFEqual(content, other.content)
                && viewport == other.viewport && document == other.document
                && low == other.low && high == other.high && current == other.current
        }
        func matchesReceiver(_ expected: KeyboardTarget, current: KeyboardTarget) -> Bool {
            expected.window.map { CFEqual($0, window) } == true && expected.permits(current)
        }
        func matchesPage(_ expected: WebDocument?, pid: pid_t) -> Bool {
            let body = WebDocument.scope(from: content, in: window, pid: pid)
            if let expected {
                return body.document == expected || WebDocument.read(from: area, in: window, pid: pid) == expected
            }
            return !body.inWeb
        }
    }

    static func scrollPane(at point: CGPoint, pid: pid_t) throws -> ScrollPane {
        let unavailable = Problem("Focus a visible scrollable pane. No scroll sent.")
        func owned(_ item: AXUIElement) -> Bool {
            var owner: pid_t = 0
            return AXUIElementGetPid(item, &owner) == .success && owner == pid
        }
        func child(_ item: AXUIElement, _ key: String) -> AXUIElement? {
            guard let v = value(item, key), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
            return (v as! AXUIElement)
        }
        guard let hit = element(at: point), owned(hit), let window = focused(pid),
            value(window, kAXModalAttribute) as? Bool != true else { throw unavailable }
        var node: AXUIElement? = hit
        for _ in 0..<12 {
            try Task.checkCancellation()
            guard let area = node, owned(area), let role = value(area, kAXRoleAttribute) as? String else { break }
            if role != kAXScrollAreaRole {
                node = child(area, kAXParentAttribute)
                continue
            }
            // The nearest pane owns the gesture, even at an endpoint. Never scroll its parent instead.
            var writable: DarwinBoolean = false
            guard let host = child(area, kAXWindowAttribute), CFEqual(host, window),
                let bounds = frame(area), bounds.contains(point), bounds.height > 0,
                let bar = child(area, kAXVerticalScrollBarAttribute), owned(bar),
                value(bar, kAXRoleAttribute) as? String == kAXScrollBarRole,
                value(bar, kAXEnabledAttribute) as? Bool == true,
                AXUIElementIsAttributeSettable(bar, kAXValueAttribute as CFString, &writable) == .success,
                writable.boolValue else { throw unavailable }
            guard let items = value(area, kAXContentsAttribute) as? [AXUIElement], items.count == 1,
                let content = items.first, owned(content), let doc = frame(content), doc.contains(point),
                doc.height.isFinite, doc.height > bounds.height else {
                throw Problem("Cannot measure this document. Scroll it manually.")
            }
            // AppKit's normalized NSScroller can omit both range attributes.
            func limit(_ key: String) throws -> Double? {
                var ref: CFTypeRef?
                let code = AXUIElementCopyAttributeValue(bar, key as CFString, &ref)
                if code == .attributeUnsupported || code == .noValue { return nil }
                guard code == .success, let n = ref as? Double, n.isFinite else { throw unavailable }
                return n
            }
            let minimum = try limit(kAXMinValueAttribute), maximum = try limit(kAXMaxValueAttribute)
            let low = minimum ?? 0, high = maximum ?? 1
            guard (minimum == nil) == (maximum == nil), high > low, (high - low).isFinite,
                let current = value(bar, kAXValueAttribute) as? Double, (low...high).contains(current),
                abs((current - low) / (high - low) * (doc.height - bounds.height) - (bounds.minY - doc.minY)) <= 2
            else { throw unavailable }
            return ScrollPane(window: window, hit: hit, area: area, bar: bar, content: content,
                              viewport: bounds, document: doc, low: low, high: high, current: current)
        }
        throw unavailable
    }

    /// Bind a reviewed point to the same element and its focused window
    /// across pointer travel. Two controls may display exactly the same text.
    struct PointerTarget: @unchecked Sendable {
        struct Title: Equatable {
            let element: AXUIElement
            let bounds: CGRect
            let label: String
            static func == (lhs: Self, rhs: Self) -> Bool {
                CFEqual(lhs.element, rhs.element) && lhs.bounds == rhs.bounds && lhs.label == rhs.label
            }
        }

        let element, window: AXUIElement
        let bounds: CGRect
        let windowBounds: CGRect?
        let label: String
        let role: String
        var subrole: String? = nil
        var windowButton: WindowButton?
        var title: Title?
        var textEntry: Bool { AX.textRole(role) }
        var center: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }
        func named(_ requested: String) -> Bool {
            !label.trim.isEmpty && label.trim.lowercased() == requested.trim.lowercased()
        }
        func matches(_ other: PointerTarget) -> Bool {
            CFEqual(element, other.element) && CFEqual(window, other.window)
                && role == other.role && subrole == other.subrole && bounds == other.bounds
                && windowBounds == other.windowBounds && label == other.label && windowButton == other.windowButton
                && title == other.title
        }
        func isTitle(of button: Self, named requested: String, at point: CGPoint) -> Bool {
            guard role == kAXStaticTextRole, button.role == kAXButtonRole,
                  button.subrole == nil, button.windowButton == nil,
                  named(requested), button.named(requested), !CFEqual(element, button.element),
                  CFEqual(window, button.window), let windowBounds, button.windowBounds == windowBounds,
                  Target.validTextBounds(bounds), Target.validTextBounds(button.bounds),
                  bounds.contains(point), button.bounds.contains(bounds), windowBounds.contains(button.bounds)
            else { return false }
            return true
        }
        func uniquelyRepresents(_ target: Target, among rows: [Target]) -> Bool {
            guard let title, target.isControl, target.titledButton, target.rect == bounds, named(target.name) else { return false }
            let candidates = rows.filter { $0.name.canonical == label.canonical }
            let buttons = candidates.filter { $0.titledButton && $0.rect == bounds && named($0.name) }
            let labels = candidates.filter { $0.isStaticText && $0.rect == title.bounds && named($0.name) }
            return buttons.count == 1 && labels.count <= 1 && candidates.count == buttons.count + labels.count
        }
        // The hit test can disambiguate an overlapping label for a
        // pointer. Editing needs a unique matching target of its own.
        func identifiesField(in labels: [Target], at point: CGPoint) -> Bool {
            guard textEntry, let windowBounds, !bounds.isEmpty,
                windowBounds.contains(bounds), bounds.contains(point) else { return false }
            let matching = labels.filter { named($0.name) }
            return matching.count == 1 && matching[0].isEditor && matching[0].rect == bounds
        }
        func canFocusNamedEditor(_ target: Target, named name: String, at point: CGPoint) -> Bool {
            guard let windowBounds, windowBounds.origin != .zero,
                  Target.validTextBounds(windowBounds), Target.validTextBounds(bounds) else { return false }
            return target.isControl && subrole != kAXSecureTextFieldSubrole && !CFEqual(element, window) &&
                named(name) && identifiesField(in: [target], at: point)
        }
        func hasNoPressAction() -> Bool {
            var actions: CFArray?
            return AXUIElementCopyActionNames(element, &actions) == .success &&
                (actions as? [String])?.contains(kAXPressAction) == false
        }
        // Coordinate clicks, OCR labels and ancestor containers cannot authorize
        // a selection. Keep the exact item bound across motion and the write.
        func identifiesItem(_ original: Target, in labels: [Target], at point: CGPoint) -> Bool {
            guard let windowBounds, windowBounds.origin != .zero, windowBounds.contains(bounds),
                  bounds.contains(point), bounds == original.rect, role == original.selectableRole,
                  AX.canSelect(role: role, name: label, label: original.name),
                  !Local.risk(label), !CFEqual(window, element) else { return false }
            let same = labels.filter { $0.name.canonical == label.canonical }
            return same.count == 1 && same[0].name == label && same[0].rect == bounds &&
                same[0].selectableRole == role
        }
        func acceptsSelection(_ selected: [AXUIElement], after: Bool) -> Bool {
            if after { return selected.count == 1 && CFEqual(selected[0], element) }
            return selected.isEmpty || (selected.count == 1 && !CFEqual(selected[0], element))
        }
        // When the container reports its selection, require the same outcome
        // there. Never turn a multi-selection into a single-item click.
        func checkContainer(after: Bool) -> Bool {
            guard let parent = AX.value(element, kAXParentAttribute),
                  CFGetTypeID(parent) == AXUIElementGetTypeID() else { return false }
            let keys = role == kAXRowRole ? [kAXSelectedRowsAttribute, kAXSelectedChildrenAttribute]
                                          : [kAXSelectedChildrenAttribute]
            for key in keys {
                var raw: CFTypeRef?
                let status = AXUIElementCopyAttributeValue(parent as! AXUIElement, key as CFString, &raw)
                if status == .attributeUnsupported { continue }
                guard status == .success, let items = raw as? [AXUIElement],
                      acceptsSelection(items, after: after) else { return false }
            }
            return true
        }
        func checkSelection(_ original: Target, at point: CGPoint, pid: pid_t) throws {
            let changed = Problem("The item changed or cannot be selected. No selection sent.")
            var writable = DarwinBoolean(false)
            var actions: CFArray?
            guard let windowBounds,
                  identifiesItem(original, in: try AX.controlLabels(pid, rect: windowBounds), at: point),
                  AXUIElementCopyActionNames(element, &actions) == .success,
                  let names = actions as? [String], !names.contains(kAXPressAction),
                  AX.value(element, kAXEnabledAttribute) as? Bool == true,
                  AX.value(element, kAXSelectedAttribute) as? Bool == false,
                  AXUIElementIsAttributeSettable(element, kAXSelectedAttribute as CFString, &writable) == .success,
                  writable.boolValue, checkContainer(after: false), matches(try AX.pointerTarget(at: point, pid: pid)) else { throw changed }
        }
        func requireDrawingArea() throws {
            var actions: CFArray?
            guard !CFEqual(element, window), !Local.risk(label), label.count <= 180,
                  let role = AX.value(element, kAXRoleAttribute) as? String,
                  [kAXGroupRole, kAXLayoutAreaRole].contains(role),
                  AXUIElementCopyActionNames(element, &actions) == .success,
                  let names = actions as? [String], names.allSatisfy({ $0 == kAXShowMenuAction }) else {
                throw Problem("Choose an unobstructed drawing surface with the drawing tool already active.")
            }
        }
        func pressable() -> Bool {
            // Never substitute an ancestor or infer an action from a title.
            if let windowButton {
                guard windowButton.origin != nil, windowButton.subrole == subrole,
                      AX.value(element, kAXEnabledAttribute) as? Bool == true else { return false }
            }
            var names: CFArray?
            return AXUIElementCopyActionNames(element, &names) == .success
                && (names as? [String])?.contains(kAXPressAction) == true
        }
    }

    static func pointerTarget(at p: CGPoint, pid: pid_t, namedButton: String? = nil) throws -> PointerTarget {
        var owner: pid_t = 0
        guard let element = element(at: p), AXUIElementGetPid(element, &owner) == .success,
            owner == pid, let bounds = frame(element), bounds.contains(p),
            let window = focused(pid)
        else { throw Problem("Target changed under the pointer.") }
        if !CFEqual(element, window) {
            guard let host = value(element, kAXWindowAttribute),
                CFGetTypeID(host) == AXUIElementGetTypeID(), CFEqual(host, window)
            else { throw Problem("Control is outside the focused window. No click sent.") }
        }
        guard value(element, kAXEnabledAttribute) as? Bool != false else {
            throw Problem("Disabled control. No click sent.")
        }
        guard value(window, kAXModalAttribute) as? Bool != true else {
            throw Problem("Dismiss the dialog before continuing.")
        }
        guard let role = value(element, kAXRoleAttribute) as? String else {
            throw Problem("The control type is unavailable.")
        }
        let label = controlName(element, role: role)
        let button = role == kAXButtonRole && label.isEmpty ? windowButton(element, in: window, read: value) : nil
        let hit = PointerTarget(element: element, window: window, bounds: bounds, windowBounds: frame(window),
                                label: label, role: role,
                                subrole: textRole(role) || role == kAXButtonRole ? value(element, kAXSubroleAttribute) as? String : nil,
                                windowButton: button)
        guard let namedButton, hit.role == kAXStaticTextRole, hit.named(namedButton) else { return hit }
        // Some apps hit-test a button's text instead of the button itself.
        // Promote only a direct matching label when the parent can press.
        var actions: CFArray?
        guard AXUIElementCopyActionNames(element, &actions) == .success,
              let names = actions as? [String], !names.contains(kAXPressAction),
              let rawParent = value(element, kAXParentAttribute), CFGetTypeID(rawParent) == AXUIElementGetTypeID()
        else { return hit }
        let parent = rawParent as! AXUIElement
        var subrole: CFTypeRef?
        guard AXUIElementGetPid(parent, &owner) == .success, owner == pid,
              AXUIElementSetMessagingTimeout(parent, 0.08) == .success,
              let host = value(parent, kAXWindowAttribute), CFGetTypeID(host) == AXUIElementGetTypeID(),
              CFEqual(host, window), !CFEqual(parent, window),
              value(parent, kAXRoleAttribute) as? String == kAXButtonRole,
              value(parent, kAXEnabledAttribute) as? Bool == true, let parentBounds = frame(parent)
        else { return hit }
        let status = AXUIElementCopyAttributeValue(parent, kAXSubroleAttribute as CFString, &subrole)
        guard status == .noValue || status == .attributeUnsupported else { return hit }
        let candidate = PointerTarget(element: parent, window: window, bounds: parentBounds, windowBounds: hit.windowBounds,
                                      label: controlName(parent, role: kAXButtonRole), role: kAXButtonRole,
                                      title: .init(element: element, bounds: bounds, label: label))
        return hit.isTitle(of: candidate, named: namedButton, at: p) && candidate.pressable() ? candidate : hit
    }

    static func controlName(_ element: AXUIElement, role: String? = nil) -> String {
        for key in [kAXTitleAttribute, kAXDescriptionAttribute] {
            if let name = value(element, key) as? String, !name.trim.isEmpty { return name }
        }
        if (role ?? (value(element, kAXRoleAttribute) as? String)) == kAXStaticTextRole {
            return value(element, kAXValueAttribute) as? String ?? ""
        }
        return ""
    }

    static func pressable(role: String, name: String, label: String, parent: Bool) -> Bool {
        guard [kAXButtonRole, kAXRadioButtonRole, "AXLink", "AXTab", kAXRowRole].contains(role),
              name == label else { return false }
        return (!parent && role == kAXButtonRole) || !name.trim.isEmpty
    }

    // Web sidebars can put anonymous layout groups between the text and a row.
    // Never cross a differently named control or press an anonymous container.
    static func wrapper(role: String, name: String, label: String) -> Bool {
        !label.trim.isEmpty && (role == kAXStaticTextRole && name == label ||
            role == kAXGroupRole && (name.isEmpty || name == label))
    }
    struct Activation {
        let element: AXUIElement
        let select: Bool

        func perform() -> AXError {
            if select { return AXUIElementSetAttributeValue(element, kAXSelectedAttribute as CFString, kCFBooleanTrue) }
            return AXUIElementPerformAction(element, kAXPressAction as CFString)
        }
    }

    private static func selectableRole(_ role: String) -> String? {
        [kAXRowRole, "AXTab"].contains(role) ? role : nil
    }

    static func canSelect(role: String, name: String, label: String) -> Bool {
        selectableRole(role) != nil && !label.trim.isEmpty && name == label
    }

    static func pressTarget(at p: CGPoint, pid: pid_t, label: String,
                            report: (String) -> Void) throws -> Activation? {
        var owner: pid_t = 0
        guard let hit = element(at: p), AXUIElementGetPid(hit, &owner) == .success,
              owner == pid, value(hit, kAXEnabledAttribute) as? Bool != false, controlName(hit) == label
        else { throw Problem("Control changed. No click sent.") }
        var target = hit
        for _ in 0..<6 {
            let role = value(target, kAXRoleAttribute) as? String ?? ""
            // Electron sometimes exposes the interactive label itself as the
            // only pressable element, with an anonymous group above it.
            if [kAXStaticTextRole, kAXGroupRole].contains(role), !label.trim.isEmpty, controlName(target) == label,
               frame(target)?.contains(p) == true {
                var actions: CFArray?
                if AXUIElementCopyActionNames(target, &actions) == .success,
                   (actions as? [String])?.contains(kAXPressAction) == true {
                    report(role == kAXGroupRole ? "pressable_group" : "pressable_text")
                    return Activation(element: target, select: false)
                }
            }
            guard wrapper(role: role, name: controlName(target), label: label),
                  let raw = value(target, kAXParentAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID()
            else { break }
            let parent = raw as! AXUIElement
            guard AXUIElementGetPid(parent, &owner) == .success, owner == pid,
                  value(parent, kAXEnabledAttribute) as? Bool != false, frame(parent)?.contains(p) == true
            else { throw Problem("The control moved or is unavailable. No click sent.") }
            target = parent
        }
        let targetRole = value(target, kAXRoleAttribute) as? String ?? ""
        guard pressable(role: targetRole, name: controlName(target), label: label, parent: !CFEqual(hit, target))
        else { report("no_matching_control"); return nil }
        var names: CFArray?
        guard AXUIElementCopyActionNames(target, &names) == .success,
              (names as? [String])?.contains(kAXPressAction) == true else {
            // A row may offer selection without an AXPress action. Only select
            // the named row under the point, never a generic enclosing list.
            var writable = DarwinBoolean(false)
            if canSelect(role: targetRole, name: controlName(target), label: label),
               frame(target)?.contains(p) == true,
               value(target, kAXSelectedAttribute) as? Bool == false,
               AXUIElementIsAttributeSettable(target, kAXSelectedAttribute as CFString, &writable) == .success,
               writable.boolValue {
                report("selectable_row")
                return Activation(element: target, select: true)
            }
            report("no_press_action")
            return nil
        }
        report(targetRole == kAXRowRole ? "row" : "control")
        return Activation(element: target, select: false)
    }

    static func inspect(_ p: CGPoint, checkEnabled: Bool = true) -> (pid_t, String, Bool) {
        guard let el = element(at: p) else { return (0, "", false) }
        var pid: pid_t = 0
        AXUIElementGetPid(el, &pid)
        let label = controlName(el)
        let enabled = !checkEnabled || (value(el, kAXEnabledAttribute) as? Bool) != false
        return (pid, label, enabled)
    }
    static func textRole(_ role: String) -> Bool { [kAXTextAreaRole, kAXTextFieldRole].contains(role) }
    static func textRole(_ field: AXUIElement) -> Bool {
        guard let role = value(field, kAXRoleAttribute) as? String else { return false }
        return textRole(role)
    }
    static func acceptsText(_ field: AXUIElement) -> Bool {
        guard textRole(field), value(field, kAXEnabledAttribute) as? Bool != false,
              value(field, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole else { return false }
        var writable: DarwinBoolean = false
        return [kAXValueAttribute, kAXSelectedTextAttribute].contains { key in
            AXUIElementIsAttributeSettable(field, key as CFString, &writable) == .success && writable.boolValue
        }
    }
    // A reusable AX object can change meaning while a speech result or review
    // is pending. Retain its label and role locally, never the editor contents.
    struct Editor: @unchecked Sendable {
        let keyboard: KeyboardTarget
        let role, label: String
        let named: PointerTarget?
        var writableSelection = false
        var subrole: String? = nil
        var descriptionFailed = false

        // Some native editors advertise AXDescription but return .failure
        // for it even when empty. Retain that exact result across reads.
        static func identityLabel(role: String, read: (String) -> (AXError, CFTypeRef?)) throws -> (String, Bool) {
            guard role != kAXStaticTextRole else { return ("", false) }
            for key in [kAXTitleAttribute, kAXDescriptionAttribute] {
                let (status, value) = read(key)
                if status == .noValue || status == .attributeUnsupported { continue }
                if key == kAXDescriptionAttribute, AX.textRole(role), status == .failure, value == nil {
                    return ("", true)
                }
                guard status == .success, let text = value as? String else {
                    throw Problem("Could not verify the editor label. No further keys sent.")
                }
                if !text.trim.isEmpty { return (text, false) }
            }
            return ("", false)
        }

        func matches(_ next: Self) -> Bool {
            guard keyboard.permits(next.keyboard), role == next.role, label == next.label,
                  descriptionFailed == next.descriptionFailed,
                  subrole == next.subrole, writableSelection == next.writableSelection else { return false }
            if let named, let hit = next.named { return named.matches(hit) }
            return named == nil && next.named == nil
        }
        func permits(_ payload: String) -> Bool {
            guard !keyboard.secure, keyboard.field != nil, subrole != kAXSecureTextFieldSubrole,
                  AX.textRole(role) || writableSelection else { return false }
            // Drive emits a newline or tab as its own key. In a single-line
            // control this can submit a form or leave the reviewed field.
            return role == kAXTextAreaRole || !payload.contains { $0.isNewline || $0 == "\t" }
        }

        static func read(_ keyboard: KeyboardTarget, named: PointerTarget?, pid: pid_t) throws -> Self {
            let changed = Problem("The editor changed or is unavailable. Stopped before sending more keys.")
            guard !keyboard.secure, let field = keyboard.field,
                  let role = AX.value(field, kAXRoleAttribute) as? String else { throw changed }
            let subrole = AX.value(field, kAXSubroleAttribute) as? String
            guard subrole != kAXSecureTextFieldSubrole else { throw changed }
            let native = AX.textRole(role)
            if native, !AX.acceptsText(field) { throw changed }
            if let named {
                guard let window = keyboard.window, CFEqual(window, named.window), CFEqual(field, named.element),
                      named.role == role, named.subrole == subrole, named.textEntry else { throw changed }
                let hit = try AX.pointerTarget(at: named.center, pid: pid)
                guard named.matches(hit) else { throw changed }
                return Self(keyboard: keyboard, role: role, label: hit.label, named: hit, subrole: subrole)
            }
            // A plain key can activate a shortcut on a button or web page.
            // Custom editors must expose a writable text selection. A writable
            // AXValue alone also describes sliders, checkboxes and other controls.
            var writable: DarwinBoolean = false
            guard native ||
                (AX.value(field, kAXEnabledAttribute) as? Bool != false
                    && AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &writable) == .success
                    && writable.boolValue) else {
                throw Problem("Focus an editable field before typing.")
            }
            // Never treat the value of a static text element as an input label.
            let (label, failed) = try identityLabel(role: role) { key in
                var value: CFTypeRef?
                let status = AXUIElementCopyAttributeValue(field, key as CFString, &value)
                return (status, value)
            }
            return Self(keyboard: keyboard, role: role, label: label, named: nil,
                        writableSelection: writable.boolValue, subrole: subrole, descriptionFailed: failed)
        }
    }
}
