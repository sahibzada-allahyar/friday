// Disposable receiver for Benchmarks/selection.py. AppKit interprets every key.
import Cocoa
import Carbon

private func milliseconds() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }

@main @MainActor
private final class Receiver: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let names = ["Silver", "Gold", "Bronze", "Orange", "Green", "Violet", "Red"]
    let table = NSTableView()
    let log: FileHandle
    let mode: String
    var first: Bool { table.window?.firstResponder === table }
    var reverse: Bool { ["reverse", "status"].contains(mode) }
    var start: Int { reverse ? 5 : 1 }
    var expected: Int {
        switch mode {
        case "forward", "shift": return 4
        case "reverse", "status": return 3
        default: return 0
        }
    }
    var readySince: Double?
    var ready = false, changed = false
    var down = 0, up = 0
    var monitor: Any?

    init(_ mode: String, file: String) {
        let url = URL(fileURLWithPath: file)
        guard ["forward", "shift", "reverse", "status", "focus", "drift", "cancel", "offline"].contains(mode),
              url.lastPathComponent == "truth.jsonl",
              url.deletingLastPathComponent().lastPathComponent == mode else { exit(2) }
        let fd = open(file, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { exit(2) }
        log = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        self.mode = mode
        super.init()
    }

    func record(_ event: String, _ extra: [String: Any] = [:]) {
        var row = extra
        row["event"] = event
        row["ms"] = milliseconds()
        row["selected"] = table.selectedRow
        row["first"] = first
        do { try log.write(contentsOf: JSONSerialization.data(withJSONObject: row) + Data([10])) }
        catch { exit(3) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { names.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let label = NSTextField(labelWithString: names[row])
        label.font = .systemFont(ofSize: 18)
        label.alignment = .center
        return label
    }
    func tableViewSelectionDidChange(_ note: Notification) {
        if ready { record("changed") }
    }

    func makeWindow() -> NSWindow {
        guard let screen = NSScreen.screens.first else { exit(2) }
        let root = NSView(frame: CGRect(x: 0, y: 0, width: 352, height: 278))
        let window = NSWindow(contentRect: root.bounds, styleMask: .titled, backing: .buffered,
                              defer: false, screen: screen)
        window.title = "Takeoff Notebook"
        window.contentView = root
        let inset = screen.visibleFrame
        let x = ["shift", "status"].contains(mode) ? inset.maxX - 436 : inset.minX + 104
        window.setFrameTopLeftPoint(CGPoint(x: x, y: inset.maxY - 114))
        guard inset.contains(window.frame) else { exit(2) }

        let pane = NSScrollView(frame: root.bounds.insetBy(dx: 12, dy: 12))
        root.addSubview(pane)
        pane.hasHorizontalScroller = false
        pane.hasVerticalScroller = false
        pane.borderType = .noBorder
        table.frame = pane.bounds
        table.style = reverse ? .sourceList : .fullWidth
        table.headerView = nil
        table.rowHeight = 34
        table.intercellSpacing = .zero
        table.usesAutomaticRowHeights = false
        table.allowsColumnSelection = false
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = false
        let column = NSTableColumn(identifier: .init("samples"))
        column.isEditable = false
        column.width = pane.bounds.width
        table.addTableColumn(column)
        table.delegate = self
        table.dataSource = self
        pane.documentView = table
        table.reloadData()
        table.selectRowIndexes([start], byExtendingSelection: false)
        root.layoutSubtreeIfNeeded()
        guard window.makeFirstResponder(table), table.selectedRow == start else { exit(3) }
        return window
    }

    // Only events delivered to this disposable app. Refuse modifiers, extra
    // keys or a changed target. Never synthesize or forward global input.
    func observe(_ window: NSWindow) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [
            .keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp, .leftMouseDragged,
            .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel
        ]) { [self] e in
            guard ready, !changed, window.isKeyWindow, NSApp.isActive, first,
                  e.type == .keyDown || e.type == .keyUp, !e.isARepeat,
                  e.cgEvent?.getIntegerValueField(.eventSourceUserData) == 0x54_414b_454f_4646,
                  e.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                  e.keyCode == UInt16(reverse ? kVK_UpArrow : kVK_DownArrow),
                  e.type == .keyDown ? (down == up && down < expected) : down == up + 1
            else { exit(3) }
            record("edge", ["code": Int(e.keyCode), "down": e.type == .keyDown])
            if e.type == .keyDown { down += 1 } else { up += 1 }
            return e
        }
    }

    func run(duration: Double) {
        let parent = getppid()
        guard parent > 1 else { exit(2) }
        let window = makeWindow()
        observe(window)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let began = milliseconds(), end = began + duration * 1000
        Timer.scheduledTimer(withTimeInterval: 0.045, repeats: true) { [self] _ in
            MainActor.assumeIsolated {
                let now = milliseconds()
                guard getppid() == parent, now < end + 1600, window.isVisible,
                      window.attachedSheet == nil, NSApp.modalWindow == nil else { exit(3) }
                guard window.isKeyWindow, NSApp.isActive,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() else {
                    if ready || now > began + 1700 { exit(3) }
                    readySince = nil
                    return
                }
                if !ready {
                    guard let rows = CGWindowListCopyWindowInfo([.optionIncludingWindow, .excludeDesktopElements],
                                               CGWindowID(window.windowNumber)) as? [[String: Any]], rows.count == 1,
                          rows[0][kCGWindowOwnerPID as String] as? pid_t == getpid(),
                          rows[0][kCGWindowIsOnscreen as String] as? Bool == true,
                          first, table.selectedRow == start else { exit(3) }
                    if readySince == nil { readySince = now }
                    guard now - readySince! >= 250 else { return }
                    ready = true
                    record("ready")
                    let info: [String: Any] = ["pid": getpid(), "window_id": window.windowNumber]
                    guard let line = try? JSONSerialization.data(withJSONObject: info) else { exit(3) }
                    FileHandle.standardOutput.write(line + Data([10]))
                }
                if !changed && (mode == "focus" || mode == "drift") && now > began + 4000 {
                    changed = true
                    if mode == "focus" { window.makeFirstResponder(nil) }
                    else { table.selectRowIndexes([4], byExtendingSelection: false) }
                    record("drift")
                }
                guard first || (mode == "focus" && changed) else { exit(3) }
                if now >= end {
                    guard ready, up == down else { exit(3) }
                    record("summary", ["down": down, "up": up])
                    exit(0)
                }
            }
        }
        NSApp.run()
    }

    static func main() {
        let args = CommandLine.arguments
        guard isatty(1) == 0, args.count == 7, args[1] == "--duration", args[3] == "--log",
              args[5] == "--text", let seconds = Double(args[2]), (5...14).contains(seconds) else { exit(2) }
        NSApplication.shared.setActivationPolicy(.regular)
        Receiver(args[6], file: args[4]).run(duration: seconds)
    }
}
