import AppKit

// Progressively edit only the isolated test instance's bar through Accessibility.
@main @MainActor
struct TypeCorrection {
    static func ax(_ e: AXUIElement, _ k: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, k as CFString, &result) == .success ? result : nil
    }
    static func children(_ e: AXUIElement, depth: Int = 0) -> [AXUIElement] {
        if depth > 6 { return [] }
        return [e]
            + ((ax(e, kAXChildrenAttribute) as? [AXUIElement]) ?? []).flatMap { children($0, depth: depth + 1) }
    }

    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count == 5, let pid = Int32(args[1]), let editor = Int32(args[2]) else { exit(3) }
        func log(_ kind: String, _ size: Int, _ focus: Bool) throws {
            let record:[String:Any] = ["event":kind,"n":size,"focus":focus,"uptime_ms":ProcessInfo.processInfo.systemUptime*1000]
            FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject:record,options:.sortedKeys)+Data([10]))
        }
        let root=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root,0.3)
        let events=URL(fileURLWithPath:args[4])
        var started=false
        for _ in 0..<140 {
            if let s = try? String(contentsOf:events,encoding:.utf8),s.contains("text_chunk") {
                started=true
                break
            }
            try await Task.sleep(for:.milliseconds(50))
        }
        guard started, let app = NSRunningApplication(processIdentifier: pid),
            app.bundleIdentifier == "org.takeoff.desktop.tests", app.activationPolicy == .accessory,
            let fixture = NSRunningApplication(processIdentifier: editor),
            fixture.executableURL?.lastPathComponent == "Takeoff Notebook"
        else { exit(4) }
        try await Task.sleep(for:.milliseconds(475))
        func all() -> [AXUIElement] {
            (ax(root, kAXWindowsAttribute) as? [AXUIElement] ?? []).flatMap { children($0) }
        }
        func isNamed(_ e: AXUIElement, _ s: String) -> Bool {
            [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].contains {
                ax(e, $0) as? String == s
            }
        }
        func find(_ s: String) -> AXUIElement? { all().first { isNamed($0, s) } }

        guard let field=find("Ask FRIDAY"),let send=find("Send instruction"),
              ax(field,kAXValueAttribute) as? String == "" else { exit(5) }
        _ = AXUIElementSetAttributeValue(field,kAXFocusedAttribute as CFString,kCFBooleanTrue)
        let instruction="Keep the heading and number the bullets."
        for n in 1...instruction.count {
            let partial=String(instruction.prefix(n))
            guard !app.isTerminated, !fixture.isTerminated,
                AXUIElementSetAttributeValue(field,kAXValueAttribute as CFString,partial as CFString) == .success,
                ax(field,kAXValueAttribute) as? String == partial else { exit(6) }
            try log("field",n,ax(field,kAXFocusedAttribute) as? Bool == true)
            try await Task.sleep(for:.milliseconds(42))
        }
        try log("submit",instruction.count,ax(field,kAXFocusedAttribute) as? Bool == true)
        guard AXUIElementPerformAction(send,kAXPressAction as CFString) == .success else { exit(7) }
    }
}
