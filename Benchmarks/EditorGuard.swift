// Run before a supervised test or as run.py's passive operator. No event posting.
import AppKit
import Carbon

@main struct EditorGuard {
    private static func halt(_ reason: String) -> Never {
        FileHandle.standardError.write(Data("Stopped editor trial. \(reason)\n".utf8))
        exit(2)
    }
    private static func desktop(pid: pid_t? = nil, window: CGWindowID? = nil) {
        guard let s = CGSessionCopyCurrentDictionary() as? [String: Any],
              s[kCGSessionOnConsoleKey as String] as? Bool == true,
              s[kCGSessionLoginDoneKey as String] as? Bool == true,
              s[kCGSessionUserIDKey as String] as? UInt32 == getuid(),
              s["CGSSessionScreenIsLocked"] as? Bool != true,
              CGDisplayIsAsleep(CGMainDisplayID()) == 0, !IsSecureEventInputEnabled(),
              AXIsProcessTrusted(), CGPreflightPostEventAccess(), CGPreflightScreenCaptureAccess(),
              let front = NSWorkspace.shared.frontmostApplication,
              let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
        else { halt("Use an authorized, unlocked test desktop.") }
        let inputs: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .mouseMoved, .scrollWheel,
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        for input in inputs {
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: input)
            guard idle.isFinite, idle > 20 else { halt("User activity.") }
        }
        for id in ["com.apple.SecurityAgent", "com.apple.UserNotificationCenter", "com.apple.CoreServicesUIAgent"] {
            let pids = NSRunningApplication.runningApplications(withBundleIdentifier: id).map(\.processIdentifier)
            if windows.contains(where: { pids.contains($0[kCGWindowOwnerPID as String] as? pid_t ?? 0) }) {
                halt("System prompt.")
            }
        }
        if let pid, let window {
            guard front.processIdentifier == pid, windows.contains(where: {
                ($0[kCGWindowNumber as String] as? CGWindowID) == window &&
                ($0[kCGWindowOwnerPID as String] as? pid_t) == pid
            }) else { halt("Editor lost focus or ownership.") }
        } else {
            guard let id = front.bundleIdentifier,
                  !["com.apple.loginwindow", "com.apple.systempreferences"].contains(id),
                  NSRunningApplication.runningApplications(withBundleIdentifier: "org.takeoff.desktop.tests").isEmpty
            else { halt("Close Settings and other test apps first.") }
        }
    }
    static func main() {
        let args = CommandLine.arguments
        if args.count == 1 { desktop(); return }
        guard args.count == 5, let app = pid_t(args[1]), let fixture = pid_t(args[2]),
              app > 1, fixture > 1, app != fixture,
              let window = CGWindowID(args[3]), window > 0 else { halt("Bad operator arguments.") }
        while kill(app, 0) == 0 {
            if let log = try? String(contentsOfFile: args[4], encoding: .utf8),
               let line = log.split(separator: "\n").last,
               let last = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
               let event = last["event"] as? String,
               ["scenario_end", "hidden", "scenario_failed"].contains(event) { return }
            desktop(pid: fixture, window: window)
            Thread.sleep(forTimeInterval: 0.10)
        }
    }
}
