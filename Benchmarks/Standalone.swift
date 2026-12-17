import AppKit

/// Read or exercise the *ordinary* Takeoff instance opened from the specified
/// bundle. No settings changes, screen grab, mic input or message to the cloud.
/// The optional local edit requires the test app's window to be in front.
@main @MainActor struct Standalone {
    static func value(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
        var field: CFTypeRef?
        return AXUIElementCopyAttributeValue(node, key as CFString, &field) == .success ? field : nil
    }
    static func tree(_ node: AXUIElement, depth: Int = 0) -> [AXUIElement] {
        if depth > 5 { return [] }
        let children = value(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
        return [node] + children.flatMap { tree($0, depth: depth + 1) }
    }
    static func check(_ flag: Bool, _ message: String) {
        if !flag {
            FileHandle.standardError.write(Data((message + "\n").utf8))
            exit(2)
        }
    }
    static func report(_ event: String, _ extra: [String: Any] = [:]) {
        var fields = extra
        fields["event"] = event
        fields["uptime_ms"] = ProcessInfo.processInfo.systemUptime * 1000
        FileHandle.standardOutput.write(
            try! JSONSerialization.data(withJSONObject: fields, options: .sortedKeys) + Data([10]))
    }
    static func main() async throws {
        let args = CommandLine.arguments
        check(args.count >= 2, "Expected path to Takeoff.app")
        let path = URL(fileURLWithPath: args[1]).resolvingSymlinksInPath().standardizedFileURL
        guard let id = Bundle(url: path)?.bundleIdentifier,
            ["org.takeoff.desktop", "org.takeoff.desktop.local", "org.takeoff.desktop.friday", "org.takeoff.desktop.friday.local", "org.takeoff.desktop.preview", "org.takeoff.desktop.candidate"].contains(id) else { exit(2) }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter
        {
            $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path.utf8.elementsEqual(path.path.utf8) == true
                && $0.activationPolicy == .regular
        }
        check(apps.count == 1, "Open exactly one ordinary instance of the named app.")
        let app = apps[0]
        func isolated() -> Bool {
            guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "com.apple.systempreferences"
            else { return false }
            return NSWorkspace.shared.runningApplications.allSatisfy { other in
                let key = other.bundleIdentifier ?? ""
                return other.processIdentifier == app.processIdentifier ||
                    !(key == "org.takeoff.desktop" || key.hasPrefix("org.takeoff.desktop."))
            }
        }
        check(isolated(), "Close other FRIDAY or Takeoff controllers before the check.")
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.35)
        func all() -> [AXUIElement] {
            (value(root, kAXWindowsAttribute) as? [AXUIElement] ?? []).flatMap { tree($0) }
        }
        func find(_ name: String) -> AXUIElement? {
            all().first { element in
                [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].contains {
                    value(element, $0) as? String == name
                }
            }
        }
        func press(_ name: String) -> Bool {
            guard let item = find(name) else { return false }
            return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
        }
        func status() -> String {
            for e in all() {
                if let s = value(e, kAXValueAttribute) as? String, (s.hasPrefix("Screen ") || s.hasPrefix("Mic ")),
                    s.contains("Control"), s.contains("Mic")
                {
                    return s
                }
            }
            let names = ["Microphone", "Screen Recording", "Accessibility"]
            let rows = all().compactMap { value($0, kAXDescriptionAttribute) as? String }
                .filter { row in names.contains { row.hasPrefix($0 + ", ") } }
            if rows.count == 3 { return rows.joined(separator: "    ") }
            if find("Save and return") != nil { return "settings open" }
            return "settings closed"
        }
        if args.contains("--local-preflight") {
            check(isolated() && status() == "settings closed" && all().contains {
                value($0, kAXValueAttribute) as? String == "Ready • On-device controls"
            }, "Requires one local, ready copy and no permission setup in progress.")
            return
        }
        if args.contains("--settings") && status() == "settings closed" {
            check(press("Settings"), "Settings button unavailable.")
            try await Task.sleep(for: .milliseconds(400))
        }
        report(
            "ordinary",
            ["pid": app.processIdentifier, "access": status(), "panel": find("Send instruction") != nil])
        guard let receiverID = args.firstIndex(of: "--notebook-pid"), receiverID + 1 < args.count,
            let pid = Int32(args[receiverID + 1])
        else { return }
        guard let fixture = NSRunningApplication(processIdentifier: pid),
            fixture.executableURL?.lastPathComponent == "Takeoff Notebook"
        else { exit(2) }
        check(status() == "settings closed", "Close settings before the supervised smoke test.")
        func scope(_ typing:Bool=false) -> Bool {
            guard isolated(), fixture.isActive, !fixture.isTerminated, !app.isTerminated else { return false }
            let target = AXUIElementCreateApplication(pid)
            guard let win = value(target, kAXFocusedWindowAttribute) else { return false }
            let window = win as! AXUIElement
            guard value(window,kAXTitleAttribute) as? String=="Takeoff Notebook" else { return false }
            if typing {
                guard let f=value(target,kAXFocusedUIElementAttribute),
                      value(f as! AXUIElement,kAXRoleAttribute) as? String==kAXTextAreaRole,
                      value(f as! AXUIElement,kAXValueAttribute) as? String=="" else {return false}
            }
            let candidates=tree(window).filter { value($0,kAXRoleAttribute) as? String==kAXButtonRole && value($0,kAXTitleAttribute) as? String=="Pin" }
            guard candidates.count==1,let pin=candidates.first,
                let pos=value(pin,kAXPositionAttribute),let size=value(pin,kAXSizeAttribute) else {return false}
            var pt=CGPoint.zero,sz=CGSize.zero; var hit:AXUIElement?;var owner:pid_t=0
            guard AXValueGetValue(pos as! AXValue,.cgPoint,&pt), AXValueGetValue(size as! AXValue,.cgSize,&sz),
                  AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(pt.x+sz.width/2),Float(pt.y+sz.height/2),&hit) == .success,
                  let item=hit,AXUIElementGetPid(item,&owner) == .success,owner==pid,CFEqual(item,pin) else {return false}
            return true
        }
        func send(_ text: String) async throws {
            check(scope(text.hasPrefix("type ")), "Test document is not in front.")
            guard let field = find("Ask FRIDAY") else { exit(3) }
            check(
                (value(field, kAXValueAttribute) as? String ?? "").isEmpty,
                "Refusing to replace a pending draft.")
            check(
                AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, text as CFString)
                    == .success,
                "Input field unavailable.")
            check(scope(text.hasPrefix("type ")) && value(field, kAXValueAttribute) as? String == text, "Test context changed.")
            check(press("Send instruction"), "No input sent.")
            report("submitted", ["pin_checked": true])
            try await Task.sleep(for: .milliseconds(750))
            let ready = all().contains {
                value($0, kAXValueAttribute) as? String == "Ready for your next instruction"
            }
            report("after", ["ready": ready])
            check(ready, "Local command did not finish. Check access and target.")
        }
        // These commands have a local parser path. Require local mode before label resolution,
        // which can otherwise fall back to remote planning on a missing label.
        check(
            all().contains { (value($0, kAXValueAttribute) as? String) == "Ready • On-device controls" },
            "Requires a fresh local-only session with Screen Recording permission.")
        try await send("type Takeoff local test")
        try await send("show me Pin")
        try await send("click it")
        try await send("clear drawings")
        report("hide", ["pressed": press("Hide FRIDAY")])
    }
}
