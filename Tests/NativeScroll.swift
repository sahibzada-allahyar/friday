// Run via test-native-scroll.sh. Two temporary processes share synthetic geometry and offsets only.
import Cocoa

private struct State: Codable {
    let pid: pid_t
    let window: Int
    let frame: CGRect
    let centers: [CGPoint]
    let offsets, travel: [CGFloat]
    let key, otherKey, safe: Bool
    let command: String
    let time: Double
}

private func preflight() -> Bool {
    guard CommandLine.arguments.dropFirst().first == "--supervised",
          let session = CGSessionCopyCurrentDictionary() as? [String: Any],
          session[kCGSessionOnConsoleKey as String] as? Bool == true,
          session[kCGSessionLoginDoneKey as String] as? Bool == true,
          session[kCGSessionUserIDKey as String] as? UInt32 == getuid(),
          CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { return false }
    return AXIsProcessTrusted() && CGPreflightPostEventAccess()
}

#if SCROLL_RECEIVER
private final class Canvas: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        for row in 0..<60 {
            ("Custom row \(row)" as NSString).draw(at: NSPoint(x: 12, y: 12 + 19 * row), withAttributes: nil)
        }
    }
}

@main @MainActor private final class Receiver: NSView {
    let left = NSScrollView(frame: NSRect(x: 20, y: 355, width: 415, height: 184))
    let outer = NSScrollView(frame: NSRect(x: 470, y: 319, width: 440, height: 220))
    let inner = NSScrollView(frame: NSRect(x: 14, y: 15, width: 380, height: 141))
    let unknown = NSScrollView(frame: NSRect(x: 20, y: 65, width: 415, height: 162))
    let other = NSScrollView(frame: NSRect(x: 20, y: 355, width: 415, height: 184))
    var panes: [NSScrollView] { [left, inner, outer, unknown, other] }
    var sibling: NSWindow?
    var command = ""
    var monitor: Any?

    func paper(_ height: Int) -> NSTextView {
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 355, height: height))
        text.isEditable = false
        text.isVerticallyResizable = false
        text.string = (0..<(height / 18)).map { "Test row \($0)" }.joined(separator: "\n")
        return text
    }

    func configure() {
        let container = Canvas(frame: NSRect(x: 0, y: 0, width: 414, height: 952))
        container.addSubview(inner)
        left.documentView = paper(1276)
        inner.documentView = paper(1067)
        outer.documentView = container
        unknown.documentView = Canvas(frame: NSRect(x: 0, y: 0, width: 392, height: 1304))
        other.documentView = paper(1276)
        for pane in panes {
            pane.hasVerticalScroller = true
            pane.autohidesScrollers = false
        }
        left.scrollerStyle = .legacy
        [left, outer, unknown].forEach { addSubview($0) }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]) { _ in exit(2) }
    }

    func publish(_ file: URL, _ w: NSWindow, _ display: NSScreen) {
        if let change = try? String(contentsOf: file.appendingPathExtension("request"), encoding: .utf8), change != command {
            command = change
            switch change {
            case "nudge":
                left.contentView.scroll(to: CGPoint(x: 0, y: 55))
                left.reflectScrolledClipView(left.contentView)
            case "replace":
                left.documentView = paper(1276)
                left.layoutSubtreeIfNeeded()
            case "sibling":
                let new = NSWindow(contentRect: bounds, styleMask: .titled, backing: .buffered, defer: false)
                new.title = "Second test window"
                new.isMovable = false
                new.contentView!.addSubview(other)
                new.setFrame(w.frame, display: true)
                sibling = new
                new.makeKeyAndOrderFront(nil)
            default: exit(2)
            }
        }
        let h = display.frame.maxY
        let frame = CGRect(x: w.frame.minX, y: h - w.frame.maxY, width: w.frame.width, height: w.frame.height)
        let points = panes.prefix(4).map { pane in
            let p = CGPoint(x: pane.bounds.midX, y: pane.bounds.midY)
            let screen = w.convertPoint(toScreen: pane.convert(p, to: nil))
            return CGPoint(x: screen.x, y: h - screen.y)
        }
        let state = State(pid: getpid(), window: w.windowNumber, frame: frame, centers: points,
            offsets: panes.map { $0.contentView.bounds.minY },
            travel: panes.map { ($0.documentView?.frame.height ?? 0) - $0.contentView.bounds.height },
            key: w.isKeyWindow, otherKey: sibling?.isKeyWindow ?? false,
            safe: NSApp.isActive && w.isVisible && w.attachedSheet == nil && NSApp.modalWindow == nil,
            command: command, time: ProcessInfo.processInfo.systemUptime)
        do { try JSONEncoder().encode(state).write(to: file, options: .atomic) } catch { exit(2) }
    }

    static func main() {
        let args = CommandLine.arguments
        guard preflight(), args.count == 4, Int32(args[2]) == getppid(), let uuid = UUID(uuidString: args[3]) else { exit(2) }
        let parent = getppid()
        let file = URL(fileURLWithPath: uuid.uuidString)
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        guard let display = NSScreen.screens.first else { exit(2) }
        let view = Receiver(frame: NSRect(x: 0, y: 0, width: 935, height: 610))
        let w = NSWindow(contentRect: view.bounds, styleMask: .titled, backing: .buffered, defer: false, screen: display)
        w.title = "Scroll check " + uuid.uuidString
        w.isMovable = false
        w.contentView = view
        view.configure()
        w.setFrameTopLeftPoint(CGPoint(x: display.visibleFrame.minX + 80, y: display.visibleFrame.maxY - 95))
        guard display.visibleFrame.contains(w.frame) else { exit(2) }
        w.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        let deadline = ProcessInfo.processInfo.systemUptime + 14
        Timer.scheduledTimer(withTimeInterval: 0.008, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let display = NSScreen.screens.first, parent == getppid(), ProcessInfo.processInfo.systemUptime < deadline,
                      !FileManager.default.fileExists(atPath: file.appendingPathExtension("done").path) else { exit(0) }
                view.publish(file, w, display)
            }
        }
        app.run()
    }
}
#else
@main @MainActor private final class Probe {
    let child = Process(), drive = Drive()
    let uuid = UUID().uuidString
    var file: URL { URL(fileURLWithPath: uuid) }
    let cursor = NSEvent.mouseLocation
    var initial: State?
    var failures = 0

    func state() -> State? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(State.self, from: data)
    }

    func checked(_ point: CGPoint? = nil, sibling: Bool = false) throws -> State {
        let pid = child.processIdentifier
        guard child.isRunning, preflight(), NSEvent.mouseLocation == cursor, drive.frontPID == pid,
              let s = state(), s.pid == pid, s.safe, s.offsets.count == 5, s.centers.count == 4,
              ProcessInfo.processInfo.systemUptime - s.time < 0.32, sibling ? s.otherKey : s.key
        else { throw Problem("Lost the controlled receiver.") }
        if sibling { return s }
        guard s.window > 0, initial == nil || initial?.window == s.window,
              let win = AX.focused(pid), AX.value(win, kAXTitleAttribute) as? String == "Scroll check " + uuid,
              AX.frame(win) == s.frame, initial == nil || initial?.frame == s.frame,
              AX.value(win, kAXModalAttribute) as? Bool != true else { throw Problem("Unexpected test window.") }
        if let point {
            let p = CGPoint(x: point.x, y: NSScreen.screens[0].frame.maxY - point.y)
            guard s.frame.insetBy(dx: 4, dy: 4).contains(point),
                  NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0) == s.window,
                  AX.at(point).0 == pid else { throw Problem("Test point is covered.") }
        }
        return s
    }

    // Interpose only on the user's visible pointer callback, between selection and write.
    func interpose(_ change: String) -> Bool {
        if change == "cancel" {
            withUnsafeCurrentTask { $0?.cancel() }
            return true
        }
        do { try Data(change.utf8).write(to: file.appendingPathExtension("request"), options: .atomic) }
        catch { return false }
        let until = clockMS() + 320
        while clockMS() < until {
            if let s = state(), s.command == change, change != "sibling" || s.otherKey { return true }
            usleep(2000)
        }
        return false
    }

    func trial(_ id: String, _ index: Int, _ n: Int, change: String = "") async throws {
        let s = try checked()
        let p = index < 0 ? CGPoint(x: s.frame.minX + 570, y: s.frame.maxY - 130) : s.centers[index]
        _ = try checked(p)
        try await drive.move(p)
        let before = try checked(p)
        let previous = drive.lastDispatch
        var injected = change.isEmpty
        drive.onPointer = { [self] _, _ in
            if !injected { injected = interpose(change) }
        }
        let start = clockMS()
        var completed = false
        let task = Task { @MainActor in try await drive.scroll(n) }
        do { try await task.value; completed = true }
        catch is CancellationError {}
        catch is Problem {}
        let elapsed = clockMS() - start
        drive.onPointer = { _, _ in }
        try await delay(75)
        let after = try checked(sibling: change == "sibling")
        var goal = before.offsets
        let document = index == 0 || index == 1
        if document && change.isEmpty { goal[index] = min(before.travel[index], max(0, goal[index] - Double(n))) }
        if change == "nudge" { goal[0] = 55 }
        if change == "replace" { goal[0] = 0 }
        let expected = document && change.isEmpty && goal != before.offsets
        let actual = drive.lastDispatch != previous
        let correct = zip(after.offsets, goal).allSatisfy { abs($0 - $1) <= 1 }
        let pass = injected && completed == expected && actual == expected && correct
        print(id, index, pass ? "PASS" : "FAIL", String(format: "%.2f", elapsed), "ms", "expected", goal, "received", after.offsets)
        if !pass { failures += 1 }
    }

    func run() async throws {
        guard let display = NSScreen.screens.first else { throw Problem("No display.") }
        print("Native scroll", ISO8601DateFormatter().string(from: Date()))
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
            .deletingLastPathComponent().appendingPathComponent("Receiver")
        child.arguments = ["--supervised", String(getpid()), uuid]
        try child.run()
        defer { try? Data().write(to: file.appendingPathExtension("done")) }
        drive.activePID = child.processIdentifier
        drive.protectedPID = drive.activePID
        drive.displayBounds = screenRect(display)
        drive.pace = .fast
        for _ in 0..<40 {
            if state()?.key == true && drive.frontPID == drive.activePID { break }
            try await delay(40)
        }
        try await delay(200)
        initial = try checked()
        drive.protectedRect = initial?.frame
        for pane in [0, 1] {
            for (name, delta) in [("top", 45), ("down", -173), ("reverse", 58), ("bottom", -1490), ("end", -275), ("return", 1500)] {
                try await trial(name, pane, delta)
            }
        }
        try await trial("unmeasurable", 3, -400)
        try await trial("blank", -1, -150)
        for c in ["cancel", "nudge", "replace", "sibling"] { try await trial(c, 0, -130, change: c) }
        print("Passed", 18 - failures, "of 18")
    }

    static func main() {
        guard CommandLine.arguments.count == 2, preflight() else { print("Preflight failed. No test started."); exit(2) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let test = Probe()
            do { try await test.run() } catch { print("Aborted", error.localizedDescription); exit(2) }
            try? await delay(120)
            exit(test.failures == 0 ? 0 : 1)
        }
        app.run()
    }
}
#endif
