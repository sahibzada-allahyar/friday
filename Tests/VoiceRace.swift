import Foundation

/// Challenge two adjacent repeated commands and an explicit stop after
/// invalidation of the current phrase. Run Tests/test-voice-race.sh to generate both fixtures.
@main @MainActor
struct VoiceRace {
    static func now() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
    static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(2)
        }
    }
    static func run() async throws {
        let args = CommandLine.arguments
        guard args.count == 3 else {
            FileHandle.standardError.write(Data("Pass paths to repeated directions and the isolated stop.\n".utf8))
            exit(2)
        }
        let voice = Voice()
        voice.rapidCommands = true
        var passed = true
        for n in 1...4 {
            let repeatTest = n <= 3
            let file = URL(fileURLWithPath: args[repeatTest ? 1 : 2])
            let expected = repeatTest ? ["right","right","down","down","stop"] : ["stop"]
            var origin = now()
            var discarded: Double?
            var results: [String] = []
            var times: [Double] = []
            voice.onTranscript = { text, final in
                if final {
                    times.append(now() - origin)
                    results.append(text)
                }
            }
            try await voice.start(file: file)
            origin = now()
            while voice.listening && now() - origin < 12000 {
                try await Task.sleep(for: .milliseconds(5))
                if now() - origin > 190 && discarded == nil {
                    voice.discardCurrentSpeech()
                    discarded = now() - origin
                }
            }
            let success = results == expected && discarded != nil && !voice.listening
            passed = passed && success
            let evidence: [String: Any] = [
                "trial": n, "file": file.lastPathComponent, "discard_ms": discarded ?? -1,
                "expected": expected, "observed": results, "delivered_ms": times, "passed": success
            ]
            let data = try JSONSerialization.data(withJSONObject:evidence, options:[.sortedKeys])
            FileHandle.standardOutput.write(data + Data([10]))
            voice.stop()
        }
        if !passed { exit(1) }
    }
}
