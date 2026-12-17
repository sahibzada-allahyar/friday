import CoreGraphics
import CoreText
import Foundation

/// Synthetic pixels only. Pass --ocr to exercise the on-device Vision model.
@main struct BoardTilesTests {
    private static func fixture(side: Int = 480, grid: Bool = true,
                                labels: [Int: String] = [:], offset: Int? = nil,
                                dirty: Bool = false) -> CGImage {
        let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                            bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let edge = CGFloat(side) / 4
        func fill(_ rect: CGRect, _ level: CGFloat) {
            ctx.setFillColor(red: level, green: level, blue: level, alpha: 1)
            ctx.fill(rect)
        }
        fill(CGRect(x: 0, y: 0, width: side, height: side), grid ? 0.24 : 0.72)
        for i in 0..<16 {
            let rect = CGRect(x: CGFloat(i % 4) * edge, y: CGFloat(3 - i / 4) * edge,
                              width: edge, height: edge)
            let tile = rect.insetBy(dx: edge / 16, dy: edge / 16)
            fill(tile, 0.72)
            if dirty {
                let middle = tile.insetBy(dx: tile.width * 0.43, dy: tile.height * 0.43)
                switch i {
                case 1: fill(tile, 0.59)                   // Clean but different background
                case 2: fill(middle, 0.60)                 // Weak ink
                case 3: fill(middle, 0.70)                 // Less than 7 gray levels
                case 4: ctx.clear(middle)                  // Alpha loss
                case 5: fill(CGRect(x: rect.midX, y: rect.midY, width: 1, height: 1), 0)
                default: break
                }
            }
            guard let text = labels[i] else { continue }
            // Deliberately keep identical backgrounds for different labels.
            let dark = i == 15
            if dark { fill(tile, 0.15) }
            let font = CTFontCreateWithName("Helvetica-Bold" as CFString, edge * 0.38, nil)
            let attrs: [NSAttributedString.Key: Any] = [
                .init(kCTFontAttributeName as String): font,
                .init(kCTForegroundColorAttributeName as String): CGColor(gray: dark ? 1 : 0, alpha: 1)
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
            let box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            ctx.textPosition = CGPoint(x: rect.midX - box.midX + (offset == i ? edge * 0.22 : 0),
                                       y: rect.midY - box.midY)
            CTLineDraw(line, ctx)
        }
        return ctx.makeImage()!
    }

    static func main() throws {
        let clean = fixture()
        let reader = try BoardTiles(calibrating: clean, emptyCell: 15)
        let allEmpty = try reader.read(clean)
        precondition(allEmpty == [Int?](repeating: 0, count: 16))
        for index in [-1, 16] {
            precondition((try? BoardTiles(calibrating: clean, emptyCell: index)) == nil)
        }
        let occupied = fixture(labels: [0: "2"])
        precondition((try? BoardTiles(calibrating: occupied, emptyCell: 0)) == nil)
        let blank = fixture(grid: false)
        precondition((try? BoardTiles(calibrating: blank, emptyCell: 2)) == nil)
        precondition((try? reader.read(blank)) == nil)
        precondition((try? reader.read(fixture(side: 400))) == nil)
        let wide = clean.cropping(to: CGRect(x: 0, y: 0, width: 480, height: 340))!
        precondition((try? reader.read(wide)) == nil)
        let damaged = fixture(labels: [6: "8"], offset: 6, dirty: true)
        let unknown = try reader.read(damaged)
        for i in 0..<16 { precondition(unknown[i] == ((1...6).contains(i) ? nil : 0), "Unexpected tile at \(i)") }
        for i in 2...6 {
            precondition((try? BoardTiles(calibrating: damaged, emptyCell: i)) == nil)
        }
        for text in ["", "000", "111", "2222", "2 2 8", "32 3Z 32", "3 3 3", "8 88", "04 04 04",
                     "2,2,2", "222.", "２２２", "128 128 12", "262144 262144 262144"] {
            precondition(BoardTiles.repeatedNumber(text) == nil, text)
        }
        precondition(BoardTiles.repeatedNumber("444") == 4)
        precondition(BoardTiles.repeatedNumber("16 16 16") == 16)
        precondition(BoardTiles.repeatedNumber("102410241024") == 1024)
        print("BoardTiles synthetic geometry, calibration, ambiguity, ink and parsing passed")
        if CommandLine.arguments.contains("--ocr") {
            let expected: [Int?] = [2, 0, 0, 4, 0, 0, 16, 0, 0, 8, 0, 0, 32, 0, 0, 2]
            for size in [192, 480] {
                let tiles = fixture(side: size, labels: [0: "2", 3: "4", 6: "16", 9: "8", 12: "32", 15: "2"])
                let calibrated = try BoardTiles(calibrating: tiles, emptyCell: 1)
                let observed = try calibrated.read(tiles)
                precondition(observed == expected, "Synthetic OCR mismatch at \(size) pixels: \(observed)")
            }
            let invalid = try reader.read(fixture(labels: [0: "3", 5: "X", 12: "0"]))
            precondition(invalid[0] == nil && invalid[5] == nil && invalid[12] == nil)
            print("BoardTiles on-device Vision synthetic labels, position, polarity and invalid text passed")
        }
    }
}
