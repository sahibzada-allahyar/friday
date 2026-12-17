import AppKit

// Use the Icon Composer foreground at each native resolution when actool is unavailable.
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let assets = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Resources/Takeoff.icon/Assets")
let mark = NSImage(contentsOf: assets.appendingPathComponent("Takeoff.svg"))!
// Let macOS encode the small legacy slots as well as the Retina PNGs.
let set = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: false)
defer { try? FileManager.default.removeItem(at: set) }
for size in [16, 32, 128, 256, 512] {
    for multiplier in 1...2 {
        let side = size * multiplier
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)!
        let t = NSAffineTransform()
        t.scale(by: CGFloat(side) / 1024)
        t.concat()
        let tile = NSBezierPath(
            roundedRect: NSRect(x: 85, y: 84, width: 854, height: 854), xRadius: 198, yRadius: 198)
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -13 * CGFloat(side) / 1024)
        shadow.shadowBlurRadius = 22 * CGFloat(side) / 1024
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        NSColor.black.setFill()
        tile.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(
            starting: NSColor(srgbRed: 0.995, green: 0.995, blue: 1, alpha: 1),
            ending: NSColor(srgbRed: 0.894, green: 0.907, blue: 0.96, alpha: 1))!.draw(in: tile, angle: -90)
        NSColor.white.withAlphaComponent(0.68).setStroke()
        tile.lineWidth = 6
        tile.stroke()
        NSGraphicsContext.saveGraphicsState()
        tile.addClip()
        // Cast light from the two tips onto the porcelain base.
        for (x, color) in [(0.28, NSColor.cyan), (0.72, NSColor.systemPink)] {
            let centre = CGPoint(x: tile.bounds.minX + x * tile.bounds.width, y: tile.bounds.minY + 200)
            NSGradient(starting: color.withAlphaComponent(0.23), ending: color.withAlphaComponent(0))!
                .draw(fromCenter: centre, radius: 0, toCenter: centre, radius: 160, options: [])
        }
        mark.draw(in: tile.bounds)
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = multiplier == 2 ? "@2x" : ""
        let png = rep.representation(using: .png, properties: [:])!
        try png.write(to: set.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
let pack = Process()
pack.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
pack.arguments = ["-c", "icns", "-o", output.path, set.path]
try pack.run()
pack.waitUntilExit()
if pack.terminationStatus != 0 { throw CocoaError(.fileWriteUnknown) }
