import Foundation
import CoreGraphics

/// A complete, bounded proposal. It cannot run code, name files, or send input.
struct Vector {
    enum Failure: Error {
        case syntax, limit, geometry, connector, reference, color, label, path, edit
        var advice: String {
            switch self {
            case .edit: return "Use edit. Keep each mark ID, type and attachments. Use remove ID to delete and add with a fresh ID to create a mark. For page changes include one canvas WIDTH HEIGHT COLOR row using #RRGGBB or none."
            case .syntax: return "Use a JSON string array with one valid row per entry. Check every ID and field count."
            case .limit: return "Use nonnegative coordinates. Check dimensions and sizes. Keep the final scene within 80 marks, 512 points and 5000 UTF-8 bytes."
            case .geometry: return "Reposition the shapes, paths, controls and strokes to leave a margin inside the canvas. Set solid backgrounds in the size row."
            case .connector: return "A link has no room for its arrow and stroke. Leave a clear gap of more than four times the link weight between linked shapes, or use a thinner link. Leave an unobstructed route around other shapes. Keep both endpoints and the direction."
            case .reference: return "Use only prior box and oval IDs for references. Separate linked objects."
            case .color: return "Use # followed by exactly six hexadecimal digits for each color."
            case .label: return "Preserve the wording. Reduce font size or enlarge the owner. Fit all four text corners inside its shape and canvas."
            case .path: return "Check paths. Write M followed by 2 numbers once. Start every segment with L then 2 numbers, Q then 4 or C then 6."
            }
        }
    }
    typealias Check = () throws -> Void
    struct Paint {
        let hex: String
        init(_ s: String) throws {
            guard s.utf8.count == 7, s.first == "#",
                  s.dropFirst().allSatisfy({ $0.isASCII && $0.isHexDigit }) else { throw Failure.color }
            hex = s
        }
    }
    struct Box {
        let r: CGRect
        let oval: Bool
        var center: CGPoint { CGPoint(x: r.midX, y: r.midY) }
        func anchor(toward p: CGPoint) -> CGPoint {
            let u = p.x - center.x, v = p.y - center.y
            let a = 2 * abs(u) / r.width, b = 2 * abs(v) / r.height
            let scale = oval ? hypot(a, b) : max(a, b)
            return CGPoint(x: center.x + u / scale, y: center.y + v / scale)
        }
    }
    enum Mark {
        case box(Box, Paint?, Paint, CGFloat)
        case path(CGPath, Paint?, Paint, CGFloat)
        case label(CGPoint, CGFloat, Paint, String, Box?)
    }
    let bounds: CGRect
    let background: Paint?
    let marks: [(id: String, mark: Mark)]
    // Keep the validated point locations and relationships. Inferring these
    // later from the painted bounds would confuse overlapping shapes.
    private(set) var curvedPaths = Set<String>()
    private let rows: [String]
    private let coordinates: [[Int]]
    private(set) var owners = [String: String]()
    private(set) var links = [String: (from: String, to: String, points: [CGPoint])]()

    private static func decode(_ json: String, allowBlank: Bool = false) throws -> [String] {
        guard json.utf8.count <= 5000 else { throw Failure.limit }
        guard json.first == "[", json.last == "]",
              !json.contains(where: { $0.isNewline }),
              json.dropLast().last(where: { !$0.isWhitespace }) == "\"",
              let rows = try? JSONDecoder().decode([String].self, from: Data(json.utf8)),
              rows.count >= (allowBlank ? 1 : 2) else { throw Failure.syntax }
        guard rows.count <= 81 else { throw Failure.limit }
        return rows
    }

    private static func encode(_ rows: [String]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return String(decoding: try encoder.encode(rows), as: UTF8.self)
    }

    private static func validID(_ id: String) -> Bool {
        id.first?.isLetter == true && id.utf8.count <= 24 &&
            id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }

    // Changing an attachment or repurposing an ID is not a label/style
    // update. Require explicit removal and a fresh mark for that operation.
    private static func sameIdentity(_ old: String, _ new: String) -> Bool {
        let fields = old.split(separator: " ", maxSplits: 4)
        let count = fields[0] == "link" ? 4 : fields[0] == "tag" ? 3 : 2
        return new.split(separator: " ", maxSplits: 4).starts(with: fields.prefix(count))
    }

    /// A model can replace chosen rows in place, remove them or append new ones.
    /// Resolve against the original IDs only. Compile the complete result in Drawing
    /// before any change reaches the preview, history or exporter.
    static func revision(_ response: String, of previous: String, check: Check = {}) throws -> String {
        try check()
        let edits = try decode(response)
        let base = try Vector(previous, allowBlank: true, check: check)
        if edits[0] != "edit" {
            // A full response may resize the canvas, but all mark changes
            // must be explicit. This also applies to the single repair turn.
            guard edits.dropFirst().elementsEqual(base.rows.dropFirst(), by: { $0.utf8.elementsEqual($1.utf8) })
            else { throw Failure.edit }
            return response
        }
        let slots = Dictionary(uniqueKeysWithValues: base.marks.enumerated().map { ($0.element.id, $0.offset + 1) })
        var rows: [String?] = base.rows
        var seen = Set<String>()
        var changedCanvas = false
        for edit in edits.dropFirst() {
            try check()
            // Apply a page change and mark edits atomically. The complete
            // scene still goes through the normal size, paint and fit checks.
            if edit.hasPrefix("canvas ") {
                let fields = edit.split(separator: " ", omittingEmptySubsequences: false)
                guard !changedCanvas, fields.count == 4, fields.dropFirst().allSatisfy({ !$0.isEmpty })
                else { throw Failure.edit }
                changedCanvas = true
                rows[0] = fields[1...(fields[3] == "none" ? 2 : 3)].joined(separator: " ")
                continue
            }
            let add = edit.hasPrefix("add ")
            let row = add ? String(edit.dropFirst(4)) : edit
            let fields = row.split(separator: " ", maxSplits: 2)
            guard fields.count >= 2 else { throw Failure.edit }
            let id = String(fields[1])
            guard validID(id), seen.insert(id).inserted else { throw Failure.edit }
            if add {
                guard slots[id] == nil else { throw Failure.edit }
                rows.append(row)
            } else {
                guard let index = slots[id] else { throw Failure.edit }
                let remove = fields[0] == "remove"
                guard remove ? fields.count == 2 : sameIdentity(base.rows[index], row) else { throw Failure.edit }
                rows[index] = remove ? nil : row
            }
        }
        return try encode(rows.compactMap { $0 })
    }

    init(_ json: String, allowBlank: Bool = false, check: Check = {}) throws {
        try check()
        let rows = try Self.decode(json, allowBlank: allowBlank)
        func number(_ s: String, lo: Int = 0, hi: Int = 4096) throws -> CGFloat {
            guard s.utf8.count <= 4, s.utf8.allSatisfy({ (48...57).contains($0) }),
                  let n = Int(s), n >= lo, n <= hi else { throw Failure.limit }
            return CGFloat(n)
        }
        // Centers shared by even and odd sizes may require fractional positions.
        func coordinate(_ s: String) throws -> CGFloat {
            guard let dot = s.firstIndex(of: ".") else { return try number(s) }
            let tail = s[s.index(after: dot)...]
            guard (1...3).contains(tail.utf8.count) else { throw Failure.limit }
            let whole = try number(String(s[..<dot]))
            let fraction = try number(String(tail))
            return whole + fraction / [10, 100, 1000][tail.utf8.count - 1]
        }
        let size = rows[0].split(separator: " ").map(String.init)
        guard size.count == 2 || size.count == 3 else { throw Failure.syntax }
        background = size.count == 3 ? try Paint(size[2]) : nil
        let frame = try CGRect(x: 0, y: 0, width: number(size[0], lo: 32), height: number(size[1], lo: 32))
        func inside(_ p: CGPoint) -> Bool {
            p.x >= 0 && p.y >= 0 && p.x <= frame.width && p.y <= frame.height
        }
        var named = Set<String>(), boxes = [String: Box](), points = 0
        var ordered = [(String, Mark)]()
        var locations = [[Int]]()
        var tagSlots = [String: [Int]]()
        var pending = [(slot: Int, id: String, from: String, to: String, color: Paint, width: CGFloat)]()
        var obstacles = [CGRect]()
        // References point to prior boxes. Every update recompiles the whole immutable scene.
        for row in rows.dropFirst() {
            try check()
            guard !row.unicodeScalars.contains(where: {
                switch $0.properties.generalCategory {
                case .control, .format, .lineSeparator, .paragraphSeparator, .unassigned: return true
                default: return false
                }
            }) else { throw Failure.syntax }
            let f = row.split(separator: " ").map(String.init)
            guard f.count >= 2, Self.validID(f[1]),
                  named.insert(f[1]).inserted else { throw Failure.syntax }
            var indices = [Int]()
            func point(_ i: Int) throws -> CGPoint {
                indices.append(i)
                try check()
                points += 1
                guard points <= 512 else { throw Failure.limit }
                let p = try CGPoint(x: coordinate(f[i]), y: coordinate(f[i+1]))
                guard inside(p) else { throw Failure.geometry }
                return p
            }
            func fill(_ i: Int) throws -> Paint? { try f[i] == "none" ? nil : Paint(f[i]) }
            func outline(_ i: Int, over fill: Paint?) throws -> (Paint, CGFloat) {
                if f[i] == "none" {
                    guard let fill, f[i+1] == "0" else { throw Failure.syntax }
                    return (fill, 0)
                }
                return try (Paint(f[i]), number(f[i+1], lo: 1, hi: 64))
            }
            let item: Mark
            switch f[0] {
            case "box", "oval":
                guard f.count == 9 else { throw Failure.syntax }
                let r = try CGRect(origin: point(2), size: CGSize(width: number(f[4], lo: 1), height: number(f[5], lo: 1)))
                guard frame.contains(r) else { throw Failure.geometry }
                let box = Box(r: r, oval: f[0] == "oval")
                boxes[f[1]] = box
                let paint = try fill(6)
                let (stroke, width) = try outline(7, over: paint)
                item = .box(box, paint, stroke, width)
            case "path":
                // Parse data into geometry. Never interpolate an untrusted d attribute.
                guard f.count >= 11, f[5] == "M" else { throw Failure.path }
                let paint = try fill(2), p = CGMutablePath()
                p.move(to: try point(6))
                let closed = f.last == "Z"
                let limit = f.count - (closed ? 1 : 0)
                var i = 8
                while i < limit {
                    switch f[i] {
                    case "L" where i + 2 < limit:
                        try p.addLine(to: point(i+1))
                        i += 3
                    case "Q" where i + 4 < limit:
                        curvedPaths.insert(f[1])
                        try p.addQuadCurve(to: point(i+3), control: point(i+1))
                        i += 5
                    case "C" where i + 6 < limit:
                        curvedPaths.insert(f[1])
                        try p.addCurve(to: point(i+5), control1: point(i+1), control2: point(i+3))
                        i += 7
                    default: throw Failure.path
                    }
                }
                if closed || paint != nil { p.closeSubpath() }
                guard p.boundingBox.width + p.boundingBox.height > 0 else { throw Failure.geometry }
                let (stroke, width) = try outline(3, over: paint)
                if width == 0 && p.boundingBoxOfPath.isEmpty { throw Failure.geometry }
                item = .path(p, paint, stroke, width)
            case "link":
                guard f.count == 6, Self.validID(f[2]), Self.validID(f[3]),
                      let a = boxes[f[2]], let b = boxes[f[3]], !a.r.intersects(b.r)
                    else { throw Failure.reference }
                // A later mark may also cover an arrow. Keep the link's
                // original paint order but route it once all boxes are known.
                pending.append((locations.count, f[1], f[2], f[3], try Paint(f[4]), try number(f[5], lo: 1, hi: 64)))
                locations.append([])
                continue
            case "tag", "text":
                let tag = f[0] == "tag", i = tag ? 3 : 4
                guard f.count >= i + 3 else { throw Failure.syntax }
                let fields = row.split(separator: " ", maxSplits: i + 2)
                guard fields.count == i + 3 else { throw Failure.syntax }
                let label = String(fields[i + 2])
                guard label.utf8.count <= 192, label.contains(where: { !$0.isWhitespace })
                    else { throw Failure.label }
                let box = tag ? boxes[f[2]] : nil
                guard !tag || (Self.validID(f[2]) && box != nil) else { throw Failure.reference }
                if tag {
                    owners[f[1]] = f[2]
                    tagSlots[f[2], default: []].append(ordered.count)
                }
                let requested = try number(f[i], lo: 6, hi: 192), color = try Paint(f[i+1])
                item = try .label(box?.center ?? point(2), requested, color, label, box)
            default: throw Failure.syntax
            }
            // A valid centerline can still clip at the viewport edge.
            switch item {
            case let .box(box, _, _, width):
                let footprint = box.r.insetBy(dx: -width/2, dy: -width/2)
                guard frame.contains(footprint) else { throw Failure.geometry }
                obstacles.append(footprint)
            case let .path(path, _, _, width):
                guard frame.contains(path.boundingBoxOfPath.insetBy(dx: -width/2, dy: -width/2)) else { throw Failure.geometry }
            case .label: break
            }
            ordered.append((f[1],item))
            locations.append(indices.sorted())
        }
        try check()
        // All tags on a shape share the available height in source order.
        // Fit before inserting deferred links, without reordering the marks.
        for slots in tagSlots.values {
            for (line, index) in slots.enumerated() {
                try check()
                guard case let .label(_, requested, color, text, box?) = ordered[index].1 else { throw Failure.reference }
                let height = box.r.height / CGFloat(slots.count)
                let offset = (CGFloat(line) - CGFloat(slots.count - 1)/2) * height
                let center = CGPoint(x: box.center.x, y: box.center.y + offset)
                let size = try Self.fittedLabel(text, color, requested, in: box,
                                                height: height, offset: offset, check: check)
                ordered[index].1 = .label(center, size, color, text, box)
            }
        }
        var anchors = [CGPoint]()
        for edge in pending {
            try check()
            guard let a = boxes[edge.from], let b = boxes[edge.to] else { throw Failure.reference }
            let (path, points) = try Self.arrow(
                from: a, to: b, width: edge.width, boxes: obstacles, frame: frame, anchors: anchors)
            anchors.append(points[0])
            anchors.append(points.last!)
            links[edge.id] = (edge.from, edge.to, points)
            ordered.insert((edge.id, .path(path, nil, edge.color, edge.width)), at: edge.slot)
        }
        bounds = frame
        marks = ordered
        self.rows = rows
        coordinates = locations
    }

    /// Keep clear links straight. If a separate box obstructs one, try
    /// at most two corners and keep the shortest clear route. An enclosing
    /// background is not an obstacle. No graph search on each drag update.
    private static func arrow(from a: Box, to b: Box, width: CGFloat, boxes: [CGRect],
                              frame: CGRect, anchors: [CGPoint]) throws -> (CGPath, [CGPoint]) {
        let start = a.anchor(toward: b.center), end = b.anchor(toward: a.center)
        func path(_ points: [CGPoint]) -> (ink: CGPath, left: CGPoint, right: CGPoint)? {
            let tip = points.last!, base = points[points.count - 2]
            let u = tip.x - base.x, v = tip.y - base.y, length = hypot(u, v)
            guard length > 4 * width else { return nil }
            let x = (4 * width) * u / length, y = (4 * width) * v / length
            let p = CGMutablePath()
            p.addLines(between: points)
            let left = CGPoint(x: tip.x - x + y/2, y: tip.y - y - x/2)
            let right = CGPoint(x: tip.x - x - y/2, y: tip.y - y + x/2)
            p.move(to: left)
            p.addLine(to: tip)
            p.addLine(to: right)
            return frame.contains(p.boundingBoxOfPath.insetBy(dx: -width/2, dy: -width/2)) ? (p, left, right) : nil
        }
        // A short gap can fit a shaft but not its arrowhead. In that case
        // try the other anchors before rejecting the complete page.
        let direct = path([start, end])
        // A badge overlapping the edge of an endpoint can still cover
        // the shaft. Exempt only the endpoints and enclosing backgrounds.
        let other = boxes.filter { !$0.contains(a.r) && !$0.contains(b.r) }
        // Test each segment against both rectangle axes and its own normal.
        // A shaft in a narrow lane only needs room for its stroke. The two
        // sides of the arrowhead need their own checks on the final segment.
        func crosses(_ p: CGPoint, _ q: CGPoint, _ r: CGRect) -> Bool {
            let dx = q.x - p.x, dy = q.y - p.y
            let span = CGRect(origin: p, size: CGSize(width: dx, height: dy)).standardized
            return span.minX <= r.maxX && span.maxX >= r.minX && span.minY <= r.maxY && span.maxY >= r.minY &&
                2 * abs((r.midX-p.x)*dy - (r.midY-p.y)*dx)
                <= abs(dy) * r.width + abs(dx) * r.height
        }
        let blocked = other.filter { box in
            let r = box.insetBy(dx: -width/2, dy: -width/2)
            return crosses(start, end, r) || direct.map { crosses($0.left, end, r) || crosses($0.right, end, r) } == true
        }
        if let direct, blocked.isEmpty { return (direct.ink, [start, end]) }
        let room = max(4 * width + 1, 8)
        // Use the available clearance at a page edge. The complete stroke
        // and the final segment still have to pass the same geometry checks.
        let perimeter = blocked.reduce(a.r.union(b.r)) { $0.union($1) }.insetBy(dx: -room, dy: -room)
            .intersection(frame.insetBy(dx: width/2, dy: width/2))
        guard !perimeter.isNull else { throw Failure.connector }
        let u = a.center, v = b.center
        let across = a.r.maxX < b.r.minX || a.r.minX > b.r.maxX
        let vertical = a.r.maxY < b.r.minY || a.r.minY > b.r.maxY
        var bends = [[CGPoint]]()
        if across && vertical { bends = [[CGPoint(x: u.x, y: v.y)], [CGPoint(x: v.x, y: u.y)]] }
        if across {
            for y in [perimeter.minY, perimeter.maxY] { bends.append([CGPoint(x: u.x, y: y), CGPoint(x: v.x, y: y)]) }
        }
        if vertical {
            for x in [perimeter.minX, perimeter.maxX] { bends.append([CGPoint(x: x, y: u.y), CGPoint(x: x, y: v.y)]) }
        }
        // A separate mark can block a bend without touching the direct line.
        // Try two more lanes around the intervening marks, still with at most
        // two bends and no search whose cost grows with the number of routes.
        if !blocked.isEmpty {
            let outer = other.reduce(perimeter) { region, item in
                let betweenColumns = across && item.minX < max(u.x, v.x) && item.maxX > min(u.x, v.x)
                let betweenRows = vertical && item.minY < max(u.y, v.y) && item.maxY > min(u.y, v.y)
                return betweenColumns || betweenRows ? region.union(item.insetBy(dx: -room, dy: -room)) : region
            }.intersection(frame.insetBy(dx: width/2, dy: width/2))
            if across {
                for y in [outer.minY, outer.maxY] where y < perimeter.minY || y > perimeter.maxY {
                    bends.append([CGPoint(x: u.x, y: y), CGPoint(x: v.x, y: y)])
                }
            }
            if vertical {
                for x in [outer.minX, outer.maxX] where x < perimeter.minX || x > perimeter.maxX {
                    bends.append([CGPoint(x: x, y: u.y), CGPoint(x: x, y: v.y)])
                }
            }
        }
        // Prefer distinct anchors only when clear detours have equal length.
        // Otherwise adjacent arrows can share a trunk and hide the direction.
        // The same edge can round differently after a fractional move.
        let tolerance = max(frame.width, frame.height).ulp * 8
        func occupied(_ point: CGPoint) -> Int {
            anchors.contains { abs($0.x - point.x) <= tolerance && abs($0.y - point.y) <= tolerance } ? 1 : 0
        }
        func reuse(_ points: [CGPoint]) -> Int { occupied(points[0]) + occupied(points.last!) }
        // A direct route reaching this point was already ruled out.
        // Never fall back to a connector hidden by another object.
        var best: (CGPath, [CGPoint])?
        var length = CGFloat.infinity
        for corners in bends {
            let points = [a.anchor(toward: corners.first!)] + corners + [b.anchor(toward: corners.last!)]
            guard let candidate = path(points), let tip = points.last else { continue }
            let segments = zip(points, points.dropFirst())
            let distance = segments.reduce(CGFloat.zero) { $0 + abs($1.0.x-$1.1.x) + abs($1.0.y-$1.1.y) }
            guard distance <= length + tolerance else { continue }
            if abs(distance - length) <= tolerance, let best, reuse(points) >= reuse(best.1) {
                continue
            }
            guard !other.contains(where: { box in
                let r = box.insetBy(dx: -width/2, dy: -width/2)
                return segments.contains { crosses($0, $1, r) } ||
                    crosses(candidate.left, tip, r) || crosses(candidate.right, tip, r)
            }) else { continue }
            best = (candidate.ink, points)
            length = distance
        }
        guard let best else { throw Failure.connector }
        return best
    }

    /// Translate only the selected row, from its original coordinates on every
    /// drag update. Preserve whitespace and other literal content byte for byte.
    /// Recompile the resulting scene before showing or saving any part of it.
    func translated(_ index: Int, by offset: CGVector) throws -> String {
        guard marks.indices.contains(index), !coordinates[index].isEmpty else { throw Failure.reference }
        let row = rows[index + 1], fields = row.split(separator: " ")
        // Round the displacement once in source units. Rounding each sum
        // separately can deform a path at half-thousandth offsets.
        let dx = (offset.dx * 1000).rounded(), dy = (offset.dy * 1000).rounded()
        var changed = "", cursor = row.startIndex
        for x in coordinates[index] {
            for i in x...(x + 1) {
                let part = fields[i]
                guard let n = Double(part) else { throw Failure.syntax }
                let value = ((n * 1000).rounded() + (i == x ? dx : dy)) / 1000
                guard (0...4096).contains(value) else { throw Failure.geometry }
                changed += row[cursor..<part.startIndex]
                changed += value.rounded() == value ? String(Int(value)) : String(value)
                cursor = part.endIndex
            }
        }
        var copy = rows
        copy[index + 1] = changed + row[cursor...]
        return try Self.encode(copy)
    }

    func svg(check: Check = {}) throws -> Data {
        func num(_ n: CGFloat) -> String { n.rounded() == n ? String(Int(n)) : String(Double(n)) }
        func xy(_ p: CGPoint) -> String { num(p.x) + " " + num(p.y) }
        func style(_ fill: Paint?, _ stroke: Paint, _ w: CGFloat) -> String {
            #"fill="\#(fill?.hex ?? "none")" stroke="\#(w == 0 ? "none" : stroke.hex)" stroke-width="\#(num(w))" stroke-linejoin="round" stroke-linecap="round""#
        }
        let w = num(bounds.width), h = num(bounds.height)
        var out = #"<svg xmlns="http://www.w3.org/2000/svg" width="\#(w)" height="\#(h)" viewBox="0 0 \#(w) \#(h)">"#
        if let background {
            out += "\n" + #"<rect width="\#(w)" height="\#(h)" fill="\#(background.hex)"/>"#
        }
        // Only group adjacent labels. Reordering interleaved marks to
        // create a group would change the image when objects overlap.
        var group: String?
        for (i, entry) in marks.enumerated() {
            let (id, mark) = entry
            let nextOwner = i + 1 < marks.count ? owners[marks[i + 1].id] : nil
            try check()
            out += "\n"
            if nextOwner == id {
                group = id
                out += "<g>"
            }
            switch mark {
            case let .box(b, fill, stroke, width):
                let r = b.r
                let shape = b.oval
                    ? #"ellipse cx="\#(num(r.midX))" cy="\#(num(r.midY))" rx="\#(num(r.width/2))" ry="\#(num(r.height/2))""#
                    : #"rect x="\#(num(r.minX))" y="\#(num(r.minY))" width="\#(num(r.width))" height="\#(num(r.height))""#
                out += #"<\#(shape) id="\#(id)" \#(style(fill, stroke, width))/>"#
            case let .path(path, fill, stroke, width):
                var commands = ""
                path.applyWithBlock { ptr in
                    let e = ptr.pointee, p = e.points
                    switch e.type {
                    case .moveToPoint: commands += "M" + xy(p[0])
                    case .addLineToPoint: commands += "L" + xy(p[0])
                    case .addCurveToPoint: commands += "C" + xy(p[0]) + " " + xy(p[1]) + " " + xy(p[2])
                    case .addQuadCurveToPoint: commands += "Q" + xy(p[0]) + " " + xy(p[1])
                    case .closeSubpath: commands += "Z"
                    @unknown default: break
                    }
                }
                let edge = links[id].map { #" data-from="\#($0.from)" data-to="\#($0.to)""# } ?? ""
                out += #"<path id="\#(id)"\#(edge) d="\#(commands)" \#(style(fill, stroke, width))/>"#
            case let .label(center, size, color, text, _):
                // Escape individual XML delimiters even inside a combined character.
                let escaped = text.replacingOccurrences(of: "&", with: "&amp;", options: .literal)
                    .replacingOccurrences(of: "<", with: "&lt;", options: .literal)
                    .replacingOccurrences(of: ">", with: "&gt;", options: .literal)
                let owner = owners[id].map { #" data-owner="\#($0)""# } ?? ""
                out += #"<text id="\#(id)"\#(owner) x="\#(num(center.x))" y="\#(num(center.y + size/3))" fill="\#(color.hex)" font-family="Helvetica,sans-serif" font-size="\#(num(size))" text-anchor="middle" xml:space="preserve">\#(escaped)</text>"#
            }
            if group != nil && nextOwner != group {
                out += "</g>"
                group = nil
            }
        }
        try check()
        out += "\n</svg>"
        return Data(out.utf8)
    }
}
