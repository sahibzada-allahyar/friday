import AppKit

/// Display numbers use the same order as the bar menu. Never persist these numbers as identities.
enum DisplayRequest: Equatable {
    case select(Int)
    case windows(Int?, String?)

    static func parse(_ raw: String) -> Self? {
        let text = raw.canonical
        if ["show windows", "choose window", "show all windows", "switch windows"].contains(text) {
            return .windows(nil, nil)
        }
        guard let m = text.groups(#"^(?:please )?(?:(?:switch to|go to|use|show|select|focus|move to|look at) (?:(.+?) on )?)?(?:display|screen|desktop|monitor) ([a-z0-9]+)$"#)
        else { return nil }
        let index = AppResolver.number(m[2]) ?? 0
        if m[1].isEmpty { return .select(index) }
        if m[1] != "windows" && text.groups(#"^(?:please )?show "#) != nil { return nil }
        return .windows(index, m[1] == "windows" ? nil : m[1])
    }

    // Quartz and Accessibility use top-left global coordinates, including negative origins.
    static func owner(of rect: CGRect, in screens: [CGRect]) -> Int? {
        let areas = screens.map { frame -> CGFloat in
            let part = rect.intersection(frame)
            return part.isNull ? 0 : part.width * part.height
        }
        guard let largest = areas.max(), largest > 0,
              areas.firstIndex(of: largest) == areas.lastIndex(of: largest) else { return nil }
        return areas.firstIndex(of: largest)
    }
}

extension NSScreen {
    var takeoffID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

// AppKit can announce a screen change while the capture geometry is unchanged.
// Compare values, since NSScreen instances can be replaced during a notification.
struct DisplayGeometry: Equatable {
    let id: CGDirectDisplayID
    let frame: CGRect
    let scale: CGFloat
    let rotation: Double
    let mirror: CGDirectDisplayID

    @MainActor static func current() -> [Self] {
        NSScreen.screens.map { screen in
            let id = screen.takeoffID
            return Self(id: id, frame: screen.frame, scale: screen.backingScaleFactor,
                        rotation: CGDisplayRotation(id), mirror: CGDisplayMirrorsDisplay(id))
        }
    }
}

/// A short-lived local snapshot for a user-requested window choice. No titles enter model history.
@MainActor struct DesktopWindow {
    let id: CGWindowID
    let app: AppCopy
    let name: String
    let title: String
    let frame: CGRect
    let display: CGDirectDisplayID

    static func visible(pid: pid_t? = nil) -> [Self] {
        let screens = NSScreen.screens
        let bounds = screens.map(screenRect)
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        var apps = [pid_t: AppCopy]()
        return rows.compactMap { row in
            guard row[kCGWindowLayer as String] as? Int == 0,
                let owner = row[kCGWindowOwnerPID as String] as? pid_t, owner != getpid(),
                pid == nil || owner == pid,
                let id = row[kCGWindowNumber as String] as? CGWindowID,
                let rect = row[kCGWindowBounds as String] as? [String: CGFloat],
                let x = rect["X"], let y = rect["Y"], let w = rect["Width"], let h = rect["Height"],
                w > 1, h > 1, (row[kCGWindowAlpha as String] as? Double ?? 1) > 0
            else { return nil }
            let frame = CGRect(x: x, y: y, width: w, height: h)
            guard let index = DisplayRequest.owner(of: frame, in: bounds),
                let app = apps[owner] ?? NSRunningApplication(processIdentifier: owner).flatMap(AppCopy.init),
                app.permitted, let name = row[kCGWindowOwnerName as String] as? String else { return nil }
            apps[owner] = app
            return Self(id: id, app: app, name: name, title: row[kCGWindowName as String] as? String ?? "",
                        frame: frame, display: screens[index].takeoffID)
        }
    }

    static func focusedScreen(_ pid: pid_t) -> NSScreen? {
        let screens = NSScreen.screens
        if AXIsProcessTrusted(), let frame = AX.focused(pid).flatMap(AX.frame),
            let index = DisplayRequest.owner(of: frame, in: screens.map(screenRect)) { return screens[index] }
        let ids = Set(visible(pid: pid).map(\.display))
        return ids.count == 1 ? screens.first { $0.takeoffID == ids.first } : nil
    }

    private func current() -> Bool {
        Self.visible(pid: app.pid).contains {
            $0.id == id && $0.frame == frame && $0.title == title && $0.display == display && app.matches($0.app)
        }
    }

    func focus(from original: pid_t, navigation: AppNavigation) async throws -> pid_t {
        let changed = Problem("Window changed. Choose it again.")
        guard let pid = app.pid, current() else { throw changed }
        // Activation alone suffices if there is only one possible visible destination.
        if Self.visible(pid: pid).count == 1 {
            let activated = try await navigation.open(app, from: original)
            guard activated == pid, Self.visible(pid: pid).first?.id == id, current() else { throw changed }
            return pid
        }
        guard AXIsProcessTrusted() else { throw Problem("Allow Accessibility to choose a window.", setup: .control) }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.15)
        let windows = AX.value(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
        let matches = windows.filter { window in
            guard let bounds = AX.frame(window), abs(frame.minX - bounds.minX) < 2,
                abs(frame.minY - bounds.minY) < 2, abs(frame.width - bounds.width) < 2,
                abs(frame.height - bounds.height) < 2 else { return false }
            return title.isEmpty || (AX.value(window, kAXTitleAttribute) as? String) == title
        }
        guard matches.count == 1, let window = matches.first else { throw changed }
        _ = try await navigation.open(app, from: original)
        try Task.checkCancellation()
        guard navigation.front() == pid, current() else { throw changed }
        if let focused = AX.focused(pid), !CFEqual(focused, window),
            AX.value(focused, kAXModalAttribute) as? Bool == true { throw Problem("Dismiss the dialog first.") }
        try navigation.beforeInput()
        guard AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success else { throw changed }
        for _ in 0..<20 {
            try await delay(25)
            guard navigation.front() == pid else { throw changed }
            if let focused = AX.focused(pid), CFEqual(focused, window), current() { return pid }
        }
        throw changed
    }
}
