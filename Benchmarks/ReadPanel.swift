// Passive. Accept only an independently launched developer-test bundle and its synthetic receiver.
import AppKit
import Carbon
@main @MainActor enum ReadPanel {
    static func main() {
        let args = CommandLine.arguments
        guard args.count == 5, let pid=pid_t(args[1]), let target=pid_t(args[2]), target > 1, pid > 1, pid != target,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == target,
              let p = NSRunningApplication(processIdentifier:pid), p.bundleIdentifier == "org.takeoff.desktop.tests",
              p.executableURL?.standardizedFileURL.path == args[3],
              NSRunningApplication(processIdentifier:target)?.executableURL?.lastPathComponent == "Takeoff Notebook",
              AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { exit(2) }
        let owner = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(owner,0.12)
        let deadline = ProcessInfo.processInfo.systemUptime + 0.28
        var approval = false, title = false, coords = false, body = false, seen = 0
        func value(_ node: AXUIElement, _ attr: String) -> Any? {
            var item: CFTypeRef?
            guard AXUIElementCopyAttributeValue(node, attr as CFString, &item) == .success else { return nil }
            return item
        }
        func inspect(_ node: AXUIElement, _ depth: Int) {
            var process: pid_t = 0
            guard !p.isTerminated, seen < 120, depth <= 12, ProcessInfo.processInfo.systemUptime < deadline,
                  AXUIElementGetPid(node, &process) == .success, process == pid else { return }
            seen += 1
            for key in [kAXTitleAttribute,kAXDescriptionAttribute,kAXValueAttribute] {
                guard let s = value(node,key) as? String else { continue }
                if s == "Allow once" { approval = true }
                if s == "Review this step before continuing" { title = true }
                if s.contains("Select text in the focused editor.") { body = true }
                if s.contains(args[4]) { coords = true }
            }
            for sub in value(node,kAXChildrenAttribute) as? [AXUIElement] ?? [] { inspect(sub,depth+1) }
        }
        let panels = value(owner,kAXWindowsAttribute) as? [AXUIElement] ?? []
        for panel in panels { inspect(panel,0) }
        guard !p.isTerminated, NSWorkspace.shared.frontmostApplication?.processIdentifier == target else { exit(2) }
        let row: [String: Any] = ["uptime":ProcessInfo.processInfo.systemUptime * 1000,
                                  "windows":panels.count,"seen":seen,"approval":approval,
                                  "title":title,"body":body,"coordinates":coords]
        print(String(decoding:try! JSONSerialization.data(withJSONObject:row,options:.sortedKeys),as:UTF8.self))
    }
}
