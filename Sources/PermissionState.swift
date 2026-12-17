import AVFoundation

/// Keep optional voice separate from the same desktop checks used at execution time.
struct PermissionState: Equatable {
    let desktop: DesktopAccess
    let microphone: AVAuthorizationStatus

    static func current() -> Self {
        Self(desktop: .current(), microphone: AVCaptureDevice.authorizationStatus(for: .audio))
    }

    var completed: Int { (desktop.screen ? 1 : 0) + (desktop.control ? 1 : 0) }
    var ready: Bool { desktop.complete }

    enum Permission: CaseIterable {
        case microphone, screen, control

        var name: String {
            switch self {
            case .screen: "Screen Recording"
            case .control: "Accessibility"
            case .microphone: "Microphone"
            }
        }
        var pane: String {
            switch self {
            case .screen: "ScreenCapture"
            case .control: "Accessibility"
            case .microphone: "Microphone"
            }
        }
    }

    enum Status: String {
        case enabled = "Enabled", off = "Off", partial = "Limited", unrequested = "Not requested"
        case denied = "Denied", restricted = "Restricted"
    }

    func status(_ permission: Permission) -> Status {
        switch permission {
        case .screen: return desktop.screen ? .enabled : .off
        case .control: return desktop.control ? .enabled : (desktop.accessibility ? .partial : .off)
        case .microphone:
            switch microphone {
            case .notDetermined: return .unrequested
            case .authorized: return .enabled
            case .denied: return .denied
            case .restricted: return .restricted
            @unknown default: return .off
            }
        }
    }

    // A permission request can be pending until relaunch. Keep the next choice reachable.
    func next(after attempts: Set<Permission>) -> Permission? {
        guard !ready else { return nil }
        if microphone == .notDetermined && completed == 0 && attempts.isEmpty { return .microphone }
        let missing = [Permission.screen, .control].filter { status($0) != .enabled }
        return missing.first { !attempts.contains($0) } ?? missing.first
    }

    var summary: String {
        "Mic \(status(.microphone).rawValue)    Screen \(status(.screen).rawValue)    Control \(status(.control).rawValue)"
    }

    enum Action { case request, settings, none }
    func action(_ permission: Permission, attempted: Bool) -> Action {
        switch status(permission) {
        case .restricted: return .none
        case .unrequested: return .request
        case .off where !attempted && permission != .microphone: return .request
        default: return .settings
        }
    }
}
