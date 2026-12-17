import Foundation

@main private struct ControllerLaunchTests {
    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        if CommandLine.arguments.last == "--probe" {
            exit(ControllerLease(directory: directory) == nil ? 1 : 0)
        }

        // Keep tests isolated from the real controller lock. Each contender
        // runs this command-line probe, never a GUI app or an input receiver.
        let fm = FileManager.default
        let scratch = directory.appendingPathComponent("controller", isDirectory: true)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        func admitsProbe() throws -> Bool {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            process.arguments = [scratch.path, "--probe"]
            try process.run()
            process.waitUntilExit()
            precondition(process.terminationReason == .exit && [0, 1].contains(process.terminationStatus))
            return process.terminationStatus == 0
        }
        try withExtendedLifetime(ControllerLease(directory: scratch)!) {
            precondition(ControllerLease(directory: scratch) == nil)
            let attempted = try admitsProbe()
            precondition(!attempted)
        }
        let admitted = try admitsProbe()
        precondition(admitted)
        for _ in 0..<100 {
            withExtendedLifetime(ControllerLease(directory: scratch)!) {
                precondition(ControllerLease(directory: scratch) == nil)
            }
        }

        let root = URL(fileURLWithPath: "/scratch/example", isDirectory: true)
        func copy(_ path: String = "A", _ executable: String = "App", _ id: String = "example", _ hash: String? = "34") -> ControllerCopy? {
            let bundle = root.appendingPathComponent(path + "/Example.app", isDirectory: true)
            return ControllerCopy(bundle: bundle, executable: bundle.appendingPathComponent("Contents/MacOS/" + executable),
                                  id: id, codeHash: hash)
        }
        let token = copy()!.restartArgument
        precondition(token.hasPrefix(ControllerCopy.restartPrefix) && !token.contains("/"))
        precondition(copy()!.restartArgument == token)
        precondition(copy("A", "App", "example", nil) == nil)
        for alternative in [copy("B"), copy("A", "Other"), copy("A", "App", "other"), copy("A", "App", "example", "35")] {
            precondition(alternative!.restartArgument != token)
        }
        // Bundle metadata and a path-based URL can spell the same file differently.
        let source = root.appendingPathComponent("QA; Lab.app", isDirectory: true)
        let escaped = URL(string: source.absoluteString.replacingOccurrences(of: ";", with: "%3B"))!
        let relative = URL(fileURLWithPath: "Contents/MacOS/App", isDirectory: false, relativeTo: escaped)
        let metadata = ControllerCopy(bundle: escaped, executable: relative, id: "fixture", codeHash: "ab")
        let path = ControllerCopy(bundle: source, executable: source.appendingPathComponent("Contents/MacOS/App"),
                                  id: "fixture", codeHash: "ab")
        precondition(metadata != nil && metadata == path && metadata?.restartArgument == path?.restartArgument)
        let other = root.appendingPathComponent("QA%3B Lab.app", isDirectory: true)
        precondition(ControllerCopy(bundle: other, executable: relative, id: "fixture", codeHash: "ab") != metadata)
        precondition(ControllerCopy(bundle: URL(string: "file://other/QA.app"), executable: relative,
                                    id: "fixture", codeHash: "ab") == nil)
        precondition(ControllerLease.controller("org.takeoff.desktop.friday"))
        precondition(ControllerLease.controller("org.takeoff.desktop.friday.local"))
        precondition(ControllerLease.controller("org.takeoff.desktop.local"))
        let prefix = "org.takeoff.desktop.friday.build."
        precondition(ControllerLease.controller(prefix + "012345abcdef"))
        for suffix in ["", "012345abcde", "012345abcdef0", "012345abcdeg", "012345ABCDEf",
                       "012345abcdef\n", "012345abcdef.extra", "012345abcdeé"] {
            precondition(!ControllerLease.controller(prefix + suffix))
        }
        precondition(!ControllerLease.controller("org.takeoff.desktop.friday.extra"))
        precondition(!ControllerLease.controller("com.example.editor"))
        print("Controller identity, changed copies, cross-process exclusion and 100 handoffs passed")
    }
}
