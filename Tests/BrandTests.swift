import AppKit

/// Offscreen only. Pass a destination PNG to compare the bar on light and dark surfaces.
@main @MainActor enum BrandTests {
    static func main() throws {
        let work = URL(fileURLWithPath: CommandLine.arguments[1])
        let set = work.appendingPathComponent("Takeoff.iconset")
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let suffix = scale == 1 ? "" : "@2x"
                let url = set.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
                let rep = NSBitmapImageRep(data: try Data(contentsOf: url))!
                let w = size * scale
                precondition(rep.pixelsWide == w && rep.pixelsHigh == w)
                func color(_ x: Double, _ y: Double) -> NSColor {
                    rep.colorAt(x: Int(x * Double(w)), y: Int(y * Double(w)))!.usingColorSpace(.sRGB)!
                }
                // Round-tripping through iconutil catches malformed 1x ICNS slots.
                precondition(color(0, 0).alphaComponent < 0.1)
                let left = color(0.30, 0.65), right = color(0.70, 0.65), fold = color(0.50, 0.40)
                precondition(left.greenComponent > left.redComponent + 0.35)
                precondition(right.redComponent > right.greenComponent + 0.18)
                precondition(fold.blueComponent > fold.redComponent + 0.4)
            }
        }
        print("Verified all ten Mac icon sizes and scales")
        guard CommandLine.arguments.count > 2 else { return }
        let icon = NSImage(contentsOf: work.appendingPathComponent("Takeoff.icns"))!
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApp.applicationIconImage = icon
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1280, pixelsHigh: 724,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current!.cgContext.scaleBy(x: 2, y: 2)
        for dark in [false, true] {
            let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
            NSApp.appearance = appearance
            appearance.performAsCurrentDrawingAppearance {
                let x: CGFloat = dark ? 320 : 0
                let background = dark ? NSColor(srgbRed: 0.09, green: 0.10, blue: 0.17, alpha: 1)
                    : NSColor(srgbRed: 0.91, green: 0.93, blue: 0.97, alpha: 1)
                background.setFill()
                NSRect(x: x, y: 0, width: 320, height: 362).fill()
                icon.draw(in: NSRect(x: x + 97, y: 225, width: 126, height: 126))
                let phases: [BarPhase] = [.idle, .listening, .working, .done]
                for (i, phase) in phases.enumerated() {
                    let bar = Bar()
                    bar.panel.appearance = appearance
                    switch phase {
                    case .listening: bar.listening(true); bar.level(0.85)
                    case .working: bar.working(true); bar.action("Viewing")
                    case .done: bar.feedback(.done)
                    default: break
                    }
                    let surface = (bar.panel.contentView as! NSGlassEffectView).contentView!
                    surface.layoutSubtreeIfNeeded()
                    let frame = NSRect(origin: CGPoint(x: x + 30, y: 174 - CGFloat(i) * 54), size: surface.bounds.size)
                    let path = NSBezierPath(roundedRect: frame, xRadius: 22, yRadius: 22)
                    (dark ? NSColor(white: 0.22, alpha: 1) : .white).setFill()
                    path.fill()
                    NSGraphicsContext.saveGraphicsState()
                    path.addClip()
                    let data = surface.bitmapImageRepForCachingDisplay(in: surface.bounds)!
                    surface.cacheDisplay(in: surface.bounds, to: data)
                    NSImage(cgImage: data.cgImage!, size: surface.bounds.size)
                        .draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1)
                    NSGraphicsContext.restoreGraphicsState()
                    bar.feedback(nil)
                    bar.working(false)
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        let destination = URL(fileURLWithPath: CommandLine.arguments[2])
        try rep.representation(using: .png, properties: [:])!.write(to: destination, options: .withoutOverwriting)
    }
}
