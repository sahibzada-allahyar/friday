// Guarded synthetic comparison fixture for visual_pressure.py. No editable content.
import AppKit
import Darwin

typealias Record = [String: Any]

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data((message + "\n").utf8))
  exit(2)
}
struct Options {
  let duration: Double
  let path: String
  let changes: [Double]
  let primary: [Double]

  init() {
    let args = Array(CommandLine.arguments.dropFirst())
    guard ProcessInfo.processInfo.environment["TAKEOFF_PRESSURE_SUPERVISED"] == "yes",
      args.count == 7, args[0] == "--duration", args[2] == "--log", args[4] == "--proof-right",
      args[5] == "--change", let extent = Double(args[1]), (5...19).contains(extent)
    else {
      fail("Use the supervised pressure runner with the generated fixture only.")
    }
    let times = args[6].split(separator: ",").compactMap { Double($0) }
    guard times.count == 7, times.allSatisfy({ (1..<extent).contains($0) }) else {
      fail("Invalid times")
    }
    duration = extent
    path = args[3]
    primary = Array(times.prefix(4))
    changes = Array(times.suffix(3))
  }
}

func eligible() -> Bool {
  guard CGPreflightScreenCaptureAccess(), CGPreflightPostEventAccess(), AXIsProcessTrusted(),
    let d = CGSessionCopyCurrentDictionary() as? [String: Any],
    d["kCGSSessionOnConsoleKey"] as? Bool == true, d["kCGSessionLoginDoneKey"] as? Bool == true,
    d["CGSSessionScreenIsLocked"] as? Bool != true,
    d["kCGSSessionUserIDKey"] as? Int == Int(getuid()), CGDisplayIsAsleep(CGMainDisplayID()) == 0
  else { return false }
  let inputs: [CGEventType] = [
    .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .flagsChanged,
    .keyDown, .keyUp, .scrollWheel, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
  ]
  return inputs.allSatisfy {
    CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) > 20
  }
}

@MainActor final class Audit {
  let file: FileHandle
  var start = ProcessInfo.processInfo.systemUptime
  var index = 0
  init(path: String) {
    let fd = open(path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
    if fd == -1 { fail("Cannot create log at \(path). Use an accessible, unused filename.") }
    file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
  }
  func write(_ event: String, _ data: Record = [:], publish: Bool = false) {
    let now = ProcessInfo.processInfo.systemUptime
    var record = data
    record["event"] = event
    record["index"] = index
    record["t_ms"] = ((now - start) * 1_000_000).rounded() / 1000
    record["uptime_s"] = now
    index += 1
    do {
      var line = try JSONSerialization.data(withJSONObject: record, options: .sortedKeys)
      line.append(10)
      try file.write(contentsOf: line)
      if publish { try FileHandle.standardOutput.write(contentsOf: line) }
    } catch { fail("Failed to record event: \(error)") }
  }
}

@MainActor class TopView: NSView {
  override var isFlipped: Bool { true }
}

@MainActor final class Strip: NSView {
  var phase = 0
  var callback: ((Int) -> Void)?
  override func draw(_ dirtyRect: NSRect) {
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSBezierPath(rect: bounds).addClip()
    let path = NSBezierPath()
    for i in 0...130 {
      let t = Double(phase + i)
      let y = 0.5 + 0.20 * sin(t / 22.0) + 0.17 * sin(t / 6.0 + 2.3)
      let pt = CGPoint(x: bounds.width * Double(i) / 130.0, y: bounds.height * y)
      if i == 0 { path.move(to: pt) } else { path.line(to: pt) }
    }
    NSColor.systemTeal.setStroke()
    path.lineWidth = 3
    path.stroke()
    callback?(phase)
  }
}
@MainActor final class Notebook: TopView, NSWindowDelegate {
  let options: Options
  let audit: Audit
  let status = NSTextField(labelWithString: "")
  let code = NSTextField(labelWithString: "")
  let strip = Strip()
  var leftTimes: [Double] { options.primary }
  var named = [String: NSView]()
  var monitors: Any?
  var timers: [Timer] = []
  var finished = false
  var running = false
  var used = Set<String>()
  var top: CGFloat { NSScreen.screens[0].frame.maxY }

  init(options: Options, frame: NSRect) {
    self.options = options
    audit = Audit(path: options.path)
    super.init(frame: frame)
    wantsLayer = true
    layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    for (value, start, title, key) in [
      (status, CGFloat(24), "Inbound", "status"), (code, frame.width - 208, "Outbound", "code"),
    ] {
      label(title, start, 12, 182, 24, 16, .semibold)
      value.frame = NSRect(x: start, y: 45, width: 184, height: 41)
      value.font = .monospacedDigitSystemFont(ofSize: 32, weight: .bold)
      value.stringValue = fresh()
      addSubview(value)
      named[key] = value
    }
    label("Rolling flow", 26, 235, 180, 22, 15, .medium)
    strip.frame = NSRect(x: 24, y: 276, width: frame.width - 48, height: 180)
    strip.wantsLayer = true
    strip.layer?.masksToBounds = true
    strip.setAccessibilityElement(false)
    addSubview(strip)
  }
  required init?(coder: NSCoder) { fatalError() }
  func label(
    _ title: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
    _ size: CGFloat, _ weight: NSFont.Weight
  ) {
    let field = NSTextField(labelWithString: title)
    field.frame = NSRect(x: x, y: y, width: w, height: h)
    field.font = .systemFont(ofSize: size, weight: weight)
    if size < 14 { field.textColor = .secondaryLabelColor }
    addSubview(field)
  }
  func fresh() -> String {
    var next: String
    repeat { next = String(Int.random(in: 1000...9999)) } while used.contains(next)
    used.insert(next)
    return next
  }
  func updateCode(_ field: NSTextField) {
    field.stringValue = fresh()
    field.displayIfNeeded()
    audit.write(field === code ? "right" : "left", ["value": field.stringValue])
  }
  var state: Record {
    [
      "text": "", "send_count": 0, "code": code.stringValue, "secondary": status.stringValue,
      "key": window?.isKeyWindow == true, "editor_focus": false,
    ]
  }
  func windowDidBecomeKey(_ notification: Notification) {
    if running { audit.write("focus", state) }
  }
  func windowDidResignKey(_ notification: Notification) { if running { exit(34) } }
  func windowDidMove(_ notification: Notification) { if running { exit(35) } }
  func windowWillClose(_ notification: Notification) { finish("closed") }
  func geometry() -> Record {
    guard let window else { return [:] }
    func rect(_ screen: NSRect) -> Record {
      [
        "x": screen.minX, "y": top - screen.maxY, "width": screen.width, "height": screen.height,
        "cx": screen.midX, "cy": top - screen.midY,
      ]
    }
    let targets = named.mapValues { rect(window.convertToScreen($0.convert($0.bounds, to: nil))) }
    var result = rect(window.frame)
    result["targets"] = targets
    return result
  }
  func schedule(_ t: Double, _ f: @escaping @MainActor (Notebook) -> Void) {
    let timer = Timer(timeInterval: t, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { if let self, self.running { f(self) } }
    }
    timers.append(timer)
    RunLoop.main.add(timer, forMode: .common)
  }
  func ready() {
    guard let window else { fail("No window.") }
    window.makeFirstResponder(nil)
    // Local AppKit-only composition before launching the cloud-enabled app.
    window.displayIfNeeded()
    for v in [code, status] {
      guard let bitmap = bitmapImageRepForCachingDisplay(in: v.frame) else { exit(51) }
      cacheDisplay(in: v.frame, to: bitmap)
      var lo: CGFloat = 1
      var hi: CGFloat = 0
      for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
        for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
          guard let g = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.greenComponent else {
            exit(52)
          }
          lo = min(lo, g)
          hi = max(hi, g)
        }
      }
      guard hi - lo > 0.30 else { exit(53) }
    }
    window.displayIfNeeded()
    monitors = NSEvent.addLocalMonitorForEvents(matching: [
      .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .leftMouseDragged,
      .mouseMoved, .keyDown, .keyUp, .flagsChanged, .scrollWheel,
    ]) { e in
      if e.type != .mouseMoved { exit(32) }

      return e
    }
    audit.start = ProcessInfo.processInfo.systemUptime
    running = true
    var info = geometry()
    info["pid"] = ProcessInfo.processInfo.processIdentifier
    info["window_id"] = window.windowNumber
    info["backing_scale"] = window.backingScaleFactor
    info["utc"] = ISO8601DateFormatter().string(from: Date())
    info["duration_s"] = options.duration
    info["changes_s"] = options.changes
    info["left_s"] = leftTimes
    info["composition"] = true
    info["initial"] = state
    audit.write("ready", info, publish: true)
    let guardTimer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.running else { return }
        guard eligible(), let w = self.window, w.isKeyWindow, w.isMainWindow, w.isVisible,
          w.attachedSheet == nil, NSApp.modalWindow == nil, NSApp.isActive
        else { exit(36) }
      }
    }
    timers.append(guardTimer)
    RunLoop.main.add(guardTimer, forMode: .common)
    strip.callback = { [weak self] tick in
      if let self, self.running { self.audit.write("draw", ["index_of_chart": tick]) }
    }
    let refresh = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.running else { return }
        self.strip.phase += 1
        self.strip.needsDisplay = true
      }
    }
    timers.append(refresh)
    RunLoop.main.add(refresh, forMode: .common)
    for time in options.changes { schedule(time) { $0.updateCode($0.code) } }
    for time in leftTimes { schedule(time) { $0.updateCode($0.status) } }
    schedule(options.duration) { $0.finish("timer") }
  }
  func finish(_ reason: String) {
    guard !finished else { return }
    finished = true
    running = false
    for timer in timers { timer.invalidate() }
    if let monitors { NSEvent.removeMonitor(monitors) }
    audit.write("summary", state.merging(["reason": reason]) { _, v in v }, publish: true)
    try? audit.file.synchronize()
    NSApp.terminate(nil)
  }
}

MainActor.assumeIsolated {
  let options = Options()
  guard eligible(),
    NSRunningApplication.runningApplications(withBundleIdentifier: "org.takeoff.desktop.tests")
      .isEmpty
  else { fail("Need an idle, preauthorized test desktop and no running test app.") }
  let app = NSApplication.shared
  app.setActivationPolicy(.regular)
  // Deliberately no Edit menu, services or pasteboard routes in this evidence-only host.
  app.mainMenu = NSMenu()
  guard let screen = NSScreen.screens.first, screen == NSScreen.main else {
    fail("No visible display.")
  }
  let visible = screen.visibleFrame
  let width = min(820, visible.width - 32)
  let height = min(590, visible.height - 108)
  guard width >= 704, height >= 465 else {
    fail("Test window needs at least 736 × 573 usable points.")
  }
  let desk = Notebook(options: options, frame: NSRect(x: 0, y: 0, width: width, height: height))
  let win = NSWindow(
    contentRect: desk.bounds, styleMask: [.titled, .closable],
    backing: .buffered, defer: false, screen: screen)
  win.title = "Takeoff Notebook"
  win.isReleasedWhenClosed = false
  win.acceptsMouseMovedEvents = true
  win.contentView = desk
  win.delegate = desk
  guard visible.width > 880, visible.height > 830 else { fail("Insufficient workspace") }
  win.setFrameTopLeftPoint(
    NSPoint(x: floor(screen.frame.maxX - width - 24), y: screen.frame.maxY - 250))
  guard visible.contains(win.frame) else { fail("Cannot place synthetic window") }
  win.makeKeyAndOrderFront(nil)
  app.activate(ignoringOtherApps: true)
  DispatchQueue.main.async { desk.ready() }
  app.run()
}
