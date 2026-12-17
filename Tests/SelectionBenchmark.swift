// Live only under Tests/test-selection.sh with explicit supervision and authorization.
// One generated NSTextView in our own short-lived child process. Never accepts a target PID.
import Cocoa
import Carbon
func ready() -> Bool {
    let idle = idleSeconds()
    guard idle.isFinite, idle >= 20, idle <= ProcessInfo.processInfo.systemUptime + 1,
        let session = CGSessionCopyCurrentDictionary() as? [String: Any],
        session[kCGSessionOnConsoleKey as String] as? Bool == true,
        session[kCGSessionLoginDoneKey as String] as? Bool == true,
        session[kCGSessionUserIDKey as String] as? UInt32 == getuid(),
        CGDisplayIsAsleep(CGMainDisplayID()) == 0, !IsSecureEventInputEnabled(),
        AXIsProcessTrusted(), CGPreflightPostEventAccess(), CGPreflightScreenCaptureAccess() else { return false }
    return true
}


let document = "Review the itinerary\nCafe\u{301} 🧭  morning workshop at nine"
let word = (document as NSString).range(of: "morning workshop")
let insert = (document as NSString).range(of: "nine").location

struct State: Codable {
    let pid: pid_t
    let window: Int
    let step: Int
    let stamp: Double
    let frame: CGRect
    let points: [CGPoint]
    let selection: NSRange
}
let here = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.deletingLastPathComponent()
let timeLimit: Double = 14
func now() -> Double { ProcessInfo.processInfo.systemUptime }
func origins(_ visible: CGRect, _ size: CGSize) -> [CGPoint] {
    let x = visible.minX + 54, y = visible.maxY - 86
    let w = floor(visible.maxX - size.width - x - 54), h = floor(y - visible.minY - size.height - 52)
    guard w > 100, h > 90 else { return [] }
    return [CGPoint(x: x, y: y), CGPoint(x: x + w, y: y - h), CGPoint(x: x + floor(w/2), y: y - floor(h/2))]
}

#if EDITOR
@main @MainActor enum Receiver {
    nonisolated static func stop(_ detail: StaticString) -> Never {
        FileHandle.standardError.write(Data("Disposable editor stopped. \(detail)\n".utf8))
        exit(2)
    }
    static func main() {
        let args = CommandLine.arguments
        let parent = getppid()
        guard args.count == 4, ["--supervised", "--supervised-read-only"].contains(args[1]), pid_t(args[2]) == parent,
            let run = UUID(uuidString: args[3]), ready(),
            let before = NSWorkspace.shared.frontmostApplication, before.isActive, before.activationPolicy == .regular,
            NSRunningApplication(processIdentifier: parent)?.executableURL?.standardizedFileURL == here.appendingPathComponent("Control")
        else { stop("Initial authorization") }
        let file = here.appendingPathComponent(run.uuidString)
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        guard let screen = NSScreen.screens.first else { stop("Initial display") }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 620, height: 180),
                              styleMask: .titled, backing: .buffered, defer: false, screen: screen)
        window.title = "Selection " + run.uuidString
        window.isMovable = false
        window.isRestorable = false
        window.animationBehavior = .none
        let text = NSTextView(frame: CGRect(x: 16, y: 16, width: 588, height: 148))
        let readOnly = args[1] == "--supervised-read-only"
        text.isRichText = false
        text.isEditable = !readOnly
        text.isSelectable = true
        text.font = .monospacedSystemFont(ofSize: 21, weight: .regular)
        text.textContainerInset = NSSize(width: 10, height: 10)
        text.string = document
        window.contentView!.addSubview(text)
        let display = screen.frame
        let initial = origins(screen.visibleFrame, window.frame.size)
        guard initial.count == 3, ready(), NSWorkspace.shared.frontmostApplication?.processIdentifier == before.processIdentifier else { stop("Initial placement or foreground") }
        window.setFrameTopLeftPoint(initial[0])
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(text)
        text.setSelectedRange(NSRange(location: 0, length: 0))
        app.activate(ignoringOtherApps: true)
        let end = now() + timeLimit
        var step = 0, becameActive = false
        var layout: (visible: CGRect, corners: [CGPoint])?
        let settleUntil = now() + 0.55
        Timer.scheduledTimer(withTimeInterval: 0.025, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard text.isEditable != readOnly, text.isSelectable, parent == getppid(), now() < end else { stop("Lifetime") }
                guard ready() else { stop("Session, idle or authorization") }
                guard let command = try? String(contentsOf: file.appendingPathExtension("step"), encoding: .utf8),
                      let requested = Int(command) else { stop("Command read") }
                if requested == 3 { exit(0) }
                guard requested >= step, requested <= step + 1, requested < 3 else { stop("Sequence") }
                guard app.isActive, window.isKeyWindow, window.isVisible, window.firstResponder === text,
                    window.attachedSheet == nil, app.modalWindow == nil, window.screen?.frame == display,
                    text.string.utf8.elementsEqual(document.utf8), window.occlusionState.contains(.visible)
                else {
                    guard becameActive else { return }
                    if !app.isActive || !window.isKeyWindow || !window.isVisible { stop("Foreground") }
                    if window.firstResponder !== text { stop("First responder") }
                    if window.attachedSheet != nil || app.modalWindow != nil { stop("Modal") }
                    if window.screen?.frame != display { stop("Display frame") }
                    if !text.string.utf8.elementsEqual(document.utf8) { stop("Text changed") }
                    stop("Occlusion")
                }
                becameActive = true
                guard let main = NSScreen.screens.first, main.frame == display,
                      let visible = window.screen?.visibleFrame, main.visibleFrame == visible,
                      visible.contains(window.frame) else { stop("Physical or visible display") }
                // Menu and Dock reservations may change when the receiver
                // becomes active. Publish nothing before pinning its layout.
                guard let fixed = layout else {
                    guard now() >= settleUntil else { return }
                    let corners = origins(visible, window.frame.size)
                    guard corners.count == 3, requested == 0 else { stop("Layout unavailable") }
                    layout = (visible, corners)
                    window.setFrameTopLeftPoint(corners[0])
                    return
                }
                guard fixed.visible == visible else { stop("Visible frame changed") }
                let corners = fixed.corners
                if requested != step {
                    step = requested
                    window.setFrameTopLeftPoint(corners[step])
                    text.setSelectedRange(NSRange(location: 0, length: 0))
                    window.displayIfNeeded()
                    return
                }
                let frame = window.frame, h = display.maxY
                guard visible.contains(frame),
                      CGPoint(x: frame.minX, y: frame.maxY) == corners[step] else { stop("Window moved") }
                let bounds = CGRect(x: frame.minX, y: h - frame.maxY, width: frame.width, height: frame.height)
                func point(_ offset: Int, trailing: Bool = false) -> CGPoint {
                    let r = text.firstRect(forCharacterRange: NSRange(location: offset, length: 1), actualRange: nil)
                    guard frame.contains(r), r.width > 6, r.height > 4 else { stop("Glyph frame") }
                    let p = CGPoint(x: r.minX + r.width * (trailing ? 0.8 : 0.2), y: r.midY)
                    let local = text.convert(window.convertPoint(fromScreen: p), from: nil)
                    guard text.visibleRect.contains(local),
                          text.characterIndexForInsertion(at: local) == offset + (trailing ? 1 : 0) else { stop("Hit test") }
                    return CGPoint(x: p.x, y: h - p.y)
                }
                let points = [point(insert), point(word.location), point(NSMaxRange(word) - 1, trailing: true)]
                let s = State(pid: getpid(), window: window.windowNumber, step: step, stamp: now(),
                              frame: bounds, points: points, selection: text.selectedRange())
                do { try JSONEncoder().encode(s).write(to: file, options: .atomic) } catch { stop("State write") }
            }
        }
        app.run()
    }
}

#else
@main @MainActor final class Control {
    let child = Process(), drive = Drive(), run = UUID()
    let cursor = NSEvent.mouseLocation
    var file: URL { here.appendingPathComponent(run.uuidString) }
    var request: URL { file.appendingPathExtension("step") }
    var executable: URL { here.appendingPathComponent("Editor") }
    let stale = Problem("Guard stopped the trial")
    var initial: State?
    let readOnly = CommandLine.arguments[1] == "--supervised-read-only"
    var stage = 0
    var checks = 0
    var phase = "launch"

    func sample() -> State? {
        guard let data = try? Data(contentsOf: file), data.count < 2048 else { return nil }
        return try? JSONDecoder().decode(State.self, from: data)
    }

    func current() throws -> State {
        try Task.checkCancellation()
        func reason(_ diagnosis: String) -> Problem {
            phase += " / " + diagnosis
            return stale
        }
        guard ready() else { throw reason("idle, session or access") }
        guard child.isRunning, drive.activePID == child.processIdentifier else { throw reason("child PID") }
        guard let front = NSWorkspace.shared.frontmostApplication, front.isActive,
              front.activationPolicy == .regular else { throw reason("foreground status") }
        guard front.processIdentifier == child.processIdentifier else { throw reason("foreground PID") }
        guard front.executableURL?.standardizedFileURL == executable else { throw reason("foreground executable") }
        guard cursor == NSEvent.mouseLocation else { throw reason("cursor") }
        guard let s = sample(), s.pid == child.processIdentifier,
            s.step == stage, s.frame.origin != .zero, s.points.count == 3, s.window > 0,
            let id = CGWindowID(exactly: s.window) else { throw reason("snapshot") }
        guard (0...0.15).contains(now() - s.stamp) else { throw reason("snapshot age") }
        guard let screen = NSScreen.screens.first, screenRect(screen) == drive.displayBounds else { throw reason("display") }
        guard let row = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first,
            row[kCGWindowNumber as String] as? Int == s.window, row[kCGWindowOwnerPID as String] as? pid_t == s.pid,
            row[kCGWindowIsOnscreen as String] as? Bool == true else { throw reason("visible window owner") }
        guard let rect = row[kCGWindowBounds as String] as? NSDictionary,
              let quartz = CGRect(dictionaryRepresentation: rect) else { throw reason("Quartz frame absent") }
        guard quartz == s.frame else {
            print("Child frame difference", quartz.minX - s.frame.minX, quartz.minY - s.frame.minY,
                  quartz.width - s.frame.width, quartz.height - s.frame.height)
            throw reason("Quartz frame")
        }
        guard let w = AX.focused(s.pid) else { throw reason("AX focused window") }
        guard AX.frame(w) == s.frame else { throw reason("AX frame") }
        guard AX.value(w, kAXTitleAttribute) as? String == "Selection " + run.uuidString else { throw reason("AX title") }
        guard AX.value(w, kAXModalAttribute) as? Bool == false else { throw reason("AX modal status") }
        let corners = origins(screen.visibleFrame, s.frame.size)
        guard corners.count == 3,
            corners[stage] == CGPoint(x: s.frame.minX, y: screen.frame.maxY - s.frame.minY) else { throw reason("origin") }
        guard s.points.allSatisfy({ s.frame.insetBy(dx: 12, dy: 12).contains($0) }) else { throw reason("bounds") }
        guard s.points.allSatisfy({ WindowPointer.number(at: $0) == s.window }) else { throw reason("top window") }
        guard initial == nil || (initial?.frame == s.frame && initial?.window == s.window && initial?.points == s.points)
        else { throw reason("immutable points") }
        return s
    }

    func exercise(_ desired: NSRange, start: Int, end: Int?) async throws {
        phase = "read"
        let s = try current(), p = s.points[start], q = end.map { s.points[$0] }
        phase = "hit"
        let target = try AX.pointerTarget(at: p, pid: s.pid)
        guard target.role == kAXTextAreaRole, target.windowBounds == s.frame else { throw stale }
        let focus = KeyboardTarget.read(s.pid)
        let operation = end == nil ? "click" : "drag"
        func prepare() async throws -> TextSelection {
            guard let selection = try await TextSelection.prepare(operation, on: drive, target: target, from: p,
                                                                  to: q ?? p, matching: focus),
                  selection.isRange == (end != nil) else { throw stale }
            return selection
        }
        if readOnly {
            phase = "read-only guard"
            var editable: DarwinBoolean = false, selectable: DarwinBoolean = false
            guard AXUIElementIsAttributeSettable(target.element, kAXValueAttribute as CFString, &editable) == .success,
                  !editable.boolValue,
                  AXUIElementIsAttributeSettable(target.element, kAXSelectedTextRangeAttribute as CFString,
                                                &selectable) == .success, selectable.boolValue else { throw stale }
            var refused = false
            do { _ = try await prepare() } catch is Problem { refused = true }
            guard refused, try current().selection == s.selection else { throw stale }
            checks += 1
            return
        }
        if start == 0 {
            phase = "wrong window"
            let invalidated = try await prepare()
            var reached = false, refused = false
            drive.protectedWindow = 0
            do {
                _ = try await invalidated.apply(on: drive) { [self] in reached = true; throw stale }
            } catch is Problem { refused = true }
            drive.protectedWindow = CGWindowID(s.window)
            guard refused, !reached, try current().selection == s.selection else { throw stale }
            checks += 1
        }
        phase = "selection"
        let timestamp = now()
        let prepared = try await prepare()
        let confirmed = try await prepared.apply(on: drive) { [self] in
            guard try current().selection == s.selection, ready(), child.isRunning,
                  drive.frontPID == s.pid, cursor == NSEvent.mouseLocation else { throw stale }
        }
        let sent = now()
        phase = "readback"
        guard focus.permits(confirmed.keyboard), confirmed.keyboard.permits(KeyboardTarget.read(s.pid)) else { throw stale }
        try await confirmed.verify(on: drive)
        guard let field = focus.field else { throw stale }
        try confirmed.require(AX.Editor.cursor(field))
        // A receipt cannot outlive a change from the original protected scope.
        let prior = drive.protectedRect
        drive.protectedRect = nil
        var blocked = false
        do { try await confirmed.verify(on: drive) } catch is Problem { blocked = true }
        drive.protectedRect = prior
        guard blocked else { throw stale }
        try await delay(70)
        let fresh = try current()
        guard fresh.stamp > sent, fresh.selection == desired, fresh.pid == s.pid else { throw stale }
        checks += 1
        let op = end == nil ? "caret" : "range"
        print("position", stage + 1, op, "PASS, selection round trip ms", Int((sent - timestamp) * 1000))
    }

    func trial() async throws {
        guard ready(), let screen = NSScreen.screens.first, let front = NSWorkspace.shared.frontmostApplication,
              front.isActive, front.activationPolicy == .regular else { throw stale }
        drive.displayBounds = screenRect(screen)
        try Data("0".utf8).write(to: request, options: .withoutOverwriting)
        defer {
            try? Data("3".utf8).write(to: request, options: .atomic)
            for _ in 0..<30 where child.isRunning { usleep(10_000) }
            if !child.isRunning {
                try? FileManager.default.removeItem(at: request)
                if sample()?.pid == child.processIdentifier { try? FileManager.default.removeItem(at: file) }
            }
        }
        child.executableURL = executable
        child.arguments = [CommandLine.arguments[1], String(getpid()), run.uuidString]
        try child.run()
        let pid = child.processIdentifier
        guard pid > 0, pid != getpid() else { throw stale }
        drive.pace = .fast
        drive.activePID = pid
        drive.protectedPID = pid
        var origins = [CGPoint]()
        for step in 0..<3 {
            stage = step
            phase = "layout"
            initial = nil
            if step > 0 { try Data(String(step).utf8).write(to: request, options: .atomic) }
            for _ in 0..<75 {
                guard ready(), child.isRunning, cursor == NSEvent.mouseLocation,
                    drive.frontPID == pid || (step == 0 && drive.frontPID == front.processIdentifier) else { throw stale }
                if let s = sample(), s.step == step, s.pid == pid, drive.frontPID == pid { break }
                try await delay(30)
            }
            // Opening animations can leave WindowServer behind the app's
            // layout. Allow presentation to settle before the first guard.
            try await delay(460)
            phase = "guard"
            let first = try current()
            phase = "initial selection"
            guard !origins.contains(first.frame.origin), first.selection == NSRange(location: 0, length: 0),
                drive.protectedWindow == nil || drive.protectedWindow == CGWindowID(first.window) else { throw stale }
            origins.append(first.frame.origin)
            initial = first
            drive.protectedWindow = CGWindowID(first.window)
            drive.protectedRect = first.frame.insetBy(dx: 8, dy: 8)
            try await exercise(NSRange(location: insert, length: 0), start: 0, end: nil)
            if readOnly { break }
            try await exercise(word, start: step == 1 ? 2 : 1, end: step == 1 ? 1 : 2)
        }
        guard readOnly ? (checks == 1 && origins.count == 1) : (checks == 9 && origins.count == 3),
            try current().selection == (readOnly ? NSRange(location: 0, length: 0) : word) else { throw stale }
    }

    static func main() {
        guard CommandLine.arguments.count == 2, ["--supervised", "--supervised-read-only"].contains(CommandLine.arguments[1]), ready() else {
            print("Skipped. Requires an idle, active and authorized session.")
            exit(2)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let probe = Control()
            do {
                try await probe.trial()
                guard !probe.child.isRunning else { throw probe.stale }
                print(probe.readOnly ? "PASS. Selectable read-only field refused." :
                    "PASS. Three origins, three impossible windows refused, six selection readbacks.")
                exit(0)
            } catch {
                print("Aborted at", probe.phase, "position", probe.stage + 1, "completed", probe.checks)
                exit(2)
            }
        }
        app.run()
    }
}
#endif
