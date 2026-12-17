// Standalone, network-free AppKit target for delayed, disabled and moved controls.
// All actions increment local counters. The log contains this window's own clicks.
import AppKit

@MainActor final class Form: NSView, NSWindowDelegate {
    let mode: String
    let file: FileHandle
    var start = 0.0
    var monitor: Any?
    var status = NSTextField(labelWithString: "")
    var controls = [String: NSButton]()
    var counts = [String: Int]()
    var finished = false
    let left = NSRect(x: 42, y: 58, width: 220, height: 38)
    let right = NSRect(x: 374, y: 58, width: 220, height: 38)
    init(mode: String, file: FileHandle) {
        self.mode = mode
        self.file = file
        super.init(frame: NSRect(x:0,y:0,width:640,height:350))
        text("Field notes    /    North Garden", x:36, y:275, size:26)
        text("Draft 04     •     Local demonstration only", x:36, y:238, size:15)
        status = text("", x:36, y:176, size:19)
    }
    required init?(coder: NSCoder) { fatalError() }

    @discardableResult func text(_ s: String, x: CGFloat, y: CGFloat, size: CGFloat) -> NSTextField {
        let v = NSTextField(labelWithString:s)
        v.frame = NSRect(x:x, y:y, width:562, height:size+12)
        v.font = NSFont.systemFont(ofSize:size, weight:size>20 ? .bold : .medium)
        addSubview(v)
        return v
    }
    func log(_ event: String, _ fields: [String:Any] = [:]) {
        var d = fields
        let now = ProcessInfo.processInfo.systemUptime
        d["event"] = event
        d["uptime_s"] = now
        d["t_ms"] = (now-start)*1000
        var row = try! JSONSerialization.data(withJSONObject:d,options:[.sortedKeys])
        row.append(10)
        file.write(row)
        if event == "ready" || event == "summary" { FileHandle.standardOutput.write(row) }
    }
    func after(_ seconds: Double, _ block: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline:.now()+seconds) { [weak self] in
            guard let self, !self.finished else { return }
            block()
        }
    }
    func button(_ title:String, _ rect:NSRect, enabled:Bool = true) {
        let b = NSButton(title:title, target:self, action:#selector(press(_:)))
        b.bezelStyle = .rounded
        b.controlSize = .large
        b.frame = rect
        b.isEnabled = enabled
        addSubview(b)
        controls[title] = b
    }
    func stage(_ name:String) {
        window?.displayIfNeeded()
        let fields: [String:Any] = controls.mapValues { b in
            ["x":b.frame.midX,"y":b.frame.midY,"enabled":b.isEnabled] as [String:Any]
        }
        log("stage",["name":name,"status":status.stringValue,"buttons":fields])
    }
    func dialog() {
        let panel = NSBox(frame:NSRect(x:20,y:26,width:600,height:200))
        panel.title = "Preview options"
        panel.titleFont = .systemFont(ofSize:15,weight:.semibold)
        addSubview(panel)
        status.removeFromSuperview()
        status = text("A preview is ready. Keep this draft?",x:50,y:139,size:18)
        button("Keep Draft",left)
        button("Go Back",right)
        stage("dialog")
    }
    @objc func press(_ b: NSButton) {
        counts[b.title, default:0] += 1
        log("pressed",["title":b.title,"count":counts[b.title]!])
        if b.title == "Build Preview" {
            status.stringValue = "Preparing a preview…"
            b.removeFromSuperview()
            controls.removeValue(forKey:b.title)
            stage("working")
            after(3) { [weak self] in self?.dialog() }
        } else {
            status.stringValue = "Last action    "+b.title+"    × "+String(counts[b.title]!)
            stage("result")
        }
    }
    func ready(duration:Double) {
        guard let window else { fatalError() }
        start = ProcessInfo.processInfo.systemUptime
        monitor = NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown]) { [weak self] event in
            if let self, event.window === self.window {
                let p = self.convert(event.locationInWindow,from:nil)
                let name = self.controls.first { $0.value.frame.contains(p) }?.key ?? "other"
                self.log("mouse",["x":p.x,"y":p.y,"title":name,
                                  "enabled":self.controls[name]?.isEnabled ?? false])
            }
            return event
        }
        switch mode {
        case "disabled":
            status.stringValue = "Read-only draft. Editing is unavailable."
            button("Apply Changes",left,enabled:false)
        case "late":
            status.stringValue = "Loading preview…"
            after(3) { [weak self] in
                guard let self else { return }
                self.status.stringValue = "Preview is ready."
                self.button("Open Preview",self.right)
                self.stage("available")
            }
        case "dialog":
            status.stringValue = "This draft is ready for a preview."
            button("Build Preview",left)
        case "review","inference":
            let target = mode == "review" ? "Publish" : "Open Preview"
            status.stringValue = "Current selection    North Garden"
            button(target,left)
            after(mode=="review" ? 1.6 : 1.05) { [weak self] in
                guard let self else { return }
                self.controls[target]?.frame = self.right
                self.button("Archive Copy",self.left)
                self.status.stringValue = "Current selection    South Garden"
                self.stage("moved")
            }
        case "cover":
            status.stringValue = "Preparing editor…"
            button("Open Preview",left)
            let panel = NSBox(frame:NSRect(x:24,y:30,width:260,height:104))
            panel.boxType = .custom
            panel.fillColor = .windowBackgroundColor
            panel.isTransparent = false
            addSubview(panel)
            let badge = text("Loading…",x:83,y:65,size:18)
            after(3) { [weak self] in
                panel.removeFromSuperview()
                badge.removeFromSuperview()
                self?.status.stringValue = "Preview is ready."
                self?.stage("restored")
            }
        default: fatalError("Unexpected test mode")
        }
        log("ready",["pid":getpid(),"window_id":window.windowNumber,"window_title":window.title,
                    "mode":mode,"duration_s":duration,"scale":window.backingScaleFactor])
        stage("initial")
        after(duration) { [weak self] in self?.finish("timer") }
    }
    func windowWillClose(_ notification: Notification) { finish("closed") }
    func finish(_ reason:String) {
        guard !finished else { return }
        finished = true
        if let monitor { NSEvent.removeMonitor(monitor) }
        log("summary",["counts":counts,"reason":reason])
        file.synchronizeFile()
        NSApp.terminate(nil)
    }
}

MainActor.assumeIsolated {
    let args = CommandLine.arguments
    func arg(_ key:String) -> String {
        guard let i = args.firstIndex(of:key), i+1<args.count else { fatalError("Missing argument") }
        return args[i+1]
    }
    let fd = open(arg("--log"),O_CREAT|O_EXCL|O_WRONLY,0o600)
    guard fd >= 0, let d = Double(arg("--duration")), (1...90).contains(d) else { exit(2) }
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let v = Form(mode:arg("--text"),file:FileHandle(fileDescriptor:fd,closeOnDealloc:true))
    let window = NSWindow(contentRect:v.frame,styleMask:[.titled,.closable],backing:.buffered,defer:false)
    window.title = "Takeoff Notebook"
    window.contentView = v
    window.delegate = v
    window.isReleasedWhenClosed = false
    let visible = NSScreen.main!.visibleFrame
    window.setFrameTopLeftPoint(NSPoint(x:visible.midX-320,y:visible.maxY-170))
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps:true)
    v.ready(duration:d)
    app.run()
}
