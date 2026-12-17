import Foundation

// Feed generated files to the normal listener. Report only timing and outcomes.
// A decision that arrives after the observation deadline cannot pass on file teardown.
@main @MainActor struct VoiceMixture {
    static func main() async throws {
        guard CommandLine.arguments.count == 2 else { exit(2) }
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        var failures = 0
        for i in 0..<3 {
            for kind in ["solo", "soft", "equal", "control"] {
                let id = "\(kind)-\(i)"
                let file = root.appendingPathComponent(id + ".wav")
                let voice = Voice()
                func now() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
                var start = now(), heard = [Int]()
                voice.onTranscript = { text, final in
                    if final && Local.stop(text) { heard.append(Int(now() - start)) }
                }
                try await voice.start(file: file)
                start = now()
                try await Task.sleep(for: .milliseconds(500))
                voice.discardCurrentSpeech()
                while voice.listening && heard.isEmpty && now() - start < 3500 {
                    try await Task.sleep(for: .milliseconds(10))
                }
                let cancelled = !voice.listening
                let match = kind == "control" ? heard.isEmpty : heard.count == 1 && (850..<3500).contains(heard[0])
                voice.stop()
                if cancelled || !match { failures += 1 }
                print(id, "ms_from_cue", heard.first.map { String($0 - 850) } ?? "none",
                      "listener_ended", cancelled, "pass", !cancelled && match)
                fflush(stdout)
            }
        }
        if failures > 0 { exit(1) }
    }
}
