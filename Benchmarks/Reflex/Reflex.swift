import AppKit

final class Field: NSView {
  var hits = 0, start = 0.0, speed = 0.0
  override func draw(_ dirtyRect: NSRect) {
    NSGradient(
      starting: NSColor(red: 0.10, green: 0.10, blue: 0.17, alpha: 1),
      ending: NSColor(red: 0.013, green: 0.02, blue: 0.042, alpha: 1))!.draw(
        in: bounds, relativeCenterPosition: .zero)
    let b = bounds.insetBy(dx: 80, dy: 132)
    NSColor(white: 0.4, alpha: 0.45).set()
    NSBezierPath(roundedRect: b, xRadius: 26, yRadius: 26).stroke()
    for x in stride(from: b.minX + 20, to: b.maxX - 16, by: 34) {
      for y in stride(from: b.minY + 20, to: b.maxY - 16, by: 34) {
        NSRect(x: x, y: y, width: 1.4, height: 1.4).fill()
      }
    }
    func write(
      _ s: String, _ x: CGFloat, _ y: CGFloat, _ f: NSFont, _ color: NSColor, center: Bool = false
    ) {
      let t = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: color])
      t.draw(at: NSPoint(x: x - (center ? t.size().width / 2 : 0), y: y - t.size().height / 2))
    }
    write(
      String(format: "%02d", hits), bounds.midX, bounds.midY,
      .monospacedDigitSystemFont(ofSize: 300, weight: .black), .init(white: 1, alpha: 0.069),
      center: true)
    write("✦ REFLEX", 85, bounds.height - 80, .systemFont(ofSize: 42, weight: .black), .white)
    write(
      String(format: "HITS   %02d    /    %.2f  HITS PER SEC", hits, speed), bounds.width - 552,
      bounds.height - 80, .monospacedSystemFont(ofSize: 22, weight: .bold), .white)
    write(
      "01    /    RANDOM TARGETS      •      HIT THE YELLOW DOT", 86, 75,
      .monospacedSystemFont(ofSize: 19, weight: .medium), .lightGray)
  }
}
final class Dot: NSButton {
  override func draw(_ dirtyRect: NSRect) {
    NSColor.white.setFill()
    NSBezierPath(ovalIn: bounds).fill()
    NSColor.black.setFill()
    NSBezierPath(ovalIn: bounds.insetBy(dx: 3, dy: 3)).fill()
    NSColor(srgbRed: 1, green: 0.94, blue: 0.03, alpha: 1).setFill()
    NSBezierPath(ovalIn: bounds.insetBy(dx: 10, dy: 10)).fill()
  }
}
final class Arena: NSWindow {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }
}
@MainActor final class Play: NSObject {
  let field = Field(frame: NSScreen.screens[0].frame)
  let dot = Dot(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
  let w = Arena(
    contentRect: NSScreen.screens[0].frame, styleMask: .borderless, backing: .buffered, defer: false
  )
  func place() {
    let rect = field.bounds
    var pt = NSPoint.zero
    repeat {
      pt = NSPoint(
        x: CGFloat.random(in: 120...rect.width - 220).rounded(),
        y: CGFloat.random(in: 170...rect.height - 290).rounded())
    } while hypot(pt.x - dot.frame.minX, pt.y - dot.frame.minY) < rect.width * 0.30
    dot.setFrameOrigin(pt)
  }
  @objc func hit(_ sender: NSButton) {
    let t = ProcessInfo.processInfo.systemUptime
    field.hits += 1
    if field.hits == 1 {
      field.start = t
    } else {
      field.speed = Double(field.hits - 1) / (t - field.start)
    }
    print("press", field.hits, t)
    fflush(stdout)
    place()
    field.needsDisplay = true
  }
  func run() {
    // The target must have room to move by at least 30% of the display width.
    guard field.bounds.width >= 900, field.bounds.height >= 600 else {
      print("Reflex needs a display of at least 900 × 600 points.")
      NSApp.terminate(nil)
      return
    }
    NSApp.presentationOptions = [.autoHideDock, .autoHideMenuBar]
    w.title = "Reflex"
    w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    w.contentView = field
    dot.target = self
    dot.action = #selector(hit(_:))
    dot.title = "Target"
    dot.isBordered = false
    dot.focusRingType = .none
    field.addSubview(dot)
    place()
    w.makeKeyAndOrderFront(nil)
    if #available(macOS 14, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 35) { NSApp.terminate(nil) }
  }
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let play = MainActor.assumeIsolated { Play() }
DispatchQueue.main.async { play.run() }
app.run()
