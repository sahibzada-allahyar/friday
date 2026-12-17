import AppKit

// Launch an ordinary app through LaunchServices. Operate only on the fresh PID's own UI.
// No --scenario switch, synthetic desktop events, permission changes, microphone or remote prompt.
@main @MainActor
struct Launch {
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
        let url = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
        guard let id = Bundle(url: url)?.bundleIdentifier,
            ["org.takeoff.desktop", "org.takeoff.desktop.local", "org.takeoff.desktop.friday", "org.takeoff.desktop.friday.local", "org.takeoff.desktop.preview", "org.takeoff.desktop.candidate"].contains(id) else { exit(2) }
        func isolated(_ owner: pid_t? = nil) -> Bool {
            NSWorkspace.shared.runningApplications.allSatisfy { other in
                let key = other.bundleIdentifier ?? ""
                return other.processIdentifier == owner ||
                    !(key == "org.takeoff.desktop" || key.hasPrefix("org.takeoff.desktop."))
            }
        }
        guard isolated() else { exit(3) }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.allowsRunningApplicationSubstitution = false
        let now = { ProcessInfo.processInfo.systemUptime * 1000 }
        let start = now()
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        guard app.bundleURL?.standardizedFileURL.path.utf8.elementsEqual(url.path.utf8) == true,
              app.bundleIdentifier == id, isolated(app.processIdentifier) else {
            exit(3)
        }
        let pid = app.processIdentifier
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.5)
        func all() -> [AXUIElement] {
            (ax(root, kAXWindowsAttribute) as? [AXUIElement] ?? []).flatMap { children($0) }
        }
        func isNamed(_ e: AXUIElement, _ s: String) -> Bool {
            [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].contains {
                ax(e, $0) as? String == s
            }
        }
        func find(_ s: String) -> AXUIElement? { all().first { isNamed($0, s) } }
        for _ in 0..<50 {
            if app.isFinishedLaunching && find("Send instruction") != nil { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        func windows() -> [String] {
            let list =
                CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] ?? []
            return list.filter { $0[kCGWindowOwnerPID as String] as? Int32 == pid }.compactMap {
                $0[kCGWindowName as String] as? String
            }.filter { !$0.isEmpty }
        }
        var report: [String: Any] = [
            "pid": pid, "finished": app.isFinishedLaunching, "panel_probe_ms": now() - start,
            "visible": windows(), "regular": app.activationPolicy == .regular,
            "send_button": find("Send instruction") != nil,
        ]
        for e in all() {
            if let label = ax(e, kAXValueAttribute) as? String, label.hasPrefix("Screen "),
                label.contains("Control"), label.contains("Mic")
            {
                report["access"] = label
            }
        }
        if isolated(pid), let field = find("Ask FRIDAY"), let send = find("Send instruction") {
            let note = "add a note saying Launch check"
            if AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, note as CFString) == .success,
                ax(field, kAXValueAttribute) as? String == note
            {
                report["submitted"] = isolated(pid) && AXUIElementPerformAction(send, kAXPressAction as CFString) == .success
                try? await Task.sleep(for: .milliseconds(500))
                report["field_cleared"] = ax(field, kAXValueAttribute) as? String == ""
                report["accepted"] = all().contains {
                    let state = ax($0, kAXValueAttribute) as? String ?? ""
                    return state == "Ready for your next instruction" || state.hasPrefix("Open Settings")
                }
                report["windows_after"] = windows()
            }
        }
        if let close = find("Hide FRIDAY") {
            report["hidden"] = AXUIElementPerformAction(close, kAXPressAction as CFString) == .success
            try? await Task.sleep(for: .milliseconds(900))
            report["windows_hidden"] = windows()
        }
        report["quit_requested"] = app.terminate()
        for _ in 0..<30 {
            if app.isTerminated { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        report["quit"] = app.isTerminated
        FileHandle.standardOutput.write(
            try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .prettyPrinted])
                + Data([10]))
    }
}
