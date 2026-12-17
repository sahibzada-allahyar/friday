import Foundation

// No read or write to the actual app defaults. Simulate a permissive
// search list outside the bundle's private persistent domain.
private final class TestPreferences: UserDefaults {
    var values: [String: Any] = [:]
    override func persistentDomain(forName name: String) -> [String: Any]? {
        name == "example.local" ? values : nil
    }
    override func bool(forKey key: String) -> Bool { true }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
}

@main @MainActor struct SetupTests {
    static func checkPreferences() {
        let prefs = TestPreferences(suiteName: "org.takeoff.test." + UUID().uuidString)!
        func load() -> SavedPreferences { SavedPreferences(prefs, domain: "example.local") }
        let fresh = load()
        precondition(!fresh.cloud && !fresh.sequence && !fresh.debug && !fresh.rapid)
        precondition(fresh.instructions.isEmpty && fresh.pace == .balanced && fresh.fast && fresh.shortcut == 0)
        prefs.values = ["cloud": "yes", "shareSequence": 1, "debugLog": 1, "pace": 99, "shortcut": -1]
        precondition(!load().cloud && !load().sequence && !load().debug && load().pace == .balanced && load().shortcut == 0)
        prefs.values = ["cloud": true, "shareSequence": true, "debugLog": true, "rapid": true,
                        "pace": 2, "fast": false, "preferences": "test only", "shortcut": 3, "barSize": 1]
        let saved = load()
        precondition(saved.cloud && saved.sequence && saved.debug && saved.rapid)
        precondition(saved.instructions == "test only" && saved.pace == .fast && !saved.fast)
        precondition(saved.shortcut == 3 && saved.barSize == 1)
        precondition(!SavedPreferences(prefs, domain: "example.preview").cloud)
        precondition(!SavedPreferences(prefs, domain: nil).cloud)
        for enabled in [false, true] {
            for sequence in [false, true] {
                SavedPreferences.saveSharing(enabled, sequence: sequence, in: prefs)
                precondition(load().cloud == enabled && load().sequence == (enabled && sequence))
                SavedPreferences.saveSharing(false, in: prefs)
                precondition(!load().cloud && prefs.values["shareSequence"] as? Bool == false)
                SavedPreferences.saveSharing(true, in: prefs)
                precondition(load().cloud && !load().sequence && load().debug)
            }
        }
        for cloud in [false, true] {
            for sequence in [false, true] {
                prefs.values = ["cloud": cloud, "shareSequence": sequence, "debugLog": true]
                let before = load().sharing
                precondition(before == (!cloud ? .disconnected : (sequence ? .connected : .limited)))
                // Missing, invalid, stale or never-checked keys cannot broaden a grant.
                precondition(!SavedPreferences.connect(true, verified: false, in: prefs))
                precondition(load().sharing == before)
                precondition(SavedPreferences.connect(true, verified: true, in: prefs))
                precondition(load().sharing == .connected && load().cloud && load().sequence)
                precondition(SavedPreferences.connect(false, verified: false, in: prefs))
                precondition(load().sharing == .disconnected && !load().sequence && load().debug)
                precondition(prefs.values["shareSequence"] as? Bool == false)
            }
        }
        print("First-run defaults, saved options and sharing choices passed")
    }

    static func checkKeyLoading(in scratch: URL) throws {
        let file = scratch.appendingPathComponent(UUID().uuidString)
        let value = "synthetic-token"
        let name = "OPENROUTER_API_KEY"
        func read(_ environment: String? = nil) -> String? {
            Router.credential(environment: environment, file: file)
        }
        precondition(read() == nil && read(value) == value)
        precondition(Router.credential(environment: nil, file: scratch) == nil)
        for content in [
            "\(name)=\(value)", " export \(name) = '\(value)' # comment",
            "\u{FEFF}\(name)=\"\(value)\"\r\n", "A=1\r\n\(name)=\(value)\r\nB=2",
            "\(name.lowercased())=other\n\(name)=\(value)",
            String(repeating: "# comment\n", count: 15_000) + "\(name)=\(value)"
        ] {
            try content.write(to: file, atomically: true, encoding: .utf8)
            precondition(read() == value && read("") == value && read("direct") == "direct")
            precondition(read("first\nsecond") == nil)
        }
        for content in [
            "\(name.lowercased())=other", "# \(name)=\(value)", "\(name)=\nOTHER=\(value)",
            "\(name)=\(value) unexpected", "\(name)='\(value)", "\(name)=\(value)\u{0}invalid",
            "\(name)=\(value)\n" + String(repeating: "#", count: 1_048_576)
        ] {
            try content.write(to: file, atomically: true, encoding: .utf8)
            precondition(read() == nil)
        }
        try FileManager.default.removeItem(at: file)
        print("Isolated key lookup, precedence, encoding and size checks passed")
    }

    static func main() async throws {
        checkPreferences()
        try checkKeyLoading(in: URL(fileURLWithPath: CommandLine.arguments[1]).deletingLastPathComponent())
        for (status, body, expected) in [
            (200, #"{"data":{"label":"example","limit_remaining":null}}"#, KeyStatus.verified),
            (200, #"{"data":{"label":"example","limit_remaining":0}}"#, .exhausted),
            (401, "", .invalid), (402, "", .exhausted), (403, "", .invalid),
            (429, "", .unavailable), (200, "{}", .unavailable), (500, "", .unavailable)
        ] {
            precondition(KeyStatus.inspect(code: status, data: Data(body.utf8)).status == expected)
        }
        for (n, expected) in [("3.25", 3.25), ("0", 0.0), ("null", nil), ("-1", nil), ("6", nil)] as [(String, Double?)] {
            let data = Data(#"{"data":{"label":"private","limit":5,"limit_remaining":\#(n),"usage":9}}"#.utf8)
            let report = KeyStatus.inspect(code: 200, data: data)
            precondition(report.budget?.remaining == expected)
            if let cap = report.budget { precondition(cap.limit == 5 && !cap.description.contains("private")) }
            precondition(KeyStatus.inspect(code: 401, data: data).budget == nil)
        }
        try Connection.install.write(toFile: CommandLine.arguments[1], atomically: true, encoding: .utf8)
        print("Key response checks passed")
        if CommandLine.arguments.count > 2 {
            let file = URL(fileURLWithPath: CommandLine.arguments[2])
            let dictation = InstructionDictation()
            dictation.start(file: file)
            for _ in 0..<160 where dictation.active { try await Task.sleep(for: .milliseconds(100)) }
            guard !dictation.active, dictation.transcript.lowercased().contains("mail") else {
                print("Unexpected speech replay", dictation.status, dictation.transcript)
                exit(1)
            }
            let updated = dictation.insert(into: "Keep this.")
            precondition(updated.hasPrefix("Keep this.\n") && dictation.transcript.isEmpty)
            dictation.start(file: file)
            dictation.clear()
            try await Task.sleep(for: .milliseconds(300))
            precondition(!dictation.active && dictation.transcript.isEmpty)
            print("Instruction replay, insert and discard passed")
        }
    }
}
