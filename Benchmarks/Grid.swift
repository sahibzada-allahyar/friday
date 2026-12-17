// A standalone visual target benchmark. Deliberately has no link to Takeoff.
// Build: swiftc -O Benchmarks/Grid.swift -o "/tmp/Takeoff Grid"
import AppKit
import Foundation

typealias Record = [String: Any]

func encoded(_ record: Record) -> Data {
    var line = try! JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
    line.append(10)
    return line
}

func usage(_ error: String? = nil) -> Never {
    let message = """
    Usage: "Takeoff Grid" [--duration 60] [--delay 5] [--log /path/to/new-run.jsonl]
    Durations are in seconds. The log must be a new file. Click the blue square.
    Only real window events count. The app exits at the end of the run.

    """
    FileHandle.standardError.write(Data(((error.map { $0 + "\n" } ?? "") + message).utf8))
    exit(error == nil ? 0 : 2)
}

struct Options {
    var duration: Double = 60
    var delay: Double = 5
    var logURL = URL(fileURLWithPath: "grid-\(UUID().uuidString).jsonl")
    #if CUSTOM_RECEIVER
    var trial: ViewTrial?
    init(seconds: Int, trial: ViewTrial) {
        self.trial = trial
        duration = Double(seconds)
        delay = 0
        logURL = URL(fileURLWithPath: "truth.jsonl")
    }
    #endif
    init() {
        var args = CommandLine.arguments.dropFirst().makeIterator()
        while let key = args.next() {
            if key == "--help" || key == "-h" { usage() }
            guard let value = args.next() else { usage("Missing value for \(key).") }
            switch key {
            case "--duration":
                guard let d = Double(value), (0.05...3600).contains(d) else {
                    usage("Duration must be between 0.05 and 3600 seconds.")
                }
                duration = d
            case "--delay":
                guard let d = Double(value), (0...300).contains(d) else {
                    usage("Delay must be between 0 and 300 seconds.")
                }
                delay = d
            case "--log":
                logURL = URL(fileURLWithPath: value)
            default: usage("Unexpected option \(key).")
            }
        }
        if FileManager.default.fileExists(atPath: logURL.path) { usage("Log already exists.") }
        if !FileManager.default.isWritableFile(atPath: logURL.deletingLastPathComponent().path) {
            usage("Log directory does not exist or is not writable.")
        }
    }
}

@MainActor
final class Board: NSView, NSWindowDelegate {
    let options: Options
    let side: CGFloat
    let step: CGFloat
    var deadline: Timer?
    var log = [Record]()
    var target: Int?
    var targetSince: TimeInterval?
    var started: TimeInterval?
    var finished = false
    var early = 0
    var misses = 0
    var reactions: [Double] = []
    var now: Double { ProcessInfo.processInfo.systemUptime }

    init(side: CGFloat, options: Options) {
        self.options = options
        self.side = side
        self.step = side / 16
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func ready() {
        guard let window, let screen = window.screen else { usage("No screen.") }
        let p = window.convertToScreen(convert(bounds, to: nil))
        let displayTop = NSScreen.screens[0].frame.maxY
        let metadata: Record = [
            "event": "ready", "pid": ProcessInfo.processInfo.processIdentifier,
            "window_id": window.windowNumber, "window_title": window.title,
            "board_x_pt": p.minX, "board_y_pt": displayTop - p.maxY,
            "side_pt": side, "backing_scale": screen.backingScaleFactor,
            "duration_s": options.duration, "delay_s": options.delay,
            "log": options.logURL.lastPathComponent,
            "utc": ISO8601DateFormatter().string(from: Date())
        ]
        FileHandle.standardOutput.write(encoded(metadata))
        log.append(metadata)
        let timer = Timer(fireAt: Date(timeIntervalSinceNow: options.delay), interval: 0, target: self,
                          selector: #selector(begin), userInfo: nil, repeats: false)
        deadline = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    #if PROBE_EVENTS
    // Optional observer test, compiled separately from timing trials.
    // By default the probe posts only to itself. SESSION_PROBE selects a guarded session post.
    var inputLog = [Record]()
    var inputObserver: Any?
    func prepareProbe() {
        window?.acceptsMouseMovedEvents = true
        inputObserver = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .mouseMoved]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let cg = event.cgEvent, cg.getIntegerValueField(.eventSourceUserData) == 0 else { return }
                let kind: String
                if event.type == .mouseMoved { kind = "move" }
                else if event.keyCode == 53 { kind = "escape" }
                else if event.keyCode == 0 || event.keyCode == 123 { kind = "key" }
                else { return }
                self.inputLog.append(["event": event.type == .keyUp ? "key_up" : "received",
                                      "kind": kind, "uptime_ms": self.now * 1000])
            }
            return event
        }
        let probes: [(Double, String)] = [(1.2, "escape"), (2.33, "escape"), (3.02, "escape"),
                                          (6.0, "move"), (9.0, "key")]
        for (offset, kind) in probes {
            DispatchQueue.main.asyncAfter(deadline: .now() + offset) { [weak self] in self?.postProbe(kind) }
        }
    }
    func postProbe(_ kind: String) {
        guard let w = window, w.isVisible, !finished,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid(),
              CGPreflightPostEventAccess() else {
            inputLog.append(["event": "skipped", "kind": kind, "uptime_ms": now * 1000])
            return
        }
        #if SESSION_PROBE
        guard NSApp.isActive, w.isKeyWindow, NSApp.keyWindow === w,
              w.occlusionState.contains(.visible), NSApp.modalWindow == nil else {
            inputLog.append(["event": "skipped", "kind": kind, "uptime_ms": now * 1000])
            return
        }
        #endif
        let source = CGEventSource(stateID: .privateState)
        let candidates: [CGEvent?]
        if kind == "move" {
            let center = CGPoint(x: w.frame.midX, y: NSScreen.screens[0].frame.maxY - w.frame.midY)
            candidates = [CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                                  mouseCursorPosition: center, mouseButton: .left)]
        } else {
            #if SESSION_PROBE
            let key: CGKeyCode = kind == "escape" ? 53 : 123 // Left arrow, no printable text
            #else
            let key: CGKeyCode = kind == "escape" ? 53 : 0
            #endif
            candidates = [true, false].map {CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: $0)}
        }
        inputLog.append(["event": "post", "kind": kind, "uptime_ms": now * 1000])
        for e in candidates.compactMap({ $0 }) {
            e.flags = []
            e.setIntegerValueField(.eventSourceUserData, value: 0)
            #if SESSION_PROBE
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid(),
                  NSApp.isActive, w.isKeyWindow else { return }
            e.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(getpid()))
            #if HOLD_KEYS
            if e.type == .keyUp {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.055) { [weak self] in
                    guard let self, let w = self.window, !self.finished else { return }
                    if NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid(),
                       NSApp.isActive, w.isKeyWindow {
                        e.post(tap: .cgSessionEventTap)
                    } else {
                        e.postToPid(getpid())
                    }
                }
                continue
            }
            #endif
            e.post(tap: .cgSessionEventTap)
            #else
            e.postToPid(getpid())
            #endif
        }
    }
    #endif

    @objc func begin() {
        guard !finished, started == nil else { return }
        advance()
        #if PROBE_EVENTS
        prepareProbe()
        #endif
        let timer = Timer(fireAt: Date(timeIntervalSinceNow: max(0, (started ?? now) + options.duration - now)), interval: 0,
                          target: self, selector: #selector(timeout), userInfo: nil, repeats: false)
        deadline = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func advance() {
        // The next cell is selected only after the current target has been hit.
        var cell = Int.random(in: 0..<(target == nil ? 256 : 255))
        if let prior = target, cell >= prior { cell += 1 }
        target = cell
        targetSince = nil
        needsDisplay = true
        displayIfNeeded()
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(srgbRed: 20/255, green: 26/255, blue: 36/255, alpha: 1).setFill()
        bounds.fill()
        NSColor(srgbRed: 81/255, green: 103/255, blue: 128/255, alpha: 1).setFill()
        for i in 0...16 {
            let pos = min(side - 1, CGFloat(i) * step)
            NSRect(x: pos, y: 0, width: 1, height: side).fill()
            NSRect(x: 0, y: pos, width: side, height: 1).fill()
        }
        guard let target else { return }
        let col = target % 16, row = target / 16
        NSColor(srgbRed: 57/255, green: 149/255, blue: 255/255, alpha: 1).setFill()
        let tile = NSRect(x: CGFloat(col)*step + 1, y: CGFloat(row)*step + 1,
                          width: step - 1, height: step - 1)
        var shape = "original"
        #if CUSTOM_RECEIVER
        // Substitute only after the third real hit. Every replacement
        // remains blue and occupies a different, randomly chosen cell.
        if reactions.count >= 3 {
            switch options.trial {
            case .shape: shape = "circle"
            case .tint: shape = "tint"
            case .resize: shape = "smaller"
            default: break
            }
        }
        #endif
        switch shape {
        case "circle": NSBezierPath(ovalIn: tile).fill()
        case "tint":
            NSColor(srgbRed: 18/255, green: 58/255, blue: 226/255, alpha: 1).setFill()
            tile.fill()
        case "smaller": tile.insetBy(dx: 5, dy: 5).fill()
        default: tile.fill()
        }
        // This is a draw timestamp. It includes compositor + display latency in reactions.
        if targetSince == nil {
            let t = now
            if started == nil { started = t }
            targetSince = t
            log.append(["event": "draw", "appearance": shape, "index": reactions.count, "col": col, "row": row,
                        "t_ms": (t - started!) * 1000, "uptime_s": t])
        }
    }

    override func mouseDown(with event: NSEvent) {
        let t = now
        guard !finished else { return }
        guard let start = started, let since = targetSince, let cell = target else {
            early += 1
            return
        }
        if t >= start + options.duration { timeout(); return }
        let point = convert(event.locationInWindow, from: nil)
        let col = Int(floor(point.x / step)), row = Int(floor(point.y / step))
        let hit = col == cell % 16 && row == cell / 16
        let reaction = (t - since) * 1000
        log.append(["event": hit ? "hit" : "miss", "index": reactions.count,
                    "t_ms": (t - start) * 1000, "reaction_ms": reaction,
                    "x_pt": point.x, "y_pt": point.y, "col": col, "row": row,
                    "uptime_s": t, "event_uptime_s": event.timestamp])
        if hit {
            reactions.append(reaction)
            advance()
        } else {
            misses += 1
        }
    }

    @objc func timeout() {
        finish("timer")
        NSApp.terminate(nil)
    }
    func windowWillClose(_ notification: Notification) {
        finish("closed")
        NSApp.terminate(nil)
    }
    func finish(_ reason: String) {
        guard !finished else { return }
        finished = true
        deadline?.invalidate()
        let elapsed = started.map { min(options.duration, max(0, now - $0)) } ?? 0
        let n = reactions.count
        var result: Record = [
            "event": "summary", "reason": reason, "duration_s": options.duration,
            "elapsed_s": elapsed, "hits": n, "misses": misses, "early_clicks": early,
            "clicks_per_minute": elapsed > 0 ? 60.0 * Double(n) / elapsed : 0.0
        ]
        if n + misses > 0 { result["hit_pct"] = Double(n) / Double(n + misses) * 100 }
        if n > 0 {
            let sorted = reactions.sorted()
            result["first_hit_ms"] = reactions[0]
            result["mean_reaction_ms"] = reactions.reduce(0, +) / Double(n)
            result["p50_reaction_ms"] = sorted[Int(ceil(0.50 * Double(n))) - 1]
            result["p95_reaction_ms"] = sorted[Int(ceil(0.95 * Double(n))) - 1]
        }
        if started == nil { result["reason"] = "no_draw" }
        log.append(result)
        // Publish target coordinates only when further clicks are impossible.
        var data = Data()
        for record in log { data.append(encoded(record)) }
        do { try data.write(to: options.logURL, options: .withoutOverwriting) }
        catch {
            FileHandle.standardError.write(Data("Could not write truth log: \(error)\n".utf8))
            exit(1)
        }
        #if PROBE_EVENTS
        if let inputObserver { NSEvent.removeMonitor(inputObserver) }
        let probeLog = options.logURL.deletingLastPathComponent().appendingPathComponent("input.jsonl")
        var model = Data()
        for record in inputLog { model.append(encoded(record)) }
        do { try model.write(to: probeLog, options: .withoutOverwriting) }
        catch { FileHandle.standardError.write(Data("Probe log unavailable.\n".utf8)) }
        #endif
        FileHandle.standardOutput.write(encoded(result))
    }
}

#if CUSTOM_RECEIVER
MainActor.assumeIsolated { CustomReceiver.run() }
#else
MainActor.assumeIsolated {
    let opts = Options()
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    guard let screen = NSScreen.main else { usage("No active desktop.") }
    let visible = screen.visibleFrame
    let side = min(560.0, floor(min(visible.width - 32, visible.height - 170) / 16) * 16)
    guard side >= 160 else { usage("Display too small.") }
    let board = Board(side: side, options: opts)
    let window = NSWindow(contentRect: board.bounds, styleMask: [.titled, .closable],
                          backing: .buffered, defer: false, screen: screen)
    window.title = "Takeoff Grid"
    window.contentView = board
    window.delegate = board
    window.isReleasedWhenClosed = false
    window.setFrameTopLeftPoint(NSPoint(x: floor(visible.midX - side / 2), y: visible.maxY - 124))
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    board.ready()
    app.run()
}
#endif
