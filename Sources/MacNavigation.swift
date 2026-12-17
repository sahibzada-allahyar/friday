import AppKit

/// Only standalone user requests may open these system surfaces. Never choose a result
/// or change a setting on the user's behalf.
enum MacNavigation: Equatable {
    case spotlight(String?)
    case controlCentre

    static func parse(_ raw: String) -> Self? {
        let text = Local.navigationText(raw).replacingOccurrences(
            of: #"^(?:please |(?:friday|takeoff)[, ]+|can you |could you )+"#, with: "",
            options: [.regularExpression, .caseInsensitive])
        if text.canonical.groups(#"^(?:(?:press|hit|use) )?(?:command|cmd|⌘)(?:\s*\+\s*|[ -]+| plus | and )space(?: ?bar)?(?: please)?$"#) != nil {
            return .spotlight(nil)
        }
        if text.canonical.groups(#"^(?:(?:open|open up|use|show) )?spotlight(?: search)?(?: to (?:search for|find) an app)?$|^search for an app(?: on my (?:mac|computer))?$"#) != nil {
            return .spotlight(nil)
        }
        if let match = text.canonical.groups(
            #"^(?:open|open up|show|bring up|launch|go to|switch to) (?:the )?(spotlight(?: search)?|control cent(?:re|er)|control panel)$"#) {
            return match[1].hasPrefix("spotlight") ? .spotlight(nil) : .controlCentre
        }
        if let query = text.groups(#"^(?:search (?:in )?spotlight for|(?:open|use) spotlight to (?:find|search for|look up)) (.+)$"#)?[1].trim,
           query.count <= 128, !query.isEmpty,
           query.rangeOfCharacter(from: .controlCharacters) == nil,
           query.groups(#"\b(?:then|and (?:open|click|type|press|launch|run))\b"#) == nil {
            return .spotlight(query)
        }
        return nil
    }

    var op: String { self == .controlCentre ? "control_centre" : "spotlight" }

    @MainActor func show(from original: pid_t, beforeInput: () throws -> Void) async throws -> pid_t {
        let workspace = NSWorkspace.shared
        func front() -> pid_t? { workspace.frontmostApplication?.processIdentifier }
        try Task.checkCancellation()
        guard original > 0, front() == original else { throw Problem("The active app changed. Please try again.") }
        switch self {
        case .spotlight(let query):
            let url = URL(fileURLWithPath: "/System/Library/CoreServices/Spotlight.app")
            let app: NSRunningApplication
            if let current = workspace.frontmostApplication, current.bundleURL?.path == url.path {
                app = current
            } else {
                try beforeInput()
                app = try await workspace.openApplication(at: url, configuration: .init())
            }
            let pid = app.processIdentifier
            guard app.bundleIdentifier == "com.apple.Spotlight", app.bundleURL?.path == url.path else {
                throw Problem("Couldn’t verify Spotlight.")
            }
            for _ in 0..<40 {
                try Task.checkCancellation()
                let focused = AX.value(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute)
                var focusedPID: pid_t = 0
                if let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() {
                    AXUIElementGetPid(focused as! AXUIElement, &focusedPID)
                }
                // Spotlight can own the search field while the underlying app remains frontmost.
                if front() == pid || (front() == original && focusedPID == pid) {
                    guard let query else { return pid }
                    guard AXIsProcessTrusted() else { throw Problem("Allow Accessibility to search Spotlight.", setup: .control) }
                    let target = KeyboardTarget.read(pid)
                    if let field = target.field, !target.secure,
                       AX.value(field, kAXRoleAttribute) as? String == kAXTextFieldRole,
                       AX.value(field, kAXValueAttribute) as? String == "",
                       front() == pid || (front() == original && focusedPID == pid),
                       target.permits(KeyboardTarget.read(pid)) {
                        try Task.checkCancellation()
                        try beforeInput()
                        guard AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, query as CFString) == .success,
                              AX.value(field, kAXValueAttribute) as? String == query else { break }
                        return pid
                    }
                } else if front() != original { break }
                try await delay(40)
            }
            throw Problem("Couldn’t verify Spotlight or its empty search field. Press ⌘ Space to search manually.")
        case .controlCentre:
            guard AXIsProcessTrusted() else { throw Problem("Allow Accessibility to open Control Centre.", setup: .control) }
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter")
                .filter { $0.bundleURL?.path == "/System/Library/CoreServices/ControlCenter.app" }
            let unavailable = Problem("Couldn’t verify Control Centre. Open it from the menu bar.")
            guard apps.count == 1, let app = apps.first else { throw unavailable }
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.15)
            guard let menu = AX.value(root, kAXExtrasMenuBarAttribute), CFGetTypeID(menu) == AXUIElementGetTypeID(),
                  let items = AX.value(menu as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] else { throw unavailable }
            let matches = items.filter { item in
                let id = AX.value(item, kAXIdentifierAttribute) as? String
                let label = AX.value(item, kAXDescriptionAttribute) as? String
                return id == "com.apple.menuextra.controlcenter" || label == "Control Centre" || label == "Control Center"
            }
            func windows() -> [AXUIElement] { AX.value(root, kAXWindowsAttribute) as? [AXUIElement] ?? [] }
            guard matches.count == 1, let button = matches.first, windows().isEmpty,
                  front() == original else { throw unavailable }
            try Task.checkCancellation()
            try beforeInput()
            guard AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else { throw unavailable }
            for _ in 0..<20 {
                try await delay(50)
                if !windows().isEmpty { return app.processIdentifier }
            }
            throw unavailable
        }
    }
}
