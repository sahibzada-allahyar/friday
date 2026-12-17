// Generated motion and text. The only shared state is what the app sees in the window.
import AppKit
import Darwin

typealias Record = [String: Any]
func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data((reason+"\n").utf8))
    exit(2)
}

struct Options {
    let duration: Double
    let path: String
    let direction: Int
    let changeDocument: Bool
    init() {
        let a = Array(CommandLine.arguments.dropFirst())
        guard ProcessInfo.processInfo.environment["TAKEOFF_MOTION_SUPERVISED"] == "yes",
              a.count == 7, a[0] == "--duration", a[2] == "--log", a[4] == "--proof-right",
              a[5] == "--text", let d = Double(a[1]), (7...21).contains(d),
              let sense = ["right": 1, "left": -1, "still": 0, "document": 1][a[6]]
        else { fail("Use the supervised motion benchmark.") }
        duration = d
        path = a[3]
        direction = sense
        changeDocument = a[6] == "document"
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



@MainActor final class Orbit: TopView {
    var direction = 0
    let startAngle = Double.random(in: 0..<(2.0 * Double.pi))
    var phase = 0.0
    var callback: ((CGPoint) -> Void)?
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        bounds.fill()
        let center = CGPoint(x: bounds.midX,y: bounds.midY)
        let angle = startAngle + phase * Double(direction) * 2 * Double.pi / 3
        let point = CGPoint(x: center.x + 112 * cos(angle), y: center.y + 112 * sin(angle))
        func circle(_ point: CGPoint, _ radius: CGFloat) -> NSBezierPath {
            NSBezierPath(ovalIn: NSRect(x: point.x - radius, y: point.y - radius,
                                        width: radius * 2, height: radius * 2))
        }
        NSColor.lightGray.setStroke()
        let guide = circle(center,112)
        guide.lineWidth = 2
        guide.stroke()
        NSColor(srgbRed: 0.05, green: 0.18, blue: 0.84, alpha: 1).setFill()
        circle(center,14).fill()
        NSColor(srgbRed: 0.88, green: 0.04, blue: 0.06, alpha: 1).setFill()
        circle(point,26).fill()
        callback?(point)
    }
}

@MainActor final class Notebook: TopView, NSWindowDelegate, NSTextViewDelegate {
    let options: Options, audit: Audit
    let orbit = Orbit(), editor = NSTextView(), paper = NSScrollView()
    var timers: [Timer] = []
    var launchedAt: Double?
    var running = false
    var edits = 0
    init(options: Options, frame: NSRect) {
        self.options = options
        audit = Audit(path: options.path)
        super.init(frame: frame)
        orbit.frame = NSRect(x:24, y:10, width:frame.width-48, height:308)
        orbit.direction = options.direction
        orbit.wantsLayer = true
        orbit.setAccessibilityElement(false)
        addSubview(orbit)
                paper.frame = NSRect(x: 24, y: 334, width: frame.width - 48, height: frame.height - 366)
        paper.borderType = .bezelBorder
        paper.hasVerticalScroller = true
        paper.autohidesScrollers = true
        editor.frame = NSRect(origin: .zero, size: paper.contentSize)
        editor.minSize = NSSize(width: 0, height: paper.contentSize.height)
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: paper.contentSize.width, height: .greatestFiniteMagnitude)
        editor.textContainerInset = NSSize(width: 12, height: 14)
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.allowsUndo = true
        editor.string = ""
        editor.font = .systemFont(ofSize: 19)
        editor.setAccessibilityLabel("Notes")
        editor.delegate = self
        paper.documentView = editor
        addSubview(paper)

    }
    required init?(coder: NSCoder) { fatalError() }
    var state: Record {
        ["key": window?.isKeyWindow == true, "editor_focus": window?.firstResponder === editor,
         "length": editor.string.utf8.count, "edits": edits]
    }
    func textDidChange(_ notification: Notification) {
        guard running else { return }
        guard eligible(), editor.string.utf8.count <= 650 else { exit(40) }
        edits += 1
        audit.write("edit", state)
    }
    func windowDidResignKey(_ n: Notification) { if running { exit(34) } }
    func windowDidMove(_ n: Notification) { if running { exit(35) } }
    func windowWillClose(_ n: Notification) { exit(37) }
    func represent(_ name: String) {
        guard let window else { exit(38) }
        let id = "urn:takeoff-motion:" + name
        window.representedURL = URL(string: id)
        window.setAccessibilityDocument(id)
        guard window.representedURL?.absoluteString == id, window.accessibilityDocument() == id,
              window.title == "Takeoff Notebook" else { exit(39) }
    }
    func ready() {
        guard let window, eligible() else { fail("Foreground preflight.") }
        let now = ProcessInfo.processInfo.systemUptime
        if launchedAt == nil { launchedAt = now }
        let focus = NSApp.isActive && window.isKeyWindow && window.isVisible &&
            NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid()
        guard focus && now - launchedAt! > 0.28 else {
            if now - launchedAt! > 1.8 { fail("Could not activate the generated editor.") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { self.ready() }
            return
        }
        if options.changeDocument { represent("first") }
        guard window.makeFirstResponder(editor), window.firstResponder === editor else { exit(31) }
        window.displayIfNeeded()
        running = true
        audit.start = ProcessInfo.processInfo.systemUptime
        let scene = window.convertToScreen(orbit.convert(orbit.bounds, to:nil))
        audit.write("ready",["pid": getpid(), "window_id": window.windowNumber,
                      "width":window.frame.width,"height":window.frame.height,
                      "direction":options.direction,"scene_x":scene.minX-window.frame.minX,
                      "scene_y":window.frame.maxY-scene.maxY],publish:true)
        orbit.callback = { [weak self] point in
            guard let self, self.running else { return }
            self.audit.write("draw", ["x":point.x, "y":point.y])
        }
        let tick = Timer(timeInterval: 1/30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.advance() }
        }
        timers.append(tick)
        RunLoop.main.add(tick, forMode:.common)
    }
    private var replaced = false
    private func advance() {
        guard running, eligible(), let w=window, w.isKeyWindow, w.isMainWindow,
              w.isVisible, w.firstResponder === editor, w.attachedSheet == nil,
              NSApp.modalWindow == nil, NSApp.isActive else { exit(36) }
        let phase = ProcessInfo.processInfo.systemUptime - audit.start
        orbit.phase = phase
        orbit.needsDisplay = true
        if options.changeDocument && !replaced && edits >= 33 {
            replaced = true
            represent("second")
            audit.write("document", state)
        }
        if phase > options.duration {
            running = false
            for timer in timers {timer.invalidate()}
            // No text is recorded outside the fixed synthetic source.
            let expected = MotionText.paragraph
            let actual = editor.string
            audit.write("summary", state.merging(["complete":actual == expected,
                  "prefix":expected.hasPrefix(actual) && !actual.isEmpty,
                  "redirect":actual.hasSuffix(MotionText.redirect) &&
                     expected.hasPrefix(String(actual.dropLast(MotionText.redirect.count)))]){_,v in v}, publish:true)
            try? audit.file.synchronize()
            NSApp.terminate(nil)
        }
    }
}

enum MotionText {
    static let paragraph = "Riverside garden notes. Volunteers measured the north trail before breakfast. The four new plots along the path will need mulch and fresh seeds before planting. A second group mapped the irrigation line beside the walkway and marked two leaks. The garden team will review costs and choose a repair date after the next meeting."
    static let redirect = "End of section."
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
