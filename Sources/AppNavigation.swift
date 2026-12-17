import AppKit

/// Identity includes the installation. Launch Services may know several copies of one bundle ID.
struct AppCopy: Equatable {
    let url: URL
    let id: String
    let pid: pid_t?
    let names: [String]

    init?(_ url: URL, pid: pid_t? = nil, id: String? = nil, name: String? = nil) {
        let file = url.resolvingSymlinksInPath().standardizedFileURL
        guard file.pathExtension.lowercased() == "app",
            let data = try? Data(contentsOf: file.appendingPathComponent("Contents/Info.plist")),
            let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let identifier = info["CFBundleIdentifier"] as? String, !identifier.isEmpty,
            id == nil || id == identifier,
            // A regular running app has already shown it can come forward.
            pid != nil || (info["CFBundlePackageType"] as? String == "APPL"
                && info["LSBackgroundOnly"] as? Bool != true && info["LSUIElement"] as? Bool != true)
        else { return nil }
        self.url = file
        self.id = identifier
        self.pid = pid
        names = [file.deletingPathExtension().lastPathComponent, info["CFBundleDisplayName"] as? String,
                 info["CFBundleName"] as? String, info["CFBundleExecutable"] as? String, name].compactMap { $0 }
    }

    init?(_ app: NSRunningApplication) {
        guard app.activationPolicy == .regular, !app.isTerminated, app.processIdentifier != getpid(),
            let url = app.bundleURL, let id = app.bundleIdentifier else { return nil }
        self.init(url, pid: app.processIdentifier, id: id, name: app.localizedName)
    }

    var permitted: Bool {
        // Older controllers may have no launch lock. Do not start one as
        // the target of an ordinary app request, even if it was renamed.
        id != Bundle.main.bundleIdentifier && !Local.controller(id) &&
            !([id] + names).contains(where: Local.forbiddenApp)
    }

    var label: String {
        let path = (url.path as NSString).abbreviatingWithTildeInPath
        return path.split(separator: "/").map { $0 == "~" ? "Home" : String($0) }.joined(separator: " › ")
    }

    func matches(_ other: AppCopy) -> Bool {
        url.path == other.url.path && id == other.id && (pid == nil || pid == other.pid)
            && other.permitted
    }
}

struct AppResolver {
    static let roots = [
        URL(fileURLWithPath: "/System/Applications"), URL(fileURLWithPath: "/Applications"),
        URL(fileURLWithPath: "/System/Library/CoreServices"),
        URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications"),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
    ]
    var roots = AppResolver.roots
    var registered: (String) -> [URL] = { NSWorkspace.shared.urlsForApplications(withBundleIdentifier: $0) }

    // A second reading can only add a choice for a single, explicit app command.
    static func alternative(for step: Step, transcript: String?) -> String? {
        guard step.navigates, let transcript, let parsed = Local.commands(transcript), parsed.count == 1,
            let other = parsed.first, other.op == step.op, other.arg.count < 64,
            !Local.forbiddenApp(other.arg), !Local.fileTarget(other.arg),
            other.arg.filter({ !$0.isWhitespace }) != step.arg.filter({ !$0.isWhitespace }) else { return nil }
        return other.arg
    }

    static func candidates(_ step: Step, alternative: String? = nil) async throws -> [AppCopy] {
        let lookup = Task.detached(priority: .userInitiated) {
            let running = NSWorkspace.shared.runningApplications.compactMap(AppCopy.init)
            return try AppResolver().resolve(step, running: running, alternative: alternative)
        }
        return try await withTaskCancellationHandler {
            let copies = try await lookup.value
            try Task.checkCancellation()
            return copies
        } onCancel: { lookup.cancel() }
    }

    static func number(_ answer: String) -> Int? {
        let words = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
        let key = answer.canonical.replacingOccurrences(of: #"^(?:number|option) "#, with: "", options: .regularExpression)
        return Int(key) ?? words.firstIndex(of: key).map { $0 + 1 }
    }

    // Only ordinary folders under application roots. Never walk into an app's helper bundles.
    private func scan(_ directory: URL, depth: Int, visit: (AppCopy) -> Void) throws {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        let children = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        for child in children ?? [] {
            try Task.checkCancellation()
            guard let values = try? child.resourceValues(forKeys: keys), values.isSymbolicLink != true,
                values.isDirectory == true else { continue }
            if child.pathExtension.lowercased() == "app" {
                if let copy = AppCopy(child) { visit(copy) }
            } else if depth > 0, values.isPackage != true {
                try scan(child, depth: depth - 1, visit: visit)
            }
        }
    }

    func resolve(_ request: Step, running: [AppCopy], alternative: String? = nil) throws -> [AppCopy] {
        let name = request.arg
        guard !Local.fileTarget(name) else { throw Problem("Select the document in Finder first.") }
        guard !name.isEmpty, name.count < 64, !Local.forbiddenApp(name) else {
            throw Problem("This app is outside the allowed scope.")
        }
        func key(_ text: String) -> String { text.lowercased().replacingOccurrences(of: " ", with: "") }
        // Keep literal matches in the choice set if an app's real name includes these words.
        var queries: Set<String> = [key(name)]
        if let alternative { queries.insert(key(alternative)) }
        if let polite = name.groups(#"^(.+?) (?:for me|please)$"#) {
            queries.insert(key(polite[1]))
        }
        if let wrapped = name.groups(#"^the (.+) app$"#) {
            guard !Local.fileTarget(wrapped[1]) else { throw Problem("Select the document in Finder first.") }
            guard !Local.forbiddenApp(wrapped[1]) else { throw Problem("This app is outside the allowed scope.") }
            queries.insert(key(wrapped[1]))
        }
        var hits = [AppCopy]()
        func consider(_ copy: AppCopy) {
            if copy.names.contains(where: { queries.contains(key($0)) }) { hits.append(copy) }
        }
        for copy in running { consider(copy) }
        if request.op == "open" {
            for folder in roots { try scan(folder, depth: 2, visit: consider) }
            // A renamed installation may share no visible name with the requested copy.
            for id in Set(hits.map(\.id)) {
                for url in registered(id) {
                    let path = url.resolvingSymlinksInPath().path
                    guard roots.contains(where: { path.hasPrefix($0.resolvingSymlinksInPath().path + "/") }),
                        !path.lowercased().contains(".app/"), let copy = AppCopy(url, id: id) else { continue }
                    hits.append(copy)
                }
            }
        }
        guard !hits.isEmpty else {
            throw Problem(request.op == "switch" ? "“\(name)” isn’t running. Check the name or try “Open”." :
                "App not found — “\(name)”. Try its full name.")
        }
        guard hits.allSatisfy(\.permitted) else { throw Problem("This app is outside the allowed scope.") }
        var copies = [AppCopy]()
        var paths = Set<String>()
        for hit in hits where paths.insert(hit.url.path).inserted {
            let active = running.filter { $0.url.path == hit.url.path }
            guard active.allSatisfy({ $0.permitted && $0.id == hit.id }) else {
                throw Problem("This app is outside the allowed scope.")
            }
            copies += active.isEmpty ? [hit] : active
        }
        return copies.sorted { ($0.url.path, $0.pid ?? 0) < ($1.url.path, $1.pid ?? 0) }
    }
}

/// Launch in the background first. A delayed launch cannot authorize input or steal back focus.
@MainActor struct AppNavigation {
    var front: () -> pid_t = { NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0 }
    var process: (pid_t) -> AppCopy? = { NSRunningApplication(processIdentifier: $0).flatMap(AppCopy.init) }
    var launch: (URL) async throws -> pid_t = { url in
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.allowsRunningApplicationSubstitution = false
        configuration.activates = false
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        return app.processIdentifier
    }
    var activate: (pid_t) -> Bool = { NSRunningApplication(processIdentifier: $0)?.activate(options: []) == true }
    var ready: (pid_t) -> Bool = { NSRunningApplication(processIdentifier: $0)?.isFinishedLaunching == true }

    // A nonactivating panel cannot always activate another process directly.
    // Ask Launch Services for this exact running installation only when unique.
    var reopen: (AppCopy) async throws -> pid_t = { copy in
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: copy.id)
            .compactMap(AppCopy.init).filter { $0.url == copy.url }
        guard running.count == 1, copy.matches(running[0]) else {
            throw Problem("The running copy changed. Choose its window again.")
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.allowsRunningApplicationSubstitution = false
        return try await NSWorkspace.shared.openApplication(at: copy.url, configuration: config).processIdentifier
    }

    // An interruption can arrive after resolution or while the app starts.
    // Session supplies the same final check used for direct desktop input.
    var beforeInput: () throws -> Void

    func open(_ copy: AppCopy, from original: pid_t) async throws -> pid_t {
        try Task.checkCancellation()
        let changed = Problem("App or focus changed. Please try again.")
        guard original > 0, front() == original, copy.permitted,
            let current = AppCopy(copy.url, pid: copy.pid), copy.matches(current),
            copy.names.starts(with: current.names) else { throw changed }
        let pid: pid_t
        if let running = copy.pid { pid = running } else {
            try beforeInput()
            pid = try await launch(copy.url)
        }
        try Task.checkCancellation()
        // A background launch can return before the app can reliably accept activation.
        if copy.pid == nil {
            let deadline = clockMS() + 3000
            while !ready(pid) {
                let foreground = front()
                guard foreground == original || foreground == pid else { throw changed }
                guard clockMS() < deadline else { throw Problem("App is still starting. Try switching to it shortly.") }
                try await delay(25)
            }
        }
        guard let app = process(pid), app.pid == pid, copy.matches(app) else { throw changed }
        if front() == pid { return pid }
        guard front() == original else { throw changed }
        try beforeInput()
        if !activate(pid) {
            try Task.checkCancellation()
            guard front() == original, let current = process(pid), app.matches(current) else { throw changed }
            try beforeInput()
            let reopened = try await reopen(current)
            try Task.checkCancellation()
            guard reopened == pid, let verified = process(pid), app.matches(verified) else { throw changed }
        }
        for _ in 0..<60 {
            try Task.checkCancellation()
            let foreground = front()
            if foreground == pid, let app = process(pid), app.pid == pid, copy.matches(app) { return pid }
            guard foreground == original else { throw changed }
            try await delay(25)
        }
        throw Problem("App opened but is not frontmost. Click its window to continue.")
    }
}
