import CoreGraphics
import CoreText
import Foundation

private extension Vector.Paint {
    var cg: CGColor {
        let rgb = UInt32(hex.dropFirst(), radix:16)!
        func channel(_ shift: UInt32) -> CGFloat { CGFloat((rgb >> shift) & 255) / 255 }
        return CGColor(srgbRed: channel(16), green: channel(8), blue: channel(0), alpha: 1)
    }
}

extension Vector {
    // Layout and hit testing must agree, including font substitution.
    private static func label(_ p: CGPoint, _ size: CGFloat, _ color: Paint, _ text: String) -> (CTLine, CGRect) {
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cg,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let w = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        let x = p.x - w/2, y = p.y + size/3
        let region = CGRect(x: x, y: y-ascent, width: w, height: ascent+descent)
        return (line, region)
    }

    private static let editableLineHeight: CGFloat = 1.15

    // An attached label has a real layout constraint. Resolve it once, so
    // drawing, selection and editable export use identical glyph metrics.
    static func fittedLabel(_ text: String, _ color: Paint, _ requested: CGFloat, in box: Box,
                            height: CGFloat, offset: CGFloat, check: Check) throws -> CGFloat {
        // Fit in row-local coordinates. Adding a fractional row height to
        // different page positions can otherwise change a borderline font size.
        let p = CGPoint.zero
        let row = CGRect(x: -box.r.width/2, y: -height/2, width: box.r.width, height: height)
        func fits(_ size: CGFloat) -> Bool {
            let (line, region) = label(p, size, color, text)
            func contains(_ r: CGRect) -> Bool {
                guard row.contains(r) else { return false }
                guard box.oval else { return true }
                // Upper and lower rows have less usable width in an ellipse.
                let x = 2 * max(abs(r.minX), abs(r.maxX)) / box.r.width
                let y = 2 * max(abs(offset + r.minY), abs(offset + r.maxY)) / box.r.height
                return hypot(x, y) <= 1
            }
            // Typographic bounds omit some accents and side bearings.
            // The editor also uses its own centered line box.
            let h = size * editableLineHeight
            guard region.width > 0, contains(region),
                  contains(CGRect(x: region.minX, y: p.y - h/2, width: region.width, height: h)) else { return false }
            let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            return ink.isEmpty || contains(CGRect(x: region.minX + ink.minX, y: p.y + size/3 - ink.maxY,
                                                  width: ink.width, height: ink.height))
        }
        if fits(requested) { return requested }
        var low = 6, high = Int(requested) - 1
        while low <= high {
            try check()
            let mid = (low + high) / 2
            if fits(CGFloat(mid)) { low = mid + 1 } else { high = mid - 1 }
        }
        guard high >= 6 else { throw Failure.label }
        return CGFloat(high)
    }

    /// Pick from front to back. An attached label moves its owner. A
    /// connector belongs to both endpoints and cannot be dragged free.
    func movable(at point: CGPoint, tolerance: CGFloat) -> Int? {
        // A thin stroke can be easier to pick with a small hit margin.
        // Never let that margin steal a point painted by another object.
        var near: Int?
        func hit(_ index: Int, _ path: CGPath, _ fill: Paint?, _ width: CGFloat) -> Bool {
            if fill != nil && path.contains(point) { return true }
            guard width > 0 else { return false }
            func stroke(_ w: CGFloat) -> Bool {
                path.copy(strokingWithWidth: w, lineCap: .round, lineJoin: .round, miterLimit: 10).contains(point)
            }
            if stroke(width) { return true }
            if near == nil, width < 2 * tolerance, stroke(2 * tolerance) { near = index }
            return false
        }
        for i in marks.indices.reversed() {
            let (id, mark) = marks[i]
            switch mark {
            case let .box(b, fill, _, width):
                let path = b.oval ? CGPath(ellipseIn: b.r, transform: nil) : CGPath(rect: b.r, transform: nil)
                if hit(i, path, fill, width) { return i }
            case let .path(path, fill, _, width):
                if hit(i, path, fill, width) { return links[id] == nil ? i : nil }
            case let .label(p, size, color, text, _):
                if Self.label(p, size, color, text).1.contains(point) {
                    return marks.firstIndex { $0.id == (owners[id] ?? id) }
                }
            }
        }
        guard let near, links[marks[near].id] == nil else { return nil }
        return near
    }

    /// Caller owns the context. Never display a partially rendered or stale revision.
    func paint(in g: CGContext, check: Check = {}) throws {
        g.saveGState()
        defer { g.restoreGState() }
        g.translateBy(x: 0, y: bounds.height)
        g.scaleBy(x: 1, y: -1)
        if let background {
            g.setFillColor(background.cg)
            g.fill(bounds)
        }
        g.setLineJoin(.round)
        g.setLineCap(.round)
        func paintPath(_ fill: Paint?, _ stroke: Paint, _ width: CGFloat) {
            if let fill { g.setFillColor(fill.cg) }
            // Core Graphics treats zero as a device hairline, so skip stroking entirely.
            if width == 0 { g.drawPath(using: .fill); return }
            g.setStrokeColor(stroke.cg)
            g.setLineWidth(width)
            g.drawPath(using: fill == nil ? .stroke : .fillStroke)
        }
        for (_, mark) in marks {
            try check()
            switch mark {
            case let .box(box, fill, stroke, width):
                if box.oval { g.addEllipse(in: box.r) } else { g.addRect(box.r) }
                paintPath(fill, stroke, width)
            case let .path(path, fill, stroke, width):
                g.addPath(path)
                paintPath(fill, stroke, width)
            case let .label(p, size, color, text, owner):
                let (line, region) = Self.label(p, size, color, text)
                guard region.width > 0, (owner?.r ?? bounds).contains(region) else { throw Failure.label }
                g.saveGState()
                g.translateBy(x: region.minX, y: p.y + size/3)
                g.scaleBy(x: 1, y: -1)
                g.textMatrix = .identity
                g.textPosition = .zero
                CTLineDraw(line, g)
                g.restoreGState()
            }
        }
        try check()
    }

    // The caller only receives export bytes after successful layout.
    func proposal(check: Check = {}) throws -> (preview: Data, svg: Data) {
        let preview = try pdf(check: check)
        let export = try svg(check: check)
        try check()
        return (preview, export)
    }

    /// Optional print transport. The fileless test deliberately exercises a real PDF encoder.
    func pdf(check: Check = {}) throws -> Data {
        var media = bounds
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &media, nil) else { throw Failure.geometry }
        context.beginPDFPage(nil)
        do {
            defer { context.endPDFPage(); context.closePDF() }
            try paint(in: context, check: check)
        }
        try check()
        return data as Data
    }
}

extension Vector {
    /// Local v2 scene for an already validated drawing. No source rows, prompts,
    /// filesystem paths or remote resources. The editor owns its font metrics.
    func excalidraw(clipboard: Bool = false, approximateCurves: Bool = false, check: Check = {}) throws -> Data {
        // New editor identities keep model-supplied IDs out of the document.
        let ids = Dictionary(uniqueKeysWithValues: marks.map { ($0.id, UUID().uuidString) })
        let groups = Dictionary(uniqueKeysWithValues: Set(owners.values).map { ($0, UUID().uuidString) })
        var attached = [String: [[String: String]]]()
        for (id, _) in marks {
            if let link = links[id] {
                for owner in [link.from, link.to] {
                    attached[owner, default: []].append(["type": "arrow", "id": ids[id]!])
                }
            }
        }
        var boxes = [String: Box]()
        var elements = [[String: Any]]()
        var remainingPoints = 16_384
        for (id, mark) in marks {
            try check()
            // Group labels so a shape and all its tags move together without
            // merging their text or changing the order of overlapping marks.
            let group = groups[owners[id] ?? id]
            var item: [String: Any] = [
                "id": ids[id]!, "angle": 0, "opacity": 100, "roughness": 0,
                "fillStyle": "solid", "strokeStyle": "solid", "roundness": NSNull(),
                "version": 1, "isDeleted": false, "locked": false, "link": NSNull(),
                "groupIds": group.map { [$0] } ?? [], "boundElements": attached[id] ?? []
            ]
            func geometry(_ type: String, _ p: CGPoint, _ size: CGSize, _ fill: Paint?, _ stroke: Paint, _ w: CGFloat) {
                item["type"] = type
                item["x"] = p.x
                item["y"] = p.y
                item["width"] = size.width
                item["height"] = size.height
                item["backgroundColor"] = fill?.hex ?? "transparent"
                item["strokeColor"] = w == 0 ? "transparent" : stroke.hex
                item["strokeWidth"] = max(1, w)
            }
            switch mark {
            case let .box(box, fill, stroke, width):
                boxes[id] = box
                geometry(box.oval ? "ellipse" : "rectangle", box.r.origin, box.r.size, fill, stroke, width)
            case let .label(center, size, color, text, _):
                let lineHeight = Self.editableLineHeight
                let w = Self.label(center, size, color, text).1.width, h = size * lineHeight
                geometry("text", CGPoint(x: center.x - w/2, y: center.y - h/2), CGSize(width: w, height: h), nil, color, 1)
                item["text"] = text
                item["originalText"] = text
                item["fontSize"] = size
                item["fontFamily"] = 2 // Helvetica
                item["lineHeight"] = lineHeight
                item["textAlign"] = "center"
                item["verticalAlign"] = "middle"
                item["autoResize"] = true
            case let .path(original, fill, stroke, width):
                // The target editor represents paths with editable vertices.
                // Keep the exact source for SVG, refinement, PDF and Undo.
                let segmented = approximateCurves && curvedPaths.contains(id)
                let path = segmented ? original.flattened(threshold: 0.25) : original
                var points = [CGPoint]()
                if let link = links[id] {
                    guard let a = boxes[link.from], let b = boxes[link.to] else { throw Failure.reference }
                    points = link.points
                    func binding(_ owner: String, _ box: Box, _ p: CGPoint) -> [String: Any] {
                        func unit(_ n: CGFloat) -> CGFloat { min(1, max(0, n)) }
                        let x = unit((p.x - box.r.minX) / box.r.width)
                        let y = unit((p.y - box.r.minY) / box.r.height)
                        return ["elementId": ids[owner]!, "fixedPoint": [x, y], "mode": "orbit", "focus": 0, "gap": 0]
                    }
                    item["startBinding"] = binding(link.from, a, points[0])
                    item["endBinding"] = binding(link.to, b, points.last!)
                    item["elbowed"] = false
                    item["endArrowhead"] = "arrow"
                } else {
                    var unsupported = false, closed = false
                    path.applyWithBlock { pointer in
                        let segment = pointer.pointee
                        switch segment.type {
                        case .moveToPoint, .addLineToPoint:
                            // Do not export two editing handles for a zero-length
                            // segment. Keep close but distinct points and revisits.
                            let point = segment.points[0]
                            if points.last != point { points.append(point) }
                        case .closeSubpath: closed = true
                        default: unsupported = true
                        }
                    }
                    guard !unsupported, points.count >= 2 else { throw Failure.path }
                    // Closing a two-point line just retraces its stroke.
                    let polygon = closed && Set(points).count >= 3
                    if segmented && fill != nil && !polygon { throw Failure.path }
                    if polygon, let first = points.first, points.last != first { points.append(first) }
                    item["polygon"] = polygon
                }
                remainingPoints -= points.count
                guard remainingPoints >= 0, let start = points.first else { throw Failure.path }
                try check()
                let arrow = links[id] != nil
                // Arrowheads are style, not extra editable vertices.
                let extent = arrow ? points.reduce(CGRect.null) {
                    $0.union(CGRect(origin: $1, size: .zero))
                }.size : path.boundingBox.size
                geometry(arrow ? "arrow" : "line", start, extent, fill, stroke, width)
                item["points"] = points.map { [$0.x - start.x, $0.y - start.y] }
            }
            elements.append(item)
        }
        // Inserting elements must leave the receiving page and its settings alone.
        var scene: [String: Any] = ["elements": elements, "files": [String: String]()]
        if clipboard {
            scene["type"] = "excalidraw/clipboard"
        } else {
            scene["type"] = "excalidraw"
            scene["version"] = 2
            scene["source"] = "https://excalidraw.com"
            scene["appState"] = background.map { ["viewBackgroundColor": $0.hex] } ?? [:]
        }
        let data = try JSONSerialization.data(withJSONObject: scene)
        try check()
        return data
    }
}
