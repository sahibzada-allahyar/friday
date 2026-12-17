// Standalone AppKit test target for Takeoff. No code or state is shared with the agent.
// swiftc -O Benchmarks/Notebook.swift -o "/tmp/Takeoff Notebook"
// "/tmp/Takeoff Notebook" --duration 60 --change --log /tmp/notebook-01.jsonl
import AppKit
import Darwin

typealias Record = [String: Any]

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}
struct Options {
    var duration = 60.0
    var path = "notebook-\(UUID().uuidString).jsonl"
    var changes = [Double]()
    var initialText = ""
    var drift: String?
    init() {
        var args = Array(CommandLine.arguments.dropFirst())
        func value(_ option: String) -> String {
            guard !args.isEmpty else { fail("Missing value for \(option).") }
            return args.removeFirst()
        }
        while !args.isEmpty {
            let flag = args.removeFirst()
            switch flag {
            case "--help", "-h":
                print("""
                Takeoff Notebook [--duration seconds] [--change [2,5]] [--text sample] [--log new.jsonl]
                Use disposable data only. Logs window input, text and focus. Send only increments a counter.
                --change updates the visible random code at elapsed times in seconds. Default times are 2 and 5.
                """)
                exit(0)
            case "--duration":
                guard let d = Double(value(flag)), (0.1...3600).contains(d) else { fail("Duration must be 0.1–3600 seconds.") }
                duration = d
            case "--proof-right": continue
            case "--log": path = value(flag)
            case "--text": initialText = value(flag)
            case "--edit-drift":
                let mode = value(flag)
                guard ["selection", "content", "document", "unavailable"].contains(mode) else { fail("Unknown drift mode.") }
                drift = mode
            case "--change":
                let s = args.first?.hasPrefix("--") == false ? value(flag) : "2,5"
                changes = s.components(separatedBy: ",").map {
                    guard let t = Double($0), (0.05...3600).contains(t) else { fail("Invalid change time.") }
                    return t
                }.sorted()
            default: fail("Unknown option \(flag). Use --help.")
            }
        }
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

/// The focused text editor still receives the original key. This view shows
/// the actual arrival and records the draw time, before display scanout.
@MainActor final class ArrowDisplay: TopView {
    private let keys = [123, 126, 125, 124]
    private let symbols = ["←", "↑", "↓", "→"]
    private var selected = -1
    private var pending = false
    var report: ((Int) -> Void)?

    func receive(_ code: Int) {
        guard let index = keys.firstIndex(of: code) else { return }
        selected = index
        pending = true
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        let step = bounds.width / 4
        for (i, arrow) in symbols.enumerated() {
            let tile = NSRect(x: CGFloat(i) * step + 1, y: 1, width: step - 3, height: bounds.height - 2)
            let current = selected == i
            (current ? NSColor.systemIndigo : NSColor.quaternaryLabelColor).setFill()
            NSBezierPath(roundedRect: tile, xRadius: 6, yRadius: 6).fill()
            let style: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 18, weight: .semibold),
                .foregroundColor: current ? NSColor.white : NSColor.secondaryLabelColor
            ]
            let glyph = arrow as NSString
            let size = glyph.size(withAttributes: style)
            glyph.draw(at: NSPoint(x: tile.midX - size.width / 2, y: tile.midY - size.height / 2), withAttributes: style)
        }
        if pending {
            pending = false
            report?(keys[selected])
        }
    }
}

@MainActor final class Token: TopView {
    var report: ((String, Record) -> Void)?
    var initial: NSPoint { NSPoint(x: 34, y: bounds.midY) }
    var goal: NSPoint { NSPoint(x: bounds.width - 34, y: bounds.midY) }
    var center: NSPoint?
    var grabbed = false
    var placed = false
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let start = center ?? initial
        let destination = NSRect(x: goal.x - 22, y: goal.y - 22, width: 44, height: 44)
        NSColor.systemGray.withAlphaComponent(0.4).setFill()
        NSRect(x: initial.x, y: initial.y - 1, width: goal.x - initial.x, height: 2).fill()
        (placed ? NSColor.systemGreen : NSColor.secondaryLabelColor).setStroke()
        let path = NSBezierPath(ovalIn: destination)
        path.lineWidth = 2
        path.stroke()
        (placed ? NSColor.systemGreen : NSColor.systemBlue).setFill()
        NSBezierPath(ovalIn: NSRect(x: start.x - 15, y: start.y - 15, width: 30, height: 30)).fill()
    }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let s = center ?? initial
        grabbed = hypot(p.x - s.x, p.y - s.y) <= 17
        report?("grab", ["inside": grabbed])
    }
    override func mouseDragged(with event: NSEvent) {
        guard grabbed else { return }
        center = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard grabbed else { return }
        let p = convert(event.locationInWindow, from: nil)
        placed = hypot(p.x - goal.x, p.y - goal.y) <= 22
        center = placed ? goal : initial
        grabbed = false
        needsDisplay = true
        report?("drop", ["success": placed, "distance_pt": hypot(p.x - goal.x, p.y - goal.y)])
    }
}

@MainActor final class Notebook: TopView, NSWindowDelegate, NSTextViewDelegate {
    let options: Options
    let audit: Audit
    let editor = NSTextView()
    let paper = NSScrollView()
    let queue = NSScrollView()
    let token = Token()
    let arrows = ArrowDisplay()
    let status = NSTextField(labelWithString: "")
    let code = NSTextField(labelWithString: "")
    var named = [String: NSView]()
    var monitors: Any?
    var timers: [Timer] = []
    var pinned = false
    var sends = 0
    var notes = 1
    var choice = ""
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
        let split = frame.width - 238
        let base = frame.height - 130
        let right = split + 20
        label("Meeting notes", 24, 17, 236, 30, 23, .bold)
        button("New Note", "new", 24, 58, 104)
        button("Pin", "pin", 134, 58, 80)
        button("Send", "send", 220, 58, 84)
        status.frame = NSRect(x: 318, y: 64, width: split - 320, height: 24)
        status.font = .systemFont(ofSize: 14, weight: .medium)
        status.textColor = .secondaryLabelColor
        status.stringValue = "Draft 1"
        addSubview(status)
        label("Live code", right, 18, 176, 22, 14, .semibold)
        code.frame = NSRect(x: right, y: 46, width: 188, height: 45)
        code.font = .monospacedDigitSystemFont(ofSize: 32, weight: .bold)
        updateCode()
        code.setAccessibilityLabel("Live code")
        addSubview(code)
        named["code"] = code

        paper.frame = NSRect(x: 24, y: 104, width: split - 24, height: base - 116)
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
        editor.string = options.initialText
        editor.font = .systemFont(ofSize: 19)
        editor.setAccessibilityLabel("Notes")
        editor.delegate = self
        paper.documentView = editor
        addSubview(paper)
        named["notes"] = paper
        for (i, title) in ["Planning", "Research"].enumerated() {
            let y = CGFloat(105 + i * 40)
            label(title, right, y + 5, 104, 25, 15, .medium)
            button("Select", title.lowercased(), right + 106, y, 85)
        }
        label("Review queue", right, 200, 190, 25, 16, .semibold)
        queue.frame = NSRect(x: right, y: 230, width: 190, height: base - 242)
        queue.borderType = .bezelBorder
        queue.hasVerticalScroller = true
        let items = TopView(frame: NSRect(x: 0, y: 0, width: 171, height: 28 * 40 + 12))
        let projects = ["Outline", "Prototype", "Interview", "Milestone", "Review"]
        for i in 0..<40 {
            let line = NSTextField(labelWithString: String(format: "%02d", i + 1) + "    " + projects[i % 5])
            line.font = .systemFont(ofSize: 15, weight: .regular)
            line.frame = NSRect(x: 10, y: 8 + i * 28, width: 158, height: 22)
            items.addSubview(line)
        }
        queue.documentView = items
        addSubview(queue)
        named["queue"] = queue
        label("Drag the blue dot into the ring", 24, base, split - 20, 25, 15, .semibold)
        token.frame = NSRect(x: 24, y: base + 27, width: split - 24, height: 58)
        token.report = { [weak self] event, data in self?.audit.write(event, data) }
        addSubview(token)
        label("Offline test window", right, base, 196, 26, 15, .medium)
        label("Send records a local event.", right, base + 27, 202, 24, 13, .regular)
        arrows.frame = NSRect(x: right, y: base + 53, width: 190, height: 30)
        arrows.report = { [weak self] code in self?.audit.write("arrow_draw", ["key_code": code]) }
        addSubview(arrows)
        label("Only enter sample text. This window logs its contents and input.", 24, base + 92, frame.width - 42, 22, 13, .regular)
    }
    required init?(coder: NSCoder) { fatalError() }
    func label(_ title: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
               _ size: CGFloat, _ weight: NSFont.Weight) {
        let field = NSTextField(labelWithString: title)
        field.frame = NSRect(x: x, y: y, width: w, height: h)
        field.font = .systemFont(ofSize: size, weight: weight)
        if size < 14 { field.textColor = .secondaryLabelColor }
        addSubview(field)
    }
    func button(_ title: String, _ key: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat) {
        let b = NSButton(title: title, target: self, action: #selector(press(_:)))
        b.bezelStyle = .rounded
        b.frame = NSRect(x: x, y: y, width: width, height: 30)
        b.identifier = NSUserInterfaceItemIdentifier(key)
        addSubview(b)
        named[key] = b
    }
    @objc func press(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        switch id {
        case "new":
            notes += 1
            editor.string = ""
            editor.undoManager?.removeAllActions()
            window?.makeFirstResponder(editor)
            pinned = false
            status.stringValue = "Draft \(notes)"
        case "pin":
            pinned.toggle()
            status.stringValue = pinned ? "Pinned" : "Unpinned"
        case "send":
            sends += 1
            status.stringValue = "Send count \(sends)"
        default:
            choice = id
            status.stringValue = id.capitalized + " selected"
        }
        audit.write("button", state.merging(["id": id, "title": sender.title]) { _, v in v })
    }
    func updateCode() {
        var next: String
        repeat { next = String(Int.random(in: 1000...9999)) } while used.contains(next)
        used.insert(next)
        code.stringValue = next
        if running {
            code.displayIfNeeded()
            audit.write("code", ["value": next])
        }
    }
    // A virtual document has no backing file. Publish the same ID through
    // AX explicitly, as AppKit need not infer one for a non-file URL.
    private func represent(_ name: String?) {
        guard let window else { fail("Lost the test window.") }
        let id = name.map { "urn:takeoff-notebook:" + $0 }
        window.representedURL = id.flatMap(URL.init(string:))
        window.setAccessibilityDocument(id)
        guard window.representedURL?.absoluteString == id, window.accessibilityDocument() == id,
              window.title == "Takeoff Notebook" else { fail("Could not set the document identity.") }
    }

    var state: Record {
        let selection = editor.selectedRange()
        var result: Record = ["text": editor.string, "pin": pinned, "send_count": sends, "draft": notes,
                "choice": choice, "code": code.stringValue, "placed": token.placed,
                "queue_y": queue.contentView.bounds.minY, "selection_start": selection.location,
                "selection_length": selection.length, "key": window?.isKeyWindow == true,
                "editor_focus": window?.firstResponder === editor]
        if options.drift == "document" || options.drift == "unavailable" {
            let url = window?.representedURL?.absoluteString
            let identity = url == nil ? "absent" :
                url == "urn:takeoff-notebook:first" ? "first" :
                url == "urn:takeoff-notebook:second" ? "second" : "unknown"
            result["document"] = window?.accessibilityDocument() == url ? identity : "mismatch"
            result["window"] = window?.windowNumber
        }
        return result
    }
    private var edits = 0
    func textDidChange(_ notification: Notification) {
        guard running else { return }
        edits += 1
        audit.write("text", state)
        guard edits == 3, let mode = options.drift else { return }
        // Simulate native edits that give no external keyboard or mouse
        // event. Keep the window, field, focus and process unchanged.
        if mode == "document" || mode == "unavailable" {
            represent(mode == "document" ? "second" : nil)
        } else if mode == "selection" {
            editor.setSelectedRange(NSRange(location: 0, length: 0))
        } else {
            let selection = editor.selectedRange()
            editor.string = String(repeating: "X", count: editor.string.utf16.count)
            editor.setSelectedRange(selection)
        }
        audit.write("drift", state.merging(["mode": mode]) { _, value in value })
    }
    func textDidBeginEditing(_ notification: Notification) { if running { audit.write("begin_edit", state) } }
    func textDidEndEditing(_ notification: Notification) { if running { audit.write("end_edit", state) } }
    func textViewDidChangeSelection(_ notification: Notification) {
        if running {
            let r = editor.selectedRange()
            audit.write("selection", ["start": r.location, "length": r.length])
        }
    }
    func windowDidBecomeKey(_ notification: Notification) { if running { audit.write("focus", state) } }
    func windowDidResignKey(_ notification: Notification) { if running { audit.write("blur", state) } }
    func windowDidMove(_ notification: Notification) { if running { audit.write("moved", geometry()) } }
    func windowWillClose(_ notification: Notification) { finish("closed") }
    @objc func scrolling(_ notification: Notification) {
        guard running, let view = notification.object as? NSClipView else { return }
        audit.write("scroll", ["view": view === paper.contentView ? "notes" : "queue", "y": view.bounds.minY])
    }
    func geometry() -> Record {
        guard let window else { return [:] }
        func rect(_ screen: NSRect) -> Record {
            ["x": screen.minX, "y": top - screen.maxY, "width": screen.width, "height": screen.height,
             "cx": screen.midX, "cy": top - screen.midY]
        }
        var targets = named.mapValues { rect(window.convertToScreen($0.convert($0.bounds, to: nil))) }
        for (key, p) in [("drag_start", token.initial), ("drag_goal", token.goal)] {
            let r = NSRect(x: p.x - 15, y: p.y - 15, width: 30, height: 30)
            targets[key] = rect(window.convertToScreen(token.convert(r, to: nil)))
        }
        var result = rect(window.frame)
        result["targets"] = targets
        return result
    }
    func observe(_ event: NSEvent) {
        guard running, let window, event.window === window else { return }
        var data: Record = ["event_uptime_s": event.timestamp, "flags": event.modifierFlags.rawValue,
                            "key": window.isKeyWindow, "editor_focus": window.firstResponder === editor]
        switch event.type {
        case .keyDown, .keyUp, .flagsChanged:
            data["key_code"] = event.keyCode
            if event.type == .keyDown {
                data["repeat"] = event.isARepeat
                arrows.receive(Int(event.keyCode))
            }
        default:
            let p = window.convertPoint(toScreen: event.locationInWindow)
            data["x"] = p.x
            data["y"] = top - p.y
            if event.type == .scrollWheel { data["delta_y"] = event.scrollingDeltaY }
            if [.leftMouseDown, .rightMouseDown].contains(event.type) { data["clicks"] = event.clickCount }
        }
        audit.write(String(describing: event.type), data)
    }
    func schedule(_ t: Double, _ f: @escaping @MainActor (Notebook) -> Void) {
        let timer = Timer(timeInterval: t, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { if let self, self.running { f(self) } }
        }
        timers.append(timer)
        RunLoop.main.add(timer, forMode: .common)
    }
    // Launch and makeKeyAndOrderFront are asynchronous. Start the trial
    // clock only after the editor is reachable in the owned front window.
    func ready(deadline: TimeInterval = ProcessInfo.processInfo.systemUptime + 2, sawFocus: Bool = false) {
        guard let window else { fail("No window.") }
        let active = NSApp.isActive && window.isVisible && window.isKeyWindow &&
            NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid()
        guard active && sawFocus else {
            guard !sawFocus, ProcessInfo.processInfo.systemUptime < deadline else {
                fail("Notebook did not keep foreground focus. No trial started.")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + (active ? 0.08 : 0.02)) {
                self.ready(deadline: deadline, sawFocus: active)
            }
            return
        }
        if options.drift == "document" || options.drift == "unavailable" { represent("first") }
        guard window.makeFirstResponder(editor), window.firstResponder === editor else {
            fail("The editor did not receive focus. No trial started.")
        }
        window.displayIfNeeded()
        for view in [paper.contentView, queue.contentView] {
            view.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(scrolling(_:)),
                name: NSView.boundsDidChangeNotification, object: view)
        }
        monitors = NSEvent.addLocalMonitorForEvents(matching: [
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .leftMouseDragged,
            .mouseMoved, .keyDown, .keyUp, .flagsChanged, .scrollWheel]) { [weak self] e in
            self?.observe(e)
            return e
        }
        audit.start = ProcessInfo.processInfo.systemUptime
        running = true
        var info = geometry()
        info["pid"] = ProcessInfo.processInfo.processIdentifier
        info["window_id"] = window.windowNumber
        info["window_title"] = window.title
        info["backing_scale"] = window.backingScaleFactor
        info["utc"] = ISO8601DateFormatter().string(from: Date())
        info["duration_s"] = options.duration
        info["changes_s"] = options.changes
        info["initial"] = state
        audit.write("ready", info, publish: true)
        for time in options.changes where time < options.duration { schedule(time) { $0.updateCode() } }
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
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let menu = NSMenu()
    let main = NSMenuItem()
    menu.addItem(main)
    let application = NSMenu(title: "Takeoff Notebook")
    main.submenu = application
    application.addItem(withTitle: "Quit Takeoff Notebook", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    let edit = NSMenuItem()
    menu.addItem(edit)
    let editing = NSMenu(title: "Edit")
    edit.submenu = editing
    for (title, action, key) in [("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
                                 ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
        editing.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
    }
    app.mainMenu = menu
    guard let screen = NSScreen.main else { fail("No visible display.") }
    let visible = screen.visibleFrame
    let width = min(820, visible.width - 32)
    let height = min(590, visible.height - 108)
    guard width >= 704, height >= 465 else { fail("Test window needs at least 736 × 573 usable points.") }
    let desk = Notebook(options: options, frame: NSRect(x: 0, y: 0, width: width, height: height))
    let win = NSWindow(contentRect: desk.bounds, styleMask: [.titled, .closable],
                       backing: .buffered, defer: false, screen: screen)
    win.title = "Takeoff Notebook"
    win.isReleasedWhenClosed = false
    win.acceptsMouseMovedEvents = true
    win.contentView = desk
    win.delegate = desk
    // Keep the question label within the process-scoped proof crop.
    if CommandLine.arguments.contains("--proof-right") {
        guard NSScreen.screens.first == screen, visible.width > 880 else { fail("Use a sufficiently wide main display.") }
        win.setFrameTopLeftPoint(NSPoint(x: floor(screen.frame.maxX - width - 24), y: screen.frame.maxY - 250))
        guard visible.contains(win.frame) else { fail("The whole fixture must fit on screen.") }
    } else {
        win.setFrameTopLeftPoint(NSPoint(x: floor(visible.midX - width / 2),
                                        y: min(visible.maxY - 78, visible.midY + height / 2 + 10)))
    }
    win.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    DispatchQueue.main.async { desk.ready() }
    app.run()
}
