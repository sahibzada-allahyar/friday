// Run with Tests/test-native-targets.sh. Only the synthetic receiver window is captured.
import Cocoa

// This test is foreground-only. Supervise it with an idle, unlocked desktop.
// No permissions are requested, and no external target identifier is accepted.
func allowed() -> Bool {
    guard let mode = CommandLine.arguments.dropFirst().first, ["--supervised", "--supervised-aligned"].contains(mode),
        let session = CGSessionCopyCurrentDictionary() as? [String: Any],
        session[kCGSessionOnConsoleKey as String] as? Bool == true,
        session[kCGSessionLoginDoneKey as String] as? Bool == true,
        session[kCGSessionUserIDKey as String] as? UInt32 == getuid(),
        session["CGSSessionScreenIsLocked"] as? Bool != true,
        CGDisplayIsAsleep(CGMainDisplayID()) == 0
    else { return false }
    return AXIsProcessTrusted() && CGPreflightPostEventAccess() && CGPreflightScreenCaptureAccess()
}
let ownedInputTag: Int64 = 0x54_414b_454f_4646
struct Info: Codable {
    let pid: pid_t
    let window: Int
    let safe: Bool
    let tick: Double
    let rect: CGRect
    let interior: CGRect
    let points: [CGPoint]
    let mode, changed: String
    let events: [String]
    let times: [Double]
    let raw: Int
    let moves: Int
}
func tick() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }

#if TARGET_RECEIVER

@MainActor final class Word: NSButton {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        bounds.fill()
        let style: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 21, weight: .semibold), .foregroundColor: NSColor.black,
        ]
        let size = (title as NSString).size(withAttributes: style)
        (title as NSString).draw(
            at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: style)
    }
}
@MainActor final class Square: NSButton {
    override func draw(_ dirtyRect: NSRect) {
        NSColor(srgbRed: 1, green: 0.57, blue: 0.08, alpha: 1).setFill()
        bounds.fill()
    }
}
@MainActor final class Canvas: NSView {
    var amber = true
    var faded = false
    var receive: (String) -> Void = { _ in }
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        (amber
            ? (faded
                ? NSColor(srgbRed: 0.61, green: 0.29, blue: 0.03, alpha: 1)
                : NSColor(srgbRed: 1, green: 0.56, blue: 0.04, alpha: 1)) : NSColor.darkGray).setFill()
        bounds.fill()
    }
    override func mouseDown(with e: NSEvent) { receive("down") }
    override func mouseDragged(with e: NSEvent) { receive("drag") }
    override func mouseUp(with e: NSEvent) { receive("up") }
    override func rightMouseDown(with e: NSEvent) { receive("right-down") }
    override func rightMouseUp(with e: NSEvent) { receive("right-up") }
}
@MainActor final class EdgeWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func constrainFrameRect(_ rect: NSRect, to screen: NSScreen?) -> NSRect { rect }
}
@main @MainActor final class Receiver: NSView {
    let centers = [
        CGPoint(x: 151, y: 345), CGPoint(x: 524, y: 237), CGPoint(x: 344, y: 121), CGPoint(x: 208, y: 221),
        CGPoint(x: 590, y: 342),
    ]
    let button = Word(title: "Advance", target: nil, action: nil)
    let check = NSButton(checkboxWithTitle: "Ribbons", target: nil, action: nil)
    let square = Square(title: "Next tile", target: nil, action: nil)
    let duplicate = Square(title: "Alternate", target: nil, action: nil)
    let other = Word(title: "Alternate", target: nil, action: nil)
    let canvas = Canvas(), cover = Canvas()
    let status = NSTextField(labelWithString: "Controlled receiver")
    var monitor: Any?
    var mode = "", changed = ""
    var raw = 0, moves = 0
    var events = [String](), times = [Double]()
    var first = 0.0

    func layout(_ item: NSView, at i: Int, wide: Bool = false) {
        let c = centers[i]
        let (w, h): (CGFloat, CGFloat) = wide ? (174, 32) : (57, 57)
        item.frame = CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h).integral
    }
    func setup() {
        for item in [button, check, other, square, duplicate] {
            item.target = self
            item.action = #selector(press(_:))
            item.refusesFirstResponder = true
        }
        for b in [button, other, check] { b.font = NSFont.systemFont(ofSize: 17) }
        square.isBordered = false
        duplicate.isBordered = false
        status.frame = NSRect(x: 50, y: 30, width: 600, height: 35)
        addSubview(status)
        canvas.receive = { [weak self] event in self?.record(event) }
        cover.receive = { [weak self] _ in self?.record("cover") }
        cover.amber = false
        cover.setAccessibilityElement(false)
        canvas.setAccessibilityElement(false)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [
            .keyDown, .keyUp, .leftMouseUp, .leftMouseDown, .leftMouseDragged, .rightMouseDown, .rightMouseUp,
            .scrollWheel, .otherMouseDown,
        ]) { [weak self] e in
            guard e.cgEvent?.getIntegerValueField(.eventSourceUserData) == ownedInputTag else { exit(3) }
            self?.raw += 1
            if e.type == .keyDown || e.type == .keyUp {
                guard self?.mode == "held", e.keyCode == 123 else { exit(3) }
                self?.record(e.type == .keyDown ? "key-down" : "key-up")
                return nil
            }
            return e
        }
    }
    func record(_ name: String) {
        events.append(name)
        times.append(tick())
        status.stringValue = "Last action \(name)  \(events.count)"
    }
    @objc func press(_ sender: NSButton) {
        if sender === square {
            record("tile\(moves)")
            if mode == "steady" { return }
            if (mode == "chain" || mode == "cancel-followup") && moves < 4 {
                moves += 1
                layout(square, at: moves)
            } else {
                square.isHidden = true
            }
        } else if sender === check {
            record(check.state == .on ? "checked" : "unchecked")
        } else if sender === button {
            record("button")
            button.title = "Complete"
        } else {
            record("decoy")
        }
    }
    func configure(_ identifier: String) {
        self.mode = identifier
        let mode = String(identifier.split(separator: "@")[0])
        changed = ""
        raw = 0
        moves = 0
        events = []
        times = []
        first = tick()
        for item in [button, check, square, other, duplicate, canvas, cover] as [NSView] {
            item.removeFromSuperview()
            item.isHidden = false
        }
        square.title = "Next tile"
        square.isEnabled = true
        button.title = "Advance"
        button.isEnabled = true
        other.title = "Alternate"
        check.state = .off
        canvas.amber = true
        status.stringValue = "Synthetic exercise   " + mode
        for item in [button, other, check] { layout(item, at: 0, wide: true) }
        for item in [square, duplicate, canvas] as [NSView] { layout(item, at: 0) }
        layout(duplicate, at: 2)
        cover.frame = button.frame.insetBy(dx: -15, dy: -15)
        switch mode {
        case "checkbox": addSubview(check)
        case "disabled", "native", "named", "cover", "late-cover", "late-disable", "late-same", "late-other",
            "late-empty", "cancel":
            if mode == "disabled" { button.isEnabled = false }
            addSubview(button)
            if mode == "cover" { addSubview(cover) }
        case "raw", "right", "double", "held", "pad", "pulse", "raw-pulse": addSubview(canvas)
        case "drag", "drag-pulse":
            canvas.frame = NSRect(x: 100, y: 187, width: 480, height: 209)
            addSubview(canvas)
        case "tile", "steady", "chain", "cancel-followup", "cancel-track", "move-track", "risk", "disabled-track",
            "ambiguous":
            if mode == "risk" { square.title = "Submit" }
            if mode == "disabled-track" { square.isEnabled = false }
            addSubview(square)
            if mode == "ambiguous" { addSubview(duplicate) }
        default: exit(4)
        }
        window?.displayIfNeeded()
    }
    // Replace the button after the probe has picked it. One decoy has identical text and geometry.
    func change(_ value: String) {
        switch mode {
        case "late-cover": addSubview(cover)
        case "late-disable": button.isEnabled = false
        case "late-other", "late-same", "late-empty":
            layout(button, at: 1, wide: true)
            if mode != "late-empty" {
                other.title = mode == "late-same" ? "Advance" : "Alternate"
                addSubview(other)
            }
        case "move-track":
            moves += 1
            layout(square, at: 1)
        default: exit(5)
        }
        changed = value
        window?.displayIfNeeded()
    }
    func publish(_ file: URL, _ w: NSWindow, _ display: NSScreen) {
        if let q = try? String(contentsOf: file.appendingPathExtension("request"), encoding: .utf8), !q.isEmpty,
            q != mode, q != changed
        {
            if q.hasPrefix("shift-") { change(q) } else { configure(q) }
        }
        // A passive animation must not count as a successful click.
        if mode.hasSuffix("pulse") {
            let toggled = Int((tick() - first) / 86) % 2 == 0
            if canvas.faded != toggled {
                canvas.faded = toggled
                canvas.needsDisplay = true
            }
        }
        // Oscillate before and after the input. Neither this clock nor the color responds to an event.
        let fields = mode.split(separator: "@")
        if fields.count == 3, let step = Double(fields[1]), let phase = Double(fields[2]) {
            let toggle = Int((tick() - first + phase) / step) % 2 == 0
            if fields[0] == "pulse" {
                if canvas.amber != toggle { canvas.amber = toggle; canvas.needsDisplay = true }
            } else if canvas.faded != toggle {
                canvas.faded = toggle
                canvas.needsDisplay = true
            }
        }
        let h = display.frame.maxY
        let frame = CGRect(x: w.frame.minX, y: h - w.frame.maxY, width: w.frame.width, height: w.frame.height)
        let middle = w.convertToScreen(convert(bounds, to: nil))
        let interior = CGRect(x: middle.minX, y: h - middle.maxY, width: middle.width, height: middle.height).insetBy(
            dx: 20, dy: 20)
        let ps = centers.map { p in
            let screen = w.convertPoint(toScreen: convert(p, to: nil))
            return CGPoint(x: screen.x, y: h - screen.y)
        }
        let s = Info(
            pid: getpid(), window: w.windowNumber,
            safe: w.isKeyWindow && w.isVisible && NSApp.isActive && w.attachedSheet == nil && NSApp.modalWindow == nil,
            tick: tick(), rect: frame, interior: interior, points: ps, mode: mode, changed: changed, events: events,
            times: times, raw: raw, moves: moves)
        do { try JSONEncoder().encode(s).write(to: file, options: .atomic) } catch { exit(2) }
    }
    static func main() {
        let a = CommandLine.arguments
        guard a.count == 4, Int32(a[2]) == getppid(), let uuid = UUID(uuidString: a[3]), allowed() else { exit(2) }
        let parent = getppid()
        let file = URL(fileURLWithPath: uuid.uuidString)
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        guard let display = NSScreen.screens.first else { exit(2) }
        let r = Receiver(frame: NSRect(x: 0, y: 0, width: 740, height: 440))
        let atOrigin = a[1] == "--supervised-aligned"
        let w = EdgeWindow(contentRect: r.bounds, styleMask: atOrigin ? .borderless : .titled, backing: .buffered, defer: false, screen: display)
        w.title = "Exercise " + uuid.uuidString
        w.backgroundColor = .white
        w.isMovable = false
        w.contentView = r
        r.setup()
        if atOrigin {
            w.setFrameTopLeftPoint(CGPoint(x: display.frame.minX, y: display.frame.maxY))
            guard display.frame.contains(w.frame), w.frame.minX == 0, w.frame.maxY == display.frame.maxY else { exit(2) }
        } else {
            w.setFrameTopLeftPoint(CGPoint(x: display.visibleFrame.minX + 98, y: display.visibleFrame.maxY - 120))
            guard display.visibleFrame.contains(w.frame) else { exit(2) }
        }
        w.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        let deadline = tick() + 60000
        Timer.scheduledTimer(withTimeInterval: 0.006, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let display = NSScreen.screens.first, parent == getppid(), tick() < deadline,
                    !FileManager.default.fileExists(atPath: file.appendingPathExtension("done").path)
                else { exit(0) }
                r.publish(file, w, display)
            }
        }
        app.run()
    }
}

#else

@main @MainActor final class Probe {
    let child = Process(), drive = Drive(), sight = Sight()
    let uuid = UUID().uuidString
    var file: URL { URL(fileURLWithPath: uuid) }
    let physical = NSEvent.mouseLocation
    var first: Info?
    var abort = false
    var failed = 0, trials = 0
    var guardTimer: Timer?
    func state() -> Info? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Info.self, from: data)
    }
    func current() -> Info? {
        guard !abort, child.isRunning, let s = state(), s.pid == child.processIdentifier,
            drive.frontPID == child.processIdentifier, drive.activePID == child.processIdentifier,
            s.safe, s.window > 0, s.points.count == 5, tick() - s.tick < 340, physical == NSEvent.mouseLocation,
            first == nil || (first?.rect == s.rect && first?.window == s.window && first?.points == s.points),
            let display = NSScreen.screens.first
        else { return nil }
        for p in s.points {
            let q = CGPoint(x: p.x, y: display.frame.maxY - p.y)
            guard s.interior.contains(p), NSWindow.windowNumber(at: q, belowWindowWithWindowNumber: 0) == s.window
            else { return nil }
        }
        return s
    }
    func checked() throws -> Info {
        guard let s = current(), allowed(), let win = AX.focused(s.pid),
            AX.value(win, kAXTitleAttribute) as? String == "Exercise " + uuid,
            AX.frame(win) == s.rect, AX.value(win, kAXModalAttribute) as? Bool != true,
            AX.at(s.points[0]).0 == s.pid
        else { throw Problem("Guarded receiver unavailable") }
        if let f = sight.latest, f.rect != s.rect { throw Problem("Capture dimensions differ") }
        return s
    }
    func request(_ q: String) throws {
        try Data(q.utf8).write(to: file.appendingPathExtension("request"), options: .atomic)
    }
    // The action is suspended at onPointer until the other process confirms the injected change.
    func change(_ mode: String) -> Bool {
        let q = "shift-" + mode
        guard current() != nil else { return false }
        do { try request(q) } catch { return false }
        let end = tick() + 200
        while tick() < end {
            if let s = current(), s.changed == q {
                usleep(55000)
                return current() != nil
            }
            usleep(2000)
        }
        return false
    }
    // Never pin a pre-trial CVPixelBuffer across tracking. The stream uses a bounded queue.
    func trial(_ identifier: String, op: String) async throws {
        let mode = String(identifier.split(separator: "@")[0])
        let configured = try checked()
        let last = sight.latest?.number ?? -1
        try request(identifier)
        for _ in 0..<70 {
            if state()?.mode == identifier, sight.latest?.number != last { break }
            try await delay(8)
        }
        try await delay(110)
        let initial = try checked()
        guard initial.mode == identifier, initial.events.isEmpty, let before = sight.latest?.number,
            sight.latest?.rect == configured.rect, sight.error == nil
        else { throw Problem("No valid receiver observation") }
        let p = initial.points[0]
        var ocrBefore = -1
        var ocrAfter = -1
        let hit = AX.labels(initial.pid, rect: initial.rect).first(where: {
            $0.name == "Advance" && $0.rect.contains(p)
        })
        if op == "hit", let hit {
            ocrBefore = await Task.detached { [sight] in sight.latest?.displays(hit) == true }.value ? 1 : 0
        }
        let tracking = op == "track"
        let seen = sight.latest?.target(color: "orange", inside: initial.interior)
        if tracking, let seen, !initial.points.contains(where: { hypot($0.x - seen.x, $0.y - seen.y) < 5 }) {
            throw Problem("Unexpected color target")
        }
        let needs = mode.hasPrefix("late-") || mode == "move-track" || mode.hasPrefix("cancel")
        var injected = false
        var canceled = 0.0
        var pointer = 0
        var count = -1
        var unconfirmed = false
        drive.onPointer = { [self] pt, clicked in
            if clicked { pointer += 1 }
            if current() == nil {
                abort = true
                withUnsafeCurrentTask { $0?.cancel() }
                return
            }
            guard needs, !injected, clicked == (mode == "cancel-followup") else { return }
            if mode.hasPrefix("cancel") {
                canceled = tick()
                withUnsafeCurrentTask { $0?.cancel() }
                injected = true
            } else {
                injected = change(mode)
            }
        }
        drive.log = { evt, j in
            if evt == "tracking_end" { count = j["clicks"] as? Int ?? -1 }
            if evt == "tracking_unconfirmed" { unconfirmed = true }
        }
        _ = try checked()
        drive.resetPointer()
        let previous = drive.lastDispatch
        let start = tick()
        let action = Task { @MainActor in
            if tracking {
                let seconds = mode == "chain" || mode == "cancel-followup" ? 2 : 1
                try await drive.track("orange", seconds: seconds, sight: sight)
            } else if op == "held" {
                try await drive.press("left", ms: 500, target: KeyboardTarget.read(initial.pid))
            } else if op == "drag" {
                try await drive.drag(p, initial.points[1])
            } else {
                try await drive.click(p, op: op, expected: op == "hit" ? "Advance" : nil)
            }
        }
        if op == "held" {
            for _ in 0..<50 {
                if state()?.events == ["key-down"] { break }
                try await delay(4)
            }
            _ = try checked()
            // Simulate the controller clearing its selection before canceling.
            // Cleanup must still address the original receiver exactly once.
            action.cancel()
            drive.activePID = 0
            drive.release()
            drive.activePID = initial.pid
        }
        var outcome = "returned"
        do { try await action.value } catch is CancellationError { outcome = "canceled" } catch let e as Problem {
            outcome = e.why
        }
        let end = tick()
        let dispatched = drive.lastDispatch != previous
        drive.onPointer = { _, _ in }
        try await delay(200)
        let final = try checked()
        guard final.mode == identifier, let after = sight.latest, sight.error == nil else {
            throw Problem("Lost guarded frames")
        }
        if mode == "late-cover", let hit {
            ocrAfter = await Task.detached { after.displays(hit) }.value ? 1 : 0
        }
        let complete = outcome == "returned"
        let accepted = dispatched && complete
        let refused = !dispatched && !complete && pointer == 0 && final.events.isEmpty && final.raw == 0
        let tracked = accepted && count == final.events.count && !unconfirmed
        let missed = dispatched && outcome.contains("sent without confirmation")
        let acted = final.events == ["down", "up"]
        let dragged = final.events.first == "down" && final.events.contains("drag") && final.events.last == "up"
        let aligned = initial.rect.origin == .zero
        let skipped = refused && outcome.contains("Cannot safely aim")
        var pass: Bool
        switch mode {
        case "native", "named": pass = accepted && final.events == ["button"]
        case "checkbox": pass = accepted && final.events == ["checked"]
        case "tile": pass = tracked && final.events == ["tile0"]
        case "move-track": pass = tracked && final.events == ["tile1"]
        case "chain": pass = tracked && final.events == (0...4).map { "tile\($0)" }
        case "steady": pass = dispatched && !complete && unconfirmed && final.events == ["tile0"]
        case "cancel", "cancel-track": pass = refused && outcome == "canceled"
        case "cancel-followup": pass = outcome == "canceled" && final.events == ["tile0"]
        case "held":
            pass = outcome == "canceled" && final.raw == 2 && final.events == ["key-down", "key-up"]
        case "double":
            pass = aligned ? (missed && final.raw == 4 && final.events == ["down", "up", "down", "up"]) : skipped
        case "right":
            pass = aligned ? (missed && final.raw == 2 && final.events == ["right-down", "right-up"]) : skipped
        case "raw", "raw-pulse":
            // The receiver never intentionally changes the clicked area. Never report an undelivered press.
            pass = aligned ? (missed && final.raw == 2 && acted) : skipped
        case "drag", "drag-pulse":
            pass = aligned ? (missed && final.raw >= 3 && dragged) : skipped
        case "pad", "pulse":
            pass = aligned ? (dispatched && !complete && unconfirmed && count <= 0 && final.raw == 2 && acted) : skipped
        default: pass = refused
        }
        if needs { pass = pass && injected }
        if canceled > 0 { pass = pass && final.times.allSatisfy { $0 <= canceled } }
        if tracking { pass = pass && ((seen != nil) == (mode != "ambiguous")) }
        if op == "hit" { pass = pass && (mode == "cover" ? ocrBefore != 1 : ocrBefore == 1) }
        if mode == "late-cover" { pass = pass && ocrAfter == 0 }
        trials += 1
        if !pass { failed += 1 }
        print(
            identifier, pass ? "PASS" : "FAIL", String(format: "%.2f ms", end - start), outcome,
            "raw", final.raw, "actions", final.events, "received ms", final.times.map { (($0 - start) * 100).rounded() / 100 },
            "confirmed", count, "frames", after.number - before)
    }
    static let plan: [(String, String)] = {
        var cases = [(String, String)]()
        func include(_ op: String, _ names: [String]) { cases += names.map { ($0, op) } }
        include("click", ["native", "checkbox", "disabled", "cancel", "raw"])
        include("hit", ["named", "cover", "late-cover", "late-disable", "late-other", "late-same", "late-empty"])
        include("track", ["tile", "move-track", "disabled-track", "risk", "ambiguous", "steady", "pad",
                          "pulse", "cancel-track", "cancel-followup", "chain"])
        for mode in ["held", "right", "double", "drag"] { include(mode, [mode]) }
        include("click", ["raw-pulse"])
        include("drag", ["drag-pulse"])
        for step in [220, 400] {
            for phase in [0, step/4, step/2, step*3/4] {
                include("click", ["raw-pulse@\(step)@\(phase)"])
                include("drag", ["drag-pulse@\(step)@\(phase)"])
            }
        }
        for step in [260, 330] { include("track", ["pulse@\(step)@0"]) }
        return cases
    }()
    func run() async throws {
        guard let d = NSScreen.screens.first else { throw Problem("No primary display") }
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
            .deletingLastPathComponent().appendingPathComponent("Receiver")
        child.arguments = [CommandLine.arguments[1], String(getpid()), uuid]
        try child.run()
        defer {
            guardTimer?.invalidate()
            sight.stop()
            try? Data().write(to: file.appendingPathExtension("done"))
        }
        drive.activePID = child.processIdentifier
        drive.protectedPID = child.processIdentifier
        drive.displayBounds = screenRect(d)
        drive.pace = .fast
        for _ in 0..<40 {
            if state()?.safe == true, drive.frontPID == drive.activePID { break }
            try await delay(50)
        }
        try await delay(160)
        let known = try checked()
        first = known
        drive.protectedRect = known.interior
        print("Native target tests", ISO8601DateFormatter().string(from: Date()))
        guardTimer = Timer.scheduledTimer(withTimeInterval: 0.096, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.current() == nil || !allowed() {
                    self.abort = true
                    self.drive.activePID = 0
                    self.sight.stop()
                }
            }
        }
        try await sight.start(window: CGWindowID(known.window))
        for _ in 0..<60 {
            if let frame = sight.latest, frame.rect == known.rect { break }
            try await delay(15)
        }
        guard sight.latest?.rect == known.rect, !abort else { throw Problem("No valid controlled capture") }
        for (mode, op) in Self.plan { try await trial(mode, op: op) }
        print("Passed", trials - failed, "of", trials, "activation and refusal checks.")
        print("An unconfirmed raw gesture is a safety check. Inspect receiver actions for delivery.")
    }
    static func main() {
        guard CommandLine.arguments.count == 2, allowed() else {
            print("Preflight failed. No UI.")
            exit(2)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let test = Probe()
            do { try await test.run() } catch {
                print("Aborted", error.localizedDescription)
                exit(2)
            }
            try? await delay(130)
            exit(test.failed == 0 && !plan.isEmpty && test.trials == plan.count ? 0 : 1)
        }
        app.run()
    }
}

#endif
