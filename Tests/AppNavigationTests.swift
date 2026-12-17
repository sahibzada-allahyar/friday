import Foundation

/// Real, disposable bundle metadata with simulated workspace events. No desktop or network access.
@main @MainActor struct AppNavigationTests {
    static func main() async throws {
        let base = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
        let system = base.appendingPathComponent("Applications")
        let home = base.appendingPathComponent("Home/Applications")
        func install(_ root: URL, _ file: String, _ display: String, _ id: String,
                     package: String = "APPL") throws -> URL {
            let url = root.appendingPathComponent(file + ".app")
            let contents = url.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: [
                "CFBundleDisplayName": display, "CFBundleName": display, "CFBundlePackageType": package,
                "CFBundleIdentifier": id, "CFBundleExecutable": display,
            ], format: .xml, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"))
            return url
        }

        let id = "org.example.aurora"
        let a = try install(system, "Aurora", "Aurora", id)
        let b = try install(home, "Aurora", "Aurora", id)
        let activeA = AppCopy(a, pid: 42)!
        let activeB = AppCopy(b, pid: 43)!
        let nested = try install(home, "Vendor/Tools/Editor", "North Star", "org.example.editor")
        let symlink = home.appendingPathComponent("Reference.app")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: nested)
        let hidden = try install(a, "Contents/Helpers/Private", "Private", id)
        let outside = try install(base, "Downloads/Untrusted", "Untrusted", id)
        let renamed = try install(home, "Alt", "Alias", "com.apple.systempreferences")
        var calls = 0
        var registered = [a, b, a, hidden, outside]
        let lookup = AppResolver(roots: [system, home], registered: { id in
            calls += 1
            return id == "org.example.editor" ? [nested, symlink] : registered
        })
        func resolve(_ command: String, _ running: [AppCopy] = []) throws -> [AppCopy] {
            let steps = Local.commands(command)!
            precondition(steps.count == 1)
            return try lookup.resolve(steps[0], running: running)
        }
        func rejects(_ phrase: String, _ reason: String, _ running: [AppCopy] = []) {
            do { _ = try resolve(phrase, running); fatalError("accepted \(phrase)") }
            catch let e as Problem { precondition(e.why.contains(reason), e.why) }
            catch { fatalError("unexpected \(error)") }
        }
        let primary = Step("switch", "arora")
        let alternative = AppResolver.alternative(for: primary, transcript: "Switch to Aurora.")
        precondition(alternative == "aurora")
        let offered = try lookup.resolve(primary, running: [activeA], alternative: alternative)
        precondition(offered == [activeA])
        for other in ["Open Aurora", "Switch to A rora", "Switch to Terminal", "Switch to file.pdf",
                      "Type Switch to Aurora", "Switch to Aurora then type Hello", "Stop"] {
            precondition(AppResolver.alternative(for: primary, transcript: other) == nil, other)
        }
        precondition(AppResolver.alternative(for: Step("type", "arora"), transcript: "Type Aurora") == nil)
        for running in [[], [activeB], [activeA, activeB]] {
            let choices = try resolve("Open Aurora", running)
            precondition(choices.map(\.url.path) == [a.path, b.path])
            precondition(choices.compactMap(\.pid) == running.map(\.pid))
            let previous = calls
            if running.isEmpty { rejects("Switch to Aurora", "isn’t running") }
            else {
                let matches = try resolve("Switch to Aurora", running)
                precondition(matches == running)
            }
            precondition(previous == calls)
        }
        precondition(AppResolver.number("Number two.") == 2 && AppResolver.number("1") == 1)
        precondition(AppResolver.number("one and two") == nil)
        let wrapped = try resolve("Switch to the Au Rora app", [activeA])
        precondition(wrapped == [activeA])
        _ = try install(home, "The Aurora App", "The Aurora App", "org.example.other")
        let ambiguous = try resolve("Open the Aurora app")
        precondition(ambiguous.count == 3)
        rejects("Switch to Auroral", "auroral", [activeA])
        rejects("Open the Sales.pdf app", "Finder")
        rejects("Open the Warp app", "outside")
        print("NAV-01 passed for open and switch with zero, one and two running copies")

        for command in ["open NorthStar", "Bring North Star up", "Launch Editor.app", "open the North Star app"] {
            let copy = try resolve(command)
            precondition(copy.count == 1 && copy[0].url.path == nested.path)
        }
        let shell = try install(system, "CoreServices/Finder", "Finder", "org.example.finder", package: "FNDR")
        let finder = AppCopy(shell, pid: 25)!
        for phrase in ["Open Finder", "Switch to Finder"] {
            let matches = try resolve(phrase, [finder])
            precondition(matches == [finder])
        }
        let deep = try install(home, "Company/Folder/Archival/Renamed", "Daylight", id)
        registered.append(deep)
        let expanded = try resolve("Open Aurora")
        precondition(expanded.count == 3 && expanded.contains(where: { $0.url.path == deep.path }))
        rejects("Open Aur", "not found")
        rejects("Open Private", "not found")
        rejects("Open Untrusted", "not found")
        rejects("Open Alias", "outside")
        rejects("Switch to Alt", "outside", [AppCopy(renamed, pid: 11)!])
        rejects("Open Terminal", "outside")
        rejects("Open /Applications/Aurora.app", "Finder")
        rejects("Open Sales.pdf", "Finder")
        for (n, identifier) in ["org.takeoff.desktop", "org.takeoff.desktop.friday",
                                "org.takeoff.desktop.friday.build.012345abcdef"].enumerated() {
            let name = "Renamed Helper \(n)"
            let url = try install(home, name, name, identifier)
            rejects("Open " + name, "outside")
            rejects("Switch to " + name, "outside", [AppCopy(url, pid: 60)!])
        }
        print("NAV-02 passed for nested, renamed, registered, disallowed, missing and file targets")

        var utterance = Utterance()
        for phrase in ["Open Aurora", "Open Aurora and", "Open Aurora and type hi", "Switch to Aurora"] {
            precondition(utterance.accept(phrase, final: false, stable: true) == nil)
        }
        let final = utterance.accept("Open Mail… actually, Notes", final: true, stable: false)!
        precondition(Local.commands(final) == [Step("open", "notes")])
        precondition(Local.commands("Switch to Aurora then type hi") == [Step("switch", "aurora"), Step("type", "hi")])
        precondition(Local.commands("Type open Safari then press Return") == [Step("type", "open Safari then press Return")])
        precondition(Local.commands("Open Mail, actually stop") == [Step("stop")])
        precondition(Local.commands("Open Sales.pdf") == [Step("document", "sales.pdf")])
        precondition(Local.commands("Right, open up, Aurora.") == [Step("open", "aurora")])
        precondition(Local.commands("DIA open up.") == [Step("open", "dia")])
        precondition(Local.commands("Can you open News tab on the left?") == [Step("tab", "news", [-1])])
        precondition(Local.commands("Switch to the News tab") == [Step("tab", "news")])
        for phrase in ["Open a new tab", "Open it", "Open the Team channel", "Switch to that one"] {
            precondition(Local.commands(phrase) == nil, phrase)
        }
        precondition(Local.commands("Type open the News tab") == [Step("type", "open the News tab")])
        precondition(Local.commands("Open News") == [Step("open", "news")])
        print("Final speech, corrections, stop, file routing and literal text passed")

        var front: pid_t = 1
        var launches = 0, activations = 0
        var checks = 0
        var navigator = AppNavigation(front: { front }, process: { $0 == 42 ? activeA : activeB },
            launch: { url in precondition(url.path == a.path); launches += 1; return 42 },
            activate: { pid in precondition(checks >= 2); front = pid; activations += 1; return true },
            ready: { _ in checks += 1; return checks >= 2 },
            beforeInput: { try Task.checkCancellation() })
        let cold = AppCopy(a)!
        // A partial Stop may be visible before cancellation reaches the
        // worker. Fail at each boundary without replaying the previous one.
        for allowed in 0...3 {
            var trial = navigator
            var effects = [String]()
            trial.beforeInput = {
                guard effects.count < allowed else { throw Problem("Possible Stop") }
            }
            trial.launch = { _ in effects.append("launch"); return 42 }
            trial.ready = { _ in true }
            trial.activate = { _ in effects.append("activate"); return false }
            trial.reopen = { _ in effects.append("reopen"); front = 42; return 42 }
            do {
                _ = try await trial.open(cold, from: 1)
                precondition(allowed == 3)
            } catch let issue as Problem {
                precondition(allowed < 3 && issue.why == "Possible Stop")
            }
            precondition(effects == Array(["launch", "activate", "reopen"].prefix(allowed)))
            front = 1
        }
        let launched = try await navigator.open(cold, from: 1)
        precondition(launched == 42 && front == 42 && launches == 1 && activations == 1)
        let warm = try await navigator.open(activeB, from: 42)
        precondition(warm == 43 && front == 43 && launches == 1 && activations == 2 && checks == 2)
        func refused(_ copy: AppCopy) async {
            do { _ = try await navigator.open(copy, from: 1); fatalError("unexpected action") }
            catch is Problem {} catch { fatalError("unexpected \(error)") }
        }
        await refused(activeB)
        front = 1
        let controller = try install(home, "Other Copy", "Other Copy", "org.takeoff.desktop.preview")
        await refused(AppCopy(controller)!)
        await refused(AppCopy(controller, pid: 42)!)
        precondition(front == 1 && launches == 1 && activations == 2)
        navigator.ready = { _ in front = 3; return false }
        await refused(cold)
        precondition(front == 3 && activations == 2)
        navigator.ready = { _ in true }
        front = 1
        navigator.launch = { _ in 43 }
        await refused(cold)
        navigator.launch = { _ in front = 3; return 42 }
        await refused(cold)
        front = 1
        navigator.launch = { _ in withUnsafeCurrentTask { $0?.cancel() }; return 42 }
        let cancelled = Task { try await navigator.open(cold, from: 1) }
        do { _ = try await cancelled.value; fatalError("late launch activated") } catch is CancellationError {}
        precondition(activations == 2 && front == 1)
        var reopens = 0
        navigator.activate = { _ in false }
        navigator.reopen = { app in
            precondition(app.pid == 42)
            reopens += 1
            front = 42
            return 42
        }
        let recovered = try await navigator.open(activeA, from: 1)
        precondition(recovered == 42 && reopens == 1)
        front = 1
        navigator.activate = { _ in front = 3; return false }
        await refused(activeA)
        precondition(reopens == 1 && front == 3)
        front = 1
        navigator.activate = { _ in false }
        navigator.reopen = { _ in 43 }
        await refused(activeA)
        navigator.reopen = { _ in front = 3; return 42 }
        await refused(activeA)
        front = 1
        navigator.reopen = { _ in withUnsafeCurrentTask { $0?.cancel() }; return 42 }
        let late = Task { try await navigator.open(activeA, from: 1) }
        do { _ = try await late.value; fatalError("cancelled reopen accepted") } catch is CancellationError {}
        navigator.activate = { _ in front = 3; return true }
        await refused(activeA)
        front = 1
        _ = try install(system, "Aurora", "Aurora", "com.apple.Terminal")
        await refused(activeA)
        precondition(front == 1)
        print("Simulated launch, warm activation, substitution, cancellation, stolen focus and replaced app passed")
    }
}
