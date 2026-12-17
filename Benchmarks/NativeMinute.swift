// ./Benchmarks/native-minute.sh --supervised balanced
// ./Benchmarks/native-minute.sh --supervised-app fast [path/to/testing/Takeoff.app]
// ./Benchmarks/native-minute.sh --supervised-view grid-smoke [path/to/testing/Takeoff.app]
// Supervise on a clear, idle desktop. The controller receives no target coordinates.
import AppKit
import Carbon

func ms() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
struct Window: Codable {
    let pid: pid_t, id: CGWindowID, frame: CGRect, board: CGRect
}
private struct Hit: Codable {
    let generation, cell: Int
    let draw, action: Double
}
private struct Result: Codable {
    let first: Double, hits: [Hit], finalDraw: Double
    let misses, raw: Int
}
func file(_ name: String) -> URL { URL(fileURLWithPath: name) }
func send<T: Encodable>(_ value: T, to name: String) throws {
    try JSONEncoder().encode(value).write(to: file(name), options: .atomic)
}
func read<T: Decodable>(_ name: String, as type: T.Type) -> T? {
    guard let data = try? Data(contentsOf: file(name)) else { return nil }
    return try? JSONDecoder().decode(type, from: data)
}

enum ViewTrial: String {
    case smoke = "grid-smoke", balanced = "grid-balanced", fast = "grid-fast"
    case gridStop = "grid-stop", gridShift = "grid-shift"
    case shape = "grid-shape", tint = "grid-tint", resize = "grid-size"
    case reverse = "draw-reverse", up = "draw-up", drawStop = "draw-stop", drawShift = "draw-shift"

    case pair = "draw-pair", decline = "draw-decline"
    case pairStop = "draw-pair-stop", pairSteer = "draw-pair-steer"

    var reviewed: Bool { [.pair, .decline, .pairStop, .pairSteer].contains(self) }
    var drawing: Bool { rawValue.hasPrefix("draw-") }
    var seconds: Int { self == .balanced || self == .fast ? 60 : self == .smoke ? 5 : 4 }
    var origin: CGPoint { self == .gridShift || self == .drawShift ? CGPoint(x: 37, y: 71) : .zero }
    var pace: Int {
        switch self {
        case .drawStop: return 0
        case .balanced, .reverse, .drawShift: return 1
        default: return 2
        }
    }
    var spec: [String: Any] {
        if reviewed {
            var events: [[String: Any]] = [
                ["at": 900, "text": "/stroke 740 300 190 810; 190 270 760 795"],
                ["at": 4100, "control": self == .decline ? "stop" : "approve"],
            ]
            if self == .pairStop {
                events.append(["at": 4600, "control": "stop"])
            } else if self == .pairSteer {
                events.append(["at": 4600, "text": "/stroke 250 750 750 750"])
                events.append(["at": 7500, "control": "stop"])
            }
            return ["events": events, "duration": self == .pairSteer ? 9200 : 7600, "pace": pace, "cloud": false]
        }
        var events: [[String: Any]]
        if drawing {
            let drag = self == .reverse ? "740 300 190 810" : self == .up ? "260 730 680 360" : "200 400 800 760"
            events = [["at": 900, "steps": ["drag " + drag]]]
        } else {
            let duration = self == .gridStop ? 15 : seconds
            events = [["at": 900, "text": "Keep clicking the moving blue square for \(duration) seconds"]]
        }
        if self == .gridStop || self == .drawStop {
            events.append(["at": drawing ? 1390 : 2600, "control": "stop"])
        }
        return ["events": events, "duration": drawing ? 4000 : seconds * 1000 + 2900, "pace": pace, "cloud": false]
    }
}

@MainActor func verifyActive(_ w: NSWindow) {
    guard NSApp.isActive, w.isKeyWindow, w.occlusionState.contains(.visible), w.attachedSheet == nil,
          NSApp.modalWindow == nil, NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid()
    else { exit(3) }
    // A scoped capture can create an AppKit sharing indicator attached to this window.
    for other in NSApp.windows where other !== w && other.isVisible {
        guard other.parent === w, NSStringFromClass(type(of: other)) == "NSLocalWindowSharingWindow",
              let controller = other.windowController,
              NSStringFromClass(type(of: controller)) == "NSLocalWindowSharingWindowController",
              other.attachedSheet == nil, !other.isKeyWindow, !other.isMainWindow, other.frame.size == CGSize(width: 66, height: 20),
              abs(other.frame.minX - w.frame.minX) == 6, abs(other.frame.maxY - w.frame.maxY) == 6
        else { exit(3) }
    }
}

#if NATIVE_RECEIVER
@MainActor private final class Tile: NSButton {
    weak var board: Board?
    override func draw(_ dirtyRect: NSRect) {
        let active = board?.cell == tag
        (active ? NSColor(srgbRed: 0.224, green: 0.584, blue: 1, alpha: 1)
                : NSColor(srgbRed: 0.078, green: 0.102, blue: 0.141, alpha: 1)).setFill()
        bounds.fill()
        if active, board?.drawn == nil { board?.drawn = ms() }
    }
}

@main @MainActor private final class Board: NSView {
    var tiles = [Tile](), hits = [Hit]()
    var drawn: Double?, start: Double?
    var cell: Int?, generation = 0, misses = 0, raw = 0
    var observer: Any?

    func setup() {
        for i in 0..<256 {
            let tile = Tile(title: "Tile", target: self, action: #selector(press(_:)))
            tile.tag = i
            tile.board = self
            tile.isBordered = false
            tile.refusesFirstResponder = true
            tile.frame = CGRect(x: 35 * (i % 16) + 1, y: 35 * (i / 16) + 1, width: 34, height: 34)
            addSubview(tile)
            tiles.append(tile)
        }
        observer = NSEvent.addLocalMonitorForEvents(matching: [
            .keyDown, .flagsChanged, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown,
            .scrollWheel, .otherMouseDown,
        ]) { [weak self] event in
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) == 0x54_414b_454f_4646 else { exit(3) }
            self?.raw += 1
            return event
        }
    }
    func advance() {
        // Pick the next cell only after activation. Repeats are possible after another cell.
        var next = Int.random(in: 0..<(cell == nil ? 256 : 255))
        if let old = cell {
            if next >= old { next += 1 }
            tiles[old].needsDisplay = true
        }
        generation += 1
        cell = next
        drawn = nil
        tiles[next].needsDisplay = true
        window?.displayIfNeeded()
    }
    @objc func press(_ sender: NSButton) {
        let t = ms()
        guard let cell, let drawn, sender === tiles[cell], t >= drawn,
              window?.isKeyWindow == true, NSApp.isActive else { misses += 1; return }
        hits.append(Hit(generation: generation, cell: cell, draw: drawn, action: t))
        advance()
    }
    func poll(_ w: NSWindow, parent: pid_t, deadline: Double) {
        guard parent == getppid(), ms() < deadline else { exit(2) }
        if start == nil { start = read("start", as: Double.self) }
        guard let start else { return }
        verifyActive(w)
        if ms() >= start, cell == nil { advance() }
        if FileManager.default.fileExists(atPath: "done") {
            guard let drawn else { exit(2) }
            let result = Result(first: hits.first?.draw ?? drawn, hits: hits, finalDraw: drawn, misses: misses, raw: raw)
            do { try send(result, to: "result") } catch { exit(2) }
            exit(0)
        }
    }
    static func main() {
        let args = CommandLine.arguments, parent = getppid()
        guard args.count == 4, ["--receiver", "--app-receiver"].contains(args[1]), Int32(args[2]) == parent,
              let token = UUID(uuidString: args[3]) else { exit(2) }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        guard let display = NSScreen.screens.first else { exit(2) }
        let board = Board(frame: NSRect(x: 0, y: 0, width: 560, height: 560))
        let w = NSWindow(contentRect: board.bounds, styleMask: .titled, backing: .buffered, defer: false, screen: display)
        let appRun = args[1] == "--app-receiver"
        // The testing app requires this title and an exact window ID and PID.
        w.title = appRun ? "Takeoff Grid" : "Native minute " + token.uuidString
        w.isMovable = false
        w.backgroundColor = NSColor(srgbRed: 0.318, green: 0.404, blue: 0.502, alpha: 1)
        w.contentView = board
        board.setup()
        if appRun {
            w.setFrameTopLeftPoint(CGPoint(x: floor(display.visibleFrame.midX - 280), y: display.visibleFrame.maxY - 112))
        } else { w.center() }
        guard display.visibleFrame.contains(w.frame) else { exit(2) }
        w.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        func quartz(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX, y: display.frame.maxY - r.maxY, width: r.width, height: r.height)
        }
        let state = Window(pid: getpid(), id: CGWindowID(w.windowNumber), frame: quartz(w.frame),
                           board: quartz(w.convertToScreen(board.convert(board.bounds, to: nil))))
        do { try send(state, to: "ready") } catch { exit(2) }
        let until = ms() + 76000
        Timer.scheduledTimer(withTimeInterval: 0.015, repeats: true) { _ in
            MainActor.assumeIsolated { board.poll(w, parent: parent, deadline: until) }
        }
        app.run()
    }
}

#elseif !CUSTOM_RECEIVER
@main @MainActor private final class Host {
    let child = Process(), drive = Drive(), sight = Sight()
    let token = UUID().uuidString
    let receiver: URL, mode: ViewTrial?
    let cursor = NSEvent.mouseLocation
    let testBundle: URL?
    init(testBundle: URL?, mode: ViewTrial?) {
        self.testBundle = testBundle
        self.mode = mode
        receiver = file(mode == nil ? "NativeReceiver" : "CustomReceiver").standardizedFileURL.resolvingSymlinksInPath()
    }
    var target: Window?
    var focus: AXUIElement?
    var attempts = Set<Double>()
    var confirmations = -1, unsafe = false

    static func eligible() -> Bool {
        guard let s = CGSessionCopyCurrentDictionary() as? [String: Any],
              s[kCGSessionOnConsoleKey as String] as? Bool == true,
              s[kCGSessionLoginDoneKey as String] as? Bool == true,
              s[kCGSessionUserIDKey as String] as? UInt32 == getuid(), s["CGSSessionScreenIsLocked"] as? Bool != true,
              CGDisplayIsAsleep(CGMainDisplayID()) == 0, !IsSecureEventInputEnabled(),
              AXIsProcessTrusted(), CGPreflightPostEventAccess(), CGPreflightScreenCaptureAccess(),
              let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let events: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .mouseMoved, .leftMouseDown, .leftMouseUp,
            .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel, .leftMouseDragged,
            .rightMouseDragged, .otherMouseDragged]
        for event in events {
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: event)
            if !idle.isFinite || idle <= 20 { return false }
        }
        for id in ["com.apple.SecurityAgent", "com.apple.UserNotificationCenter", "com.apple.CoreServicesUIAgent"] {
            let pids = NSRunningApplication.runningApplications(withBundleIdentifier: id).map(\.processIdentifier)
            if rows.contains(where: { pids.contains($0[kCGWindowOwnerPID as String] as? pid_t ?? 0) }) { return false }
        }
        return true
    }
    func owned() -> Bool {
        guard !unsafe, child.isRunning, let target, target.pid == child.processIdentifier,
              target.pid > 1, target.pid != getpid(), target.id > 0, drive.frontPID == target.pid,
              drive.protectedPID == target.pid, drive.activePID == target.pid, drive.protectedRect == target.board,
              NSRunningApplication(processIdentifier: target.pid)?.executableURL?.standardizedFileURL.resolvingSymlinksInPath().path == receiver.path,
              NSEvent.mouseLocation == cursor else { return false }
        return sight.latest.map { $0.rect == target.frame } ?? true
    }
    func checked() -> Bool {
        guard owned(), Self.eligible(), let target,
              let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, target.id) as? [[String: Any]],
              info.count == 1, info[0][kCGWindowOwnerPID as String] as? pid_t == target.pid,
              info[0][kCGWindowNumber as String] as? CGWindowID == target.id,
              info[0][kCGWindowIsOnscreen as String] as? Bool == true,
              let w = AX.focused(target.pid), AX.frame(w) == target.frame,
              AX.value(w, kAXTitleAttribute) as? String == (testBundle == nil ? "Native minute " + token : "Takeoff Grid"),
              AX.value(w, kAXModalAttribute) as? Bool != true, target.frame.contains(target.board),
              target.board.size == CGSize(width: 560, height: 560) else { return false }
        if let mode {
            let system = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(system, 0.1)
            var center: AXUIElement?, owner: pid_t = 0
            guard target.frame == CGRect(origin: mode.origin, size: CGSize(width: 600, height: 700)),
                  target.board.origin == CGPoint(x: mode.origin.x + 20, y: mode.origin.y + 112),
                  let raw = info[0][kCGWindowBounds as String] as? NSDictionary,
                  CGRect(dictionaryRepresentation: raw) == target.frame,
                  AXUIElementCopyElementAtPosition(system, Float(target.board.midX), Float(target.board.midY), &center) == .success,
                  let center, AXUIElementGetPid(center, &owner) == .success, owner == target.pid
            else { return false }
        }
        if let focus { return CFEqual(focus, w) }
        focus = w
        return true
    }
    func run(_ pace: Pace) async throws {
        child.executableURL = receiver
        child.arguments = [testBundle == nil ? "--receiver" : "--app-receiver", String(getpid()), token]
        if let mode {
            child.arguments = ["--view-receiver", String(getpid()), token, mode.rawValue]
            child.standardOutput = FileHandle.nullDevice
        }
        try child.run()
        defer {
            sight.stop()
            if child.isRunning { child.terminate() }
        }
        for _ in 0..<60 {
            if let state = read("ready", as: Window.self), drive.frontPID == child.processIdentifier {
                target = state
                break
            }
            try await delay(40)
        }
        drive.activePID = child.processIdentifier
        drive.protectedPID = child.processIdentifier
        drive.protectedRect = target?.board
        drive.displayBounds = NSScreen.screens.first.map(screenRect)
        drive.pace = pace
        try await delay(480)
        guard checked(), let target else { throw Problem("Could not verify the new receiver.") }
        let monitor = Task { @MainActor in
            var last = 0.0
            while !Task.isCancelled {
                if !owned() || (ms() - last > 110 && !checked()) {
                    unsafe = true
                    drive.activePID = 0
                    sight.stop()
                    return
                }
                if ms() - last > 110 { last = ms() }
                try? await delay(12)
            }
        }
        defer { monitor.cancel() }
        let start: Double, end: Double, outcomeError: String?
        if let testBundle {
            (start, end) = try await fullApp(testBundle, target, pace)
            outcomeError = nil
        } else {
            (start, end, outcomeError) = try await component(target)
        }
        try await delay(420)
        guard checked() else { throw Problem("Receiver, desktop or focus changed. Stopped.") }
        monitor.cancel()
        try send(true, to: "done")
        for _ in 0..<120 where child.isRunning { try await delay(20) }
        guard !child.isRunning, child.terminationStatus == 0 else { throw Problem("Receiver exited abnormally.") }
        if mode != nil { return } // score_custom.py checks the independent receiver against the app.
        guard let result = read("result", as: Result.self) else {
            throw Problem("Receiver outcome unavailable.")
        }
        let origin = testBundle == nil ? result.first : start
        let hits = result.hits.filter { $0.action >= origin && $0.action < origin + 60000 }
        let late = result.hits.count - hits.count
        print("Native NSButtons only", testBundle == nil ? "component" : "typed app", pace.label,
              "elapsed ms", end - start, "first draw offset ms", result.first - start)
        print("Hits", hits.count, "late", late, "misses", result.misses, "raw events", result.raw,
              testBundle == nil ? "dispatches" : "app click logs", attempts.count, "confirmed", confirmations)
        if let first = hits.first {
            if testBundle != nil { print("Accepted to first action ms", first.action - start) }
            print("First draw to action ms", first.action - first.draw)
            report("Reaction", hits.map { $0.action - $0.draw })
            let draws = result.hits.map(\.draw) + [result.finalDraw]
            report("Draw interval", hits.indices.map { draws[$0 + 1] - draws[$0] })
        }
        let unique = result.hits.enumerated().allSatisfy { i, hit in
            hit.generation == i + 1 && hit.action >= hit.draw && (i == 0 || result.hits[i - 1].cell != hit.cell)
        }
        if let outcomeError { throw Problem(outcomeError) }
        guard unique, !hits.isEmpty, late == 0, result.raw == 0, result.misses == 0,
              attempts.count == confirmations, confirmations == hits.count else { throw Problem("Unconfirmed score.") }
    }
    func component(_ target: Window) async throws -> (Double, Double, String?) {
        try await sight.start(window: target.id)
        for _ in 0..<70 where sight.latest == nil { try await delay(20) }
        guard checked(), sight.latest?.rect == target.frame else { throw Problem("No verified capture.") }
        drive.onPointer = { [weak self] _, tap in
            guard let self else { return }
            guard owned() else { unsafe = true; drive.activePID = 0; return }
            if tap { attempts.insert(drive.lastDispatch) }
        }
        drive.log = { [weak self] name, data in
            if name == "tracking_end" { self?.confirmations = data["clicks"] as? Int ?? -1 }
        }
        let scheduled = ms() + 350
        try send(scheduled, to: "start")
        while ms() < scheduled { try await delay(1) }
        let start = ms()
        var outcomeError: String?
        do { try await drive.track("blue", seconds: 60, sight: sight) }
        catch { outcomeError = error.localizedDescription }
        let end = ms()
        if drive.lastDispatch.isFinite { attempts.insert(drive.lastDispatch) }
        return (start, end, outcomeError)
    }

    // Typed tracking or one explicit drag. All trials use the app capture loop without cloud calls.
    func fullApp(_ url: URL, _ target: Window, _ pace: Pace) async throws -> (Double, Double) {
        let id = "org.takeoff.desktop.tests"
        guard let bundle = Bundle(url: url), bundle.bundleIdentifier == id,
              let exe = bundle.executableURL, exe.lastPathComponent == "Takeoff", checked()
        else { throw Problem("Use an isolated --testing build.") }
        let spec: [String: Any] = mode?.spec ?? ["duration": 63000, "cloud": false, "pace": pace.rawValue,
            "events": [["at": 900, "text": "Keep clicking the moving blue square for 60 seconds"]]]
        try JSONSerialization.data(withJSONObject: spec).write(to: file("spec"))
        let log = file("events")
        try Data().write(to: log, options: .withoutOverwriting)
        let output = try FileHandle(forWritingTo: log)
        defer { try? output.close() }
        typealias Row = [String: Any]
        func events() throws -> [Row] {
            let data = try Data(contentsOf: log)
            guard let last = data.lastIndex(of: 10) else { return [] }
            return try data[..<last].split(separator: 10).compactMap {
                try JSONSerialization.jsonObject(with: Data($0)) as? Row
            }
        }
        let process = Process()
        process.executableURL = exe
        process.arguments = ["--scenario", file("spec").path, "--window", String(target.id), "--pid", String(target.pid)]
        process.standardOutput = output
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        let limit = ms() + 69000
        var accepted: Double?
        while process.isRunning {
            guard !unsafe, ms() < limit else { throw Problem("Desktop changed or app timed out.") }
            if accepted == nil {
                let rows = try events()
                if let request = rows.first(where: { $0["event"] as? String == "accepted" }) {
                    guard let app = NSRunningApplication(processIdentifier: process.processIdentifier),
                          app.bundleIdentifier == id,
                          app.executableURL?.resolvingSymlinksInPath().path == exe.resolvingSymlinksInPath().path,
                          let grants = rows.first(where: { $0["event"] as? String == "permissions" }),
                          ["capture", "post", "accessibility"].allSatisfy({ grants[$0] as? Bool == true }),
                          let ready = rows.first(where: { $0["event"] as? String == "scenario_ready" }),
                          ready["front"] as? Bool == true, ready["width"] as? Double == target.frame.width,
                          ready["height"] as? Double == target.frame.height,
                          request["source"] as? String == (mode?.drawing == true && mode?.reviewed != true ? "actions" : "typed"),
                          let start = request["uptime_ms"] as? Double, start <= ms(), ms() - start < 500, checked()
                    else { throw Problem("Wrong controller, focus or capture.") }
                    // Keep the board live past the tracking deadline, including the final relocation.
                    var reveal = start
                    if let mode, !mode.drawing {
                        guard let action = rows.first(where: { $0["event"] as? String == "action" }),
                              action["op"] as? String == "track", let t = action["uptime_ms"] as? Double
                        else { try await delay(5); continue }
                        reveal = t + 80
                    }
                    accepted = start
                    try send(reveal, to: "start")
                }
            }
            try await delay(accepted == nil ? 5 : 30)
        }
        let rows = try events()
        guard process.terminationStatus == 0, let start = accepted,
              let finish = rows.first(where: { $0["event"] as? String == "scenario_end" }),
              finish["active"] as? Bool == false, finish["cost"] as? Double == 0, let finished = finish["uptime_ms"] as? Double
        else { throw Problem("App did not exit cleanly.") }
        if mode != nil { return (start, finished) }
        guard let track = rows.first(where: { $0["event"] as? String == "tracking_end" }),
              let count = track["clicks"] as? Int, let end = track["uptime_ms"] as? Double, end >= start + 60000,
              rows.filter({ $0["event"] as? String == "accepted" }).count == 1,
              !rows.contains(where: { ["error", "request", "model_request", "tracking_unconfirmed", "scenario_failed"].contains($0["event"] as? String ?? "") })
        else { throw Problem("No clean run and confirmed finish. Check grants and app build.") }
        confirmations = count
        let clicks = rows.filter { $0["event"] as? String == "click" }
        attempts = Set(clicks.compactMap { $0["uptime_ms"] as? Double })
        guard attempts.count == clicks.count else { throw Problem("Duplicate or missing click timestamp.") }
        return (start, end)
    }
    func report(_ name: String, _ timings: [Double]) {
        let values = timings.sorted()
        let p95 = Int(ceil(0.95 * Double(values.count))) - 1
        print(name, "ms, mean", values.reduce(0, +) / Double(values.count),
              "p50", values[(values.count - 1) / 2], "p95", values[p95], "max", values.last!)
    }
    static func main() {
        let args = CommandLine.arguments
        let mode = args.count == 4 && args[1] == "--supervised-view" ? ViewTrial(rawValue: args[2]) : nil
        let native = args.count == 3 && args[1] == "--supervised" || args.count == 4 && args[1] == "--supervised-app"
        guard mode != nil || (native && ["balanced", "fast"].contains(args[2])) else { exit(2) }
        let bundle = args.count == 4 ? file(args[3]).resolvingSymlinksInPath() : nil
        let lock = FileManager.default.temporaryDirectory.appendingPathComponent("takeoff-desktop-test-\(getuid()).lock")
        let fd = open(lock.path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else { print("Desktop busy."); exit(2) }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            guard eligible(), let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                  !["com.apple.systempreferences", "com.apple.loginwindow", "com.apple.SecurityAgent"].contains(id),
                  NSRunningApplication.runningApplications(withBundleIdentifier: "org.takeoff.desktop.tests").isEmpty
            else { print("Requires existing grants and a clear, unlocked desktop idle for 20 seconds."); exit(2) }
            do { try await Host(testBundle: bundle, mode: mode).run(args[2] == "fast" ? .fast : .balanced) }
            catch { print("Stopped", error.localizedDescription); exit(1) }
            exit(0)
        }
        app.run()
    }
}
#endif
