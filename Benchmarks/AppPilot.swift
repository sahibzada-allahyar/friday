import AppKit

/// Opt-in live trial. Uses the production session without starting capture, audio or a provider.
@main @MainActor struct AppPilot {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task {
            do { try await run() }
            catch { print("Stopped ·", error.localizedDescription); exit(1) }
            exit(0)
        }
        app.run()
    }

    static func run() async throws {
        let rows = try String(contentsOfFile: "Benchmarks/Workflows/apps.tsv", encoding: .utf8)
            .split(separator: "\n").map { $0.split(separator: "\t") }.filter { $0[4] == "pilot" }
        let names = CommandLine.arguments.dropFirst()
        guard !names.isEmpty, names.allSatisfy({ name in rows.contains { $0[1] == name } }) else {
            throw Problem("Specify pilot display names. This test opens apps and switches focus.")
        }

        let session = Session()
        let original = NSWorkspace.shared.frontmostApplication
        var expected = session.drive.frontPID
        var result = ""
        session.record = { event, data in
            if event == "error" { result = data["reason"] as? String ?? "failed" }
            if event == "finished" { result = "finished" }
        }
        for name in names {
            let id = rows.first { $0[1] == name }![6]
            for verb in ["Switch to ", "Open "] {
                let command = verb + name
                let switching = verb == "Switch to "
                let step = Step(switching ? "switch" : "open", name.lowercased())
                guard Local.commands(command) == [step] else { throw Problem("Unexpected parse for " + command) }
                let targets = try await AppResolver.candidates(Step("open", step.arg))
                let exact = targets.filter { $0.id == id && $0.url.lastPathComponent == name + ".app" }
                guard exact.count == 1, let target = exact.first, expected == session.drive.frontPID else {
                    throw Problem("Unverified installation or focus changed before " + command)
                }

                result = ""
                let start = clockMS()
                if switching {
                    session.hear("Switch to", false)
                    guard !session.active else { throw Problem("Partial speech triggered an action") }
                    session.hear(command, true)
                } else {
                    session.bar.field.stringValue = command
                    session.bar.send()
                }
                var chose = false
                while session.active {
                    if session.bar.appPicker.isVisible && !chose {
                        // Only exercise a choice for the already running, uniquely verified copy.
                        guard targets.count > 1, target.pid != nil, session.drive.frontPID == expected,
                            let glass = session.bar.appPicker.contentView as? NSGlassEffectView,
                            let buttons = glass.contentView?.subviews as? [NSButton],
                            buttons.count == targets.count, let index = targets.firstIndex(of: target),
                            buttons[index].toolTip == target.label
                        else { session.escape(); throw Problem("Unexpected choice for " + command) }
                        chose = true
                        buttons[index].performClick(nil)
                    }
                    guard clockMS() - start < 10000 else { session.stop("timeout"); throw Problem("Timeout") }
                    try await delay(10)
                }
                let ms = Int(clockMS() - start)
                try await delay(200)
                let closed = switching && target.pid == nil
                let front = NSWorkspace.shared.frontmostApplication.flatMap(AppCopy.init)
                let ok = closed
                    ? result.contains("isn’t running") && session.drive.frontPID == expected
                        && NSRunningApplication.runningApplications(withBundleIdentifier: target.id).isEmpty
                    : result == "finished" && front.map(target.matches) == true && session.drive.activePID == front?.pid
                print(command, "·", closed ? "closed" : chose ? "choice" : target.pid == nil ? "launch" : "warm",
                      "·", ms, "ms ·", result)
                guard ok, session.requests == 0 else { throw Problem("Failed verification for " + command) }
                expected = session.drive.frontPID
            }
        }
        if session.drive.frontPID == expected { _ = original?.activate(options: []) }
    }
}
