import CoreGraphics
import Foundation
import Vision

/// Offline receiver evidence only. Supply an upright, square crop of the entire
/// grid with an independently identified empty tile. CGImage has no EXIF rotation.
struct BoardTiles {
    enum Failure: Error { case geometry, calibration, bitmap }
    private let side: Int
    private let empty: RGB

    init(calibrating image: CGImage, emptyCell: Int) throws {
        let board = try Board(image)
        guard (0..<16).contains(emptyCell), let sample = board.sample(emptyCell),
              sample.clear, board.hasGutters(against: sample.background) else { throw Failure.calibration }
        side = image.width
        empty = sample.background
    }

    /// Top left to bottom right. An unknown cell never counts as empty.
    func read(_ image: CGImage) throws -> [Int?] {
        guard image.width == side else { throw Failure.geometry }
        let board = try Board(image)
        guard board.hasGutters(against: empty) else { throw Failure.geometry }
        var values = [Int?](repeating: nil, count: 16)
        var labels: [Label] = []
        for index in values.indices {
            guard let sample = board.sample(index) else { continue }
            if sample.clear {
                if sample.background.distance(empty) <= 6 { values[index] = 0 }
            } else if let label = try sample.label(index) {
                labels.append(label)
            }
        }
        if !labels.isEmpty { try Self.recognize(labels, into: &values) }
        return values
    }

    private struct RGB {
        let r, g, b: Int
        func distance(_ other: RGB) -> Int { max(abs(r - other.r), abs(g - other.g), abs(b - other.b)) }
    }

    private struct Board {
        let bitmap: CGContext
        let side: Int
        init(_ image: CGImage) throws {
            side = image.width
            guard image.height == side, (128...2048).contains(side) else { throw Failure.geometry }
            guard let rgb = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: 4 * side, space: rgb,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  context.data != nil else { throw Failure.bitmap }
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            bitmap = context
        }

        func pixel(_ x: Int, _ y: Int) -> RGB? {
            let p = bitmap.data!.assumingMemoryBound(to: UInt8.self) + (y * side + x) * 4
            guard p[3] == 255 else { return nil }
            return RGB(r: Int(p[0]), g: Int(p[1]), b: Int(p[2]))
        }

        // A flat blank crop isn't evidence of sixteen empty cells.
        func hasGutters(against empty: RGB) -> Bool {
            for line in 1...3 {
                let a = line * side / 4
                let centers = (0..<4).map { (2 * $0 + 1) * side / 8 }
                guard centers.filter({ (pixel(a, $0)?.distance(empty) ?? 0) >= 14 }).count >= 3,
                      centers.filter({ (pixel($0, a)?.distance(empty) ?? 0) >= 14 }).count >= 3 else { return false }
            }
            return true
        }

        func sample(_ index: Int) -> Sample? {
            let radius = side / 12, size = radius * 2
            let x = (index % 4 * 2 + 1) * side / 8 - radius
            let y = (index / 4 * 2 + 1) * side / 8 - radius
            var pixels: [RGB] = [], border: [RGB] = []
            for row in 0..<size {
                for col in 0..<size {
                    guard let value = pixel(x + col, y + row) else { return nil }
                    pixels.append(value)
                    if min(row, col, size - 1 - row, size - 1 - col) < max(2, size / 16) {
                        border.append(value)
                    }
                }
            }
            func median(_ field: KeyPath<RGB, Int>) -> Int {
                border.map { $0[keyPath: field] }.sorted()[border.count / 2]
            }
            let bg = RGB(r: median(\.r), g: median(\.g), b: median(\.b))
            let edgeNoise = border.map { $0.distance(bg) }.max() ?? 0
            return Sample(size: size, background: bg, edgeNoise: edgeNoise, contrast: pixels.map { $0.distance(bg) })
        }
    }

    private struct Label {
        let index: Int
        let image: CGImage
        let aspect: Double
    }

    private struct Sample {
        let size: Int
        let background: RGB
        let edgeNoise: Int
        let contrast: [Int]
        // Permit only a small video quantization residual, never a missing OCR result.
        var clear: Bool { edgeNoise <= 7 && contrast.allSatisfy { $0 <= edgeNoise } }

        func label(_ index: Int) throws -> Label? {
            guard let peak = contrast.max(), peak >= 55 else { return nil }
            let ink = contrast.indices.filter { contrast[$0] >= max(32, peak / 4) }
            guard ink.count >= 8, let first = ink.first, let last = ink.last else { return nil }
            let columns = ink.map { $0 % size }
            let left = columns.min()!, right = columns.max()!, top = first / size, bottom = last / size
            let w = right - left + 1, h = bottom - top + 1
            guard min(left, top, size - 1 - right, size - 1 - bottom) >= 1,
                  h >= max(7, size / 5), h * 5 <= size * 4, w >= 3,
                  abs(left + right + 1 - size) <= size / 4,
                  abs(top + bottom + 1 - size) <= size / 4 else { return nil }
            let context = try BoardTiles.gray(size, size)
            let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
            for i in contrast.indices {
                bytes[i] = UInt8(clamping: 255 - (contrast[i] - 15) * 280 / (peak - 15))
            }
            let crop = CGRect(x: left - 1, y: top - 1, width: w + 2, height: h + 2)
            guard let image = context.makeImage()?.cropping(to: crop) else { throw Failure.bitmap }
            return Label(index: index, image: image, aspect: Double(w) / Double(h))
        }
    }

    private static func gray(_ w: Int, _ h: Int) throws -> CGContext {
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue),
              context.data != nil else { throw Failure.bitmap }
        return context
    }

    // Vision often drops a lone glyph. Present three copies of the same pixels
    // as one line. This is one reading, never three independent observations.
    private static func recognize(_ labels: [Label], into output: inout [Int?]) throws {
        let widths = labels.map { $0.image.width * 60 / $0.image.height }
        let rowHeight = 96, width = (widths.max()! + 5) * 3 + 28
        let page = try gray(width, rowHeight * labels.count)
        page.setFillColor(gray: 1, alpha: 1)
        page.fill(CGRect(x: 0, y: 0, width: width, height: page.height))
        page.interpolationQuality = .high
        for (row, label) in labels.enumerated() {
            let w = widths[row], origin = (width - (w + 5) * 3) / 2
            for copy in 0..<3 {
                page.draw(label.image, in: CGRect(x: origin + copy * (w + 5),
                                                  y: page.height - rowHeight * (row + 1) + 18, width: w, height: 60))
            }
        }
        guard let image = page.makeImage() else { throw Failure.bitmap }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])
        let observations = request.results ?? []
        for (row, label) in labels.enumerated() {
            let strip = CGRect(x: 0, y: page.height - rowHeight * (row + 1), width: width, height: rowHeight)
            let matches = observations.filter {
                strip.intersects(VNImageRectForNormalizedRect($0.boundingBox, width, page.height))
            }
            guard matches.count == 1, let observation = matches.first else { continue }
            let box = VNImageRectForNormalizedRect(observation.boundingBox, width, page.height)
            let candidates = observation.topCandidates(3)
            guard strip.contains(box), abs(box.midX - strip.midX) < 12,
                  box.width > Double(widths[row]) * 2, box.height >= 25,
                  candidates.count == 1, let best = candidates.first, best.confidence >= 0.9,
                  let number = repeatedNumber(best.string),
                  (0.28...1.13).contains(label.aspect / Double(String(number).count)) else { continue }
            output[label.index] = number
        }
    }

    static func repeatedNumber(_ text: String) -> Int? {
        let digits = text.filter { $0 != " " }
        guard (3...18).contains(digits.count), digits.count.isMultiple(of: 3),
              digits.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        let unit = String(digits.prefix(digits.count / 3))
        guard text == String(repeating: unit, count: 3) || text == [unit, unit, unit].joined(separator: " "),
              let value = Int(unit), String(value) == unit, (2...131072).contains(value),
              value.nonzeroBitCount == 1 else { return nil }
        return value
    }
}
