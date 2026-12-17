import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// An explicit user request selects a separate, text-only model turn.
/// Neither screenshots nor the ordinary desktop action history enter it.
struct DrawingRequest: Equatable {
    let usePreview: Bool
    private let instructions: [String]
    private static let maxCount = 20
    private static let maxBytes = 5_000
    var refining: Bool { usePreview || instructions.count > 1 }

    // Only an explicit blank page may omit marks. Provider output still
    // needs a complete, nonempty scene.
    var blankCanvas: String? {
        guard !refining, let request = instructions.first,
              let parts = request.groups(#"^blank(?: canvas)?(?: ([0-9]{1,4})[x× ]([0-9]{1,4}))?[.!?]?$"#) else { return nil }
        return parts[1].isEmpty ? "1200 800" : parts[1] + " " + parts[2]
    }

    /// Successful instructions can explain references that the marks alone
    /// cannot, such as style preferences or a name for a group.
    struct Context {
        private var recent = [String]()

        func adding(_ request: DrawingRequest) -> Self {
            var next = request.usePreview ? self : Self()
            next.recent.append(contentsOf: request.instructions)
            next.recent = next.fitting(alongside: [])
            return next
        }

        // Keep a contiguous suffix of complete requests. Active edits always fit first.
        fileprivate func fitting(alongside active: [String]) -> [String] {
            var space = min(1_200, maxBytes - active.reduce(0) { $0 + $1.utf8.count })
            let count = min(4, max(0, maxCount - active.count))
            var kept = [String]()
            for line in recent.reversed().prefix(count) {
                guard line.utf8.count <= space else { break }
                space -= line.utf8.count
                kept.append(line)
            }
            return kept.reversed()
        }
    }

    static func claims(_ text: String) -> Bool {
        text.trim.groups("^" + Guidance.addressOrCorrection + #"/(?:draw|refine)\b"#) != nil
    }

    init?(_ text: String, updating pending: DrawingRequest? = nil) {
        // Spoken punctuation can separate the request from its subject.
        // A period before a filename extension is not such a separator.
        let voice = #"(?:(?:can|could|would)\s+you\s+)?(?:please\s+)?(preview|refine)\s+(?:(?:a|the|this)\s+)?(?:drawing|diagram|graphic)"#
        let separator = #"(?:\s*(?:[.!?;…]+(?=\s|$)|[–—])|[\s,:]+)"#
        guard let m = text.trim.groups(
            "^" + Guidance.addressOrCorrection + #"(?:(/draw|/refine)|\#(voice))(?:\#(separator)(.*))?$"#
        ) else { return nil }
        let edit = m[1].lowercased() == "/refine" || m[2].lowercased() == "refine"
        // A refinement can arrive before the first preview. Carry only that
        // pending request into its replacement, and never into a fresh drawing.
        if edit, let pending {
            usePreview = pending.usePreview
            instructions = pending.instructions + [m[3].trim]
        } else {
            usePreview = edit
            instructions = [m[3].trim]
        }
    }

    func prompt(previous: Drawing?, context: Context = .init(), correction: Vector.Failure? = nil) throws -> String {
        guard instructions.count <= Self.maxCount, !instructions.contains(where: { $0.isEmpty }),
              instructions.reduce(0, { $0 + $1.utf8.count }) <= Self.maxBytes else {
            throw Problem("Describe the drawing or change in under 5,000 bytes.")
        }
        for instruction in instructions { try Local.checkSharing(instruction) }
        var payload: [String: Any] = ["request": instructions[0]]
        if let correction { payload["validation_error"] = correction.advice }
        if instructions.count > 1 { payload["steering"] = Array(instructions.dropFirst()) }
        if usePreview {
            guard let previous else { throw Problem("Preview a drawing before asking to refine it.") }
            payload["drawing"] = try JSONDecoder().decode([String].self, from: Data(previous.source.utf8))
            let prior = context.fitting(alongside: instructions)
            if !prior.isEmpty { payload["prior_requests"] = prior }
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
    }

    // The bar and local audit receive only a fixed category and next step.
    // A rejected row may contain arbitrary model output or private labels.
    private func failure(_ issue: Vector.Failure) -> Problem {
        switch issue {
        case .geometry: return Problem("The drawing geometry didn't fit. Try a larger canvas or more space between shapes.")
        case .connector: return Problem("An arrow couldn't fit. Try a thinner line or increase the gap between shapes.")
        case .label: return Problem("A label didn't fit. Try smaller text or a wider shape.")
        case .reference: return Problem("The drawing has invalid connections. Check which shapes to link or label.")
        case .limit: return Problem("Invalid drawing size or complexity. Try fewer details and check the dimensions.")
        case .color: return Problem("Invalid drawing color. Try a six-digit hex color.")
        case .edit: return Problem("The changes couldn't be applied together. Try one edit at a time.")
        case .path: return Problem("Invalid path. Try simplifying the lines or curves.")
        case .syntax: return Problem("The model returned an invalid drawing. Try building it in stages.")
        }
    }

    // One repair of validated, inert data only. Never replay unexpected actions,
    // provider failures or interrupted streams. Do not return invalid content to the model.
    @MainActor func generate(previous: Drawing?, context: Context = .init(),
                             fetch: (String, Bool) async throws -> DrawingReply) async throws -> Drawing {
        try Task.checkCancellation()
        if let blankCanvas {
            return try Drawing(#"["\#(blankCanvas)"]"#, allowBlank: true)
        }
        var correction: Vector.Failure?
        while true {
            try Task.checkCancellation()
            let reply = try await fetch(prompt(previous: previous, context: context, correction: correction), correction != nil)
            do { return try await reply.render(previous: usePreview ? previous : nil) }
            catch let issue as Vector.Failure {
                guard correction == nil else {
                    throw failure(issue)
                }
                correction = issue
            }
        }
    }
}

/// The router validates the entire provider stream. Accept only one SAY payload and DONE.
/// A malformed drawing can never fall through to desktop execution.
struct DrawingReply {
    private var source: String?
    private var complete = false

    mutating func accept(_ step: Step) throws {
        switch step.op {
        case "say" where source == nil && !complete: source = step.arg
        case "done" where source != nil && !complete: complete = true
        default: throw Problem("Unexpected drawing response. Nothing was applied.")
        }
    }

    func render(previous: Drawing? = nil) async throws -> Drawing {
        try Task.checkCancellation()
        guard let source, complete else { throw Problem("Incomplete drawing. Nothing was applied.") }
        if let previous {
            let revised = try Vector.revision(source, of: previous.source, check: Task.checkCancellation)
            // Page-only edits may keep an explicitly empty canvas empty. A new
            // model scene or a populated drawing still requires at least one mark.
            let result = try Drawing(revised, allowBlank: previous.scene.marks.isEmpty)
            // Equivalent number spellings must not create an invisible edit
            // or discard the redo branch after a manual move.
            return result.svg == previous.svg ? previous : result
        }
        return try Drawing(source)
    }
}

/// Only locally compiled geometry can become a preview or export payload.
struct Drawing {
    let source: String
    let size: CGSize
    fileprivate let scene: Vector
    var hasCurves: Bool { !scene.curvedPaths.isEmpty }
    let preview: Data
    let svg: Data

    init(_ source: String, allowBlank: Bool = false) throws {
        scene = try Vector(source, allowBlank: allowBlank, check: Task.checkCancellation)
        let bytes = try scene.proposal(check: Task.checkCancellation)
        self.source = source
        size = scene.bounds.size
        preview = bytes.preview
        svg = bytes.svg
    }

    enum CopyFormat: String, CaseIterable {
        case artwork = "Copy Artwork"
        case vector = "Copy as Vector"
        case elements = "Copy for Excalidraw"
    }

    // Finish encoding before touching the clipboard. Keep text-only scene
    // data separate from images so a browser won't paste a flattened bitmap.
    func representations(_ format: CopyFormat, approximateCurves: Bool = false) throws -> [(UTType, Data)] {
        try Task.checkCancellation()
        let vectors: [(UTType, Data)] = [(.pdf, preview), (.svg, svg)]
        switch format {
        case .elements:
            return [(.utf8PlainText, try scene.excalidraw(clipboard: true, approximateCurves: approximateCurves, check: Task.checkCancellation))]
        case .vector:
            // Some image readers choose the bitmap even when PDF is first.
            return vectors
        case .artwork:
            // Render at the page's own size, without the preview's white mat,
            // margins, rounded corners or display scaling.
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                          bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw Vector.Failure.geometry }
            try scene.paint(in: context, check: Task.checkCancellation)
            let png = NSMutableData()
            guard let image = context.makeImage(),
                  let encoder = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)
            else { throw Vector.Failure.geometry }
            CGImageDestinationAddImage(encoder, image, nil)
            guard CGImageDestinationFinalize(encoder) else { throw Vector.Failure.geometry }
            try Task.checkCancellation()
            return vectors + [(.png, png as Data)]
        }
    }
}

/// One immutable drawing per preview. Tokens bind a single panel completion
/// to a single user action. Closing the preview revokes all future completions.
struct DrawingExport {
    enum Format: String, CaseIterable {
        case svg, excalidraw
        var name: String { self == .svg ? "SVG" : "Excalidraw" }
    }
    let drawing: Drawing
    private var approval: (token: UUID, format: Format, bytes: Data)?
    var pending: UUID? { approval?.token }
    private(set) var closed = false

    init(_ drawing: Drawing) { self.drawing = drawing }

    mutating func begin(_ format: Format = .svg, approximateCurves: Bool = false) throws -> UUID? {
        guard pending == nil && !closed else { return nil }
        try Task.checkCancellation()
        let bytes: Data
        switch format {
        case .svg: bytes = drawing.svg
        case .excalidraw:
            bytes = try drawing.scene.excalidraw(approximateCurves: approximateCurves, check: Task.checkCancellation)
        }
        let token = UUID()
        approval = (token, format, bytes)
        return token
    }

    mutating func close() {
        closed = true
        approval = nil
    }

    mutating func finish(_ token: UUID, selected url: URL?) throws -> Bool {
        guard let request = approval, request.token == token && !closed else { return false }
        approval = nil
        guard let url else { return false }
        guard url.isFileURL, (url.host ?? "").isEmpty, !url.hasDirectoryPath,
              url.pathExtension.lowercased() == request.format.rawValue else {
            throw Problem("Choose a .\(request.format.rawValue) file in the Save dialog.")
        }
        try Task.checkCancellation()
        try request.bytes.write(to: url, options: .atomic)
        return true
    }
}

/// Use screen coordinates, including negative display origins. The trusted
/// toolbar has its own frame. No part of it overlaps the drawing or command bar.
struct DrawingLayout {
    let canvas: CGRect
    let toolbar: CGRect
    private let visible: CGRect
    private let bar: CGRect?
    static let controls = CGSize(width: 400, height: 46)

    func fitting(_ image: CGSize) -> Self? {
        Self(image: image, visible: visible, bar: bar)
    }

    init?(image: CGSize, visible: CGRect, bar: CGRect?) {
        self.visible = visible
        self.bar = bar
        let safe = visible.insetBy(dx: 14, dy: 14)
        guard !safe.isEmpty, image.width > 0, image.height > 0 else { return nil }
        let occupied = bar?.insetBy(dx: -10, dy: -10).intersection(safe) ?? .null
        var regions = [safe]
        if !occupied.isNull && !occupied.isEmpty {
            regions = [
                CGRect(x: safe.minX, y: safe.minY, width: safe.width, height: occupied.minY - safe.minY),
                CGRect(x: safe.minX, y: occupied.maxY, width: safe.width, height: safe.maxY - occupied.maxY),
                CGRect(x: safe.minX, y: safe.minY, width: occupied.minX - safe.minX, height: safe.height),
                CGRect(x: occupied.maxX, y: safe.minY, width: safe.maxX - occupied.maxX, height: safe.height),
            ]
        }
        let control = Self.controls
        var best: (scale: CGFloat, frame: CGRect)?
        for region in regions where region.width >= control.width && region.height >= control.height + 96 {
            let width = min(region.width, 560) - 24
            let height = min(region.height - control.height, 380) - 24
            let scale = min(width / image.width, height / image.height)
            guard scale > (best?.scale ?? 0) else { continue }
            let w = max(control.width, min(region.width, ceil(image.width * scale) + 24))
            let h = min(region.height, ceil(image.height * scale) + 24 + control.height)
            let cx = bar?.midX ?? safe.midX
            let x = min(region.maxX - w, max(region.minX, cx - w / 2))
            let y = occupied.isNull || region.minY < occupied.maxY ? region.maxY - h : region.minY
            best = (scale, CGRect(x: x, y: y, width: w, height: h))
        }
        guard let frame = best?.frame else { return nil }
        canvas = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height - control.height)
        toolbar = CGRect(x: frame.midX - control.width / 2, y: canvas.maxY,
                         width: control.width, height: control.height)
    }
}

/// Keep each source with its own conversation. Undo must not silently send
/// discarded instructions in a future refinement. Rebuild rendered data on demand.
struct DrawingHistory {
    private var versions: [(source: String, context: DrawingRequest.Context)]
    private var index = 0
    var context: DrawingRequest.Context { versions[index].context }

    init(_ drawing: Drawing, context: DrawingRequest.Context = .init()) {
        versions = [(drawing.source, context)]
    }
    var canUndo: Bool { index > 0 }
    var canRedo: Bool { index + 1 < versions.count }

    mutating func record(_ drawing: Drawing, context: DrawingRequest.Context? = nil) {
        guard !drawing.source.utf8.elementsEqual(versions[index].source.utf8) else { return }
        versions.removeSubrange((index + 1)...)
        versions.append((drawing.source, context ?? self.context))
        if versions.count > 21 { versions.removeFirst() }
        index = versions.count - 1
    }

    mutating func restore(redo: Bool) throws -> DrawingPage? {
        let next = index + (redo ? 1 : -1)
        guard versions.indices.contains(next) else { return nil }
        let page = try DrawingPage(Drawing(versions[next].source, allowBlank: true))
        index = next
        return page
    }
}

/// The onscreen preview and headless raster checks use the same validated
/// marks and page transform. Keep the locally generated PDF as a fallback.
struct DrawingPage {
    let drawing: Drawing
    private let document: CGPDFDocument
    private let page: CGPDFPage

    init(_ drawing: Drawing) throws {
        guard let data = CGDataProvider(data: drawing.preview as CFData),
              let document = CGPDFDocument(data), document.numberOfPages == 1, let page = document.page(at: 1)
        else { throw Problem("Could not prepare the drawing preview.") }
        self.drawing = drawing
        self.document = document
        self.page = page
    }

    fileprivate func scale(in bounds: CGRect) -> CGFloat {
        let content = bounds.insetBy(dx: 12, dy: 12)
        let media = page.getBoxRect(.mediaBox)
        guard !media.isEmpty, !content.isEmpty else { return 0 }
        return min(content.width / media.width, content.height / media.height)
    }

    func paint(in context: CGContext, bounds: CGRect) {
        // A regenerated PDF can subset fonts differently after a rename,
        // changing the weight of unrelated text. Paint as we do during drag.
        do {
            try paint(in: context, bounds: bounds) { try drawing.scene.paint(in: context) }
        } catch {
            paint(in: context, bounds: bounds) { context.drawPDFPage(page) }
        }
    }

    // Position transient and committed artwork using the same view transform.
    fileprivate func paint(in context: CGContext, bounds: CGRect, body: () throws -> Void) rethrows {
        context.saveGState()
        defer { context.restoreGState() }
        context.addPath(CGPath(roundedRect: bounds, cornerWidth: 12, cornerHeight: 12, transform: nil))
        context.clip()
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        let content = bounds.insetBy(dx: 12, dy: 12)
        // Our PDF pages are unrotated. Fit smaller pages as well as larger
        // ones, keeping the same scale on both axes and centering the result.
        let media = page.getBoxRect(.mediaBox)
        let scale = scale(in: bounds)
        guard scale > 0 else { return }
        context.clip(to: content)
        context.translateBy(x: content.midX, y: content.midY)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -media.midX, y: -media.midY)
        try body()
    }
}

/// Immutable starting state. An invalid drop, including one after a valid
/// intermediate position, never changes the document or its export payload.
struct DrawingMove {
    private let page: DrawingPage
    private let scene: Vector
    private let index: Int
    private let start: CGPoint
    private let bounds: CGRect
    private let scale: CGFloat

    init?(page: DrawingPage, at start: CGPoint, in bounds: CGRect) {
        let scale = page.scale(in: bounds)
        guard scale.isFinite, scale > 0 else { return nil }
        let scene = page.drawing.scene
        // AppKit view coordinates start at the bottom. The source starts at the top.
        let point = CGPoint(x: scene.bounds.midX + (start.x - bounds.midX) / scale,
                            y: scene.bounds.midY - (start.y - bounds.midY) / scale)
        guard scene.bounds.contains(point),
              let index = scene.movable(at: point, tolerance: 3 / scale) else { return nil }
        self.page = page
        self.scene = scene
        self.index = index
        self.start = start
        self.bounds = bounds
        self.scale = scale
    }

    private func moved(at end: CGPoint) throws -> String {
        let dx = end.x - start.x, dy = start.y - end.y
        guard bounds.contains(end), hypot(dx, dy) >= 2 else { throw Vector.Failure.geometry }
        return try scene.translated(index, by: CGVector(dx: dx / scale, dy: dy / scale))
    }

    // Run the same geometry and text layout checks while dragging. Only
    // publish a complete bitmap. Construct an exportable document on drop.
    func preview(at end: CGPoint, backing: CGFloat) -> CGImage? {
        do {
            let next = try Vector(moved(at: end), check: Task.checkCancellation)
            let w = ceil(bounds.width * backing), h = ceil(bounds.height * backing)
            guard (1...4096).contains(w), (1...4096).contains(h),
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let raster = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8,
                    bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            raster.scaleBy(x: w / bounds.width, y: h / bounds.height)
            raster.translateBy(x: -bounds.minX, y: -bounds.minY)
            raster.clear(bounds)
            try page.paint(in: raster, bounds: bounds) {
                try next.paint(in: raster, check: Task.checkCancellation)
            }
            return raster.makeImage()
        } catch { return nil }
    }

    func proposal(at end: CGPoint) -> DrawingPage? {
        try? DrawingPage(Drawing(moved(at: end)))
    }
}

/// One held gesture on the preview. Keep live samples in view coordinates
/// and append a single editable path only after a valid release.
final class DrawingInk {
    private let page: DrawingPage
    private let bounds: CGRect
    private let scale, weight: CGFloat
    private let light: Bool
    private var samples = [CGPoint]()

    init?(page: DrawingPage, at start: CGPoint, in bounds: CGRect) {
        let scale = page.scale(in: bounds)
        guard scale.isFinite, scale > 0 else { return nil }
        self.page = page
        self.bounds = bounds
        self.scale = scale
        weight = min(64, max(1, (2 / scale).rounded()))
        let rgb = UInt32(page.drawing.scene.background?.hex.dropFirst() ?? "FFFFFF", radix: 16) ?? 0xffffff
        light = (rgb >> 16)*299 + ((rgb >> 8) & 255)*587 + (rgb & 255)*114 < 128000
        guard append(start) else { return nil }
    }

    private func source(_ p: CGPoint) -> CGPoint {
        CGPoint(x: page.drawing.size.width/2 + (p.x - bounds.midX) / scale,
                y: page.drawing.size.height/2 - (p.y - bounds.midY) / scale)
    }

    func append(_ p: CGPoint) -> Bool {
        guard samples.count < 4096, p.x.isFinite, p.y.isFinite,
              page.drawing.scene.bounds.insetBy(dx: weight/2, dy: weight/2).contains(source(p)) else {
            return false
        }
        if samples.last != p { samples.append(p) }
        return true
    }

    func paint(in context: CGContext) {
        guard samples.count > 1 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setStrokeColor(gray: light ? 1 : 0, alpha: 1)
        context.setLineJoin(.round)
        context.setLineCap(.round)
        context.setLineWidth(weight * scale)
        context.beginPath()
        context.addLines(between: samples)
        context.strokePath()
    }

    // Keep corners and reversals while removing samples within half a
    // view point of their finite chord. Bound the work by the scene limit.
    private func vertices() throws -> [CGPoint] {
        var keep = Set([0, samples.count - 1])
        var stack = [(0, samples.count - 1)]
        while let (a, b) = stack.popLast() {
            try Task.checkCancellation()
            let p = samples[a], x = samples[b].x - p.x, y = samples[b].y - p.y
            let squared = x*x + y*y
            var worst: CGFloat = 0.25, split: Int?
            for i in (a+1)..<b {
                let u = samples[i].x - p.x, v = samples[i].y - p.y
                let t = squared == 0 ? 0 : min(1, max(0, (u*x + v*y)/squared))
                let dx = u - t*x, dy = v - t*y, distance = dx*dx + dy*dy
                if distance > worst { worst = distance; split = i }
            }
            if let i = split {
                guard keep.count < 512 else { throw Vector.Failure.limit }
                keep.insert(i)
                stack.append((a, i))
                stack.append((i, b))
            }
        }
        return keep.sorted().map { source(samples[$0]) }
    }

    func proposal(at end: CGPoint) throws -> DrawingPage? {
        guard append(end), let start = samples.first,
              samples.contains(where: { hypot($0.x - start.x, $0.y - start.y) >= 2 }) else { return nil }
        let used = Set(page.drawing.scene.marks.map(\.id))
        var index = 1
        while used.contains("ink\(index)") { index += 1 }
        let color = light ? "#FFFFFF" : "#000000"
        var row = "add path ink\(index) none \(color) \(Int(weight))"
        func number(_ n: CGFloat) -> String {
            let rounded = (n * 1000).rounded() / 1000
            return rounded.rounded() == rounded ? String(Int(rounded)) : String(Double(rounded))
        }
        for (i, p) in try vertices().enumerated() {
            row += (i == 0 ? " M " : " L ") + number(p.x) + " " + number(p.y)
        }
        let edit = String(decoding: try JSONEncoder().encode(["edit", row]), as: UTF8.self)
        let result = try Vector.revision(edit, of: page.drawing.source, check: Task.checkCancellation)
        return try DrawingPage(Drawing(result))
    }
}
