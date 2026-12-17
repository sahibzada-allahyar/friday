// Replay existing synthetic rapid-command cases with shorter, measured quiet intervals.
// No microphone, desktop events, network, or downloads.
import AVFoundation
import Foundation

@main @MainActor struct VoicePacing {
    struct Trial: Decodable { let name: String; let expected: [String]; let rapid: Bool? }
    struct Span {
        let start: Int
        var end: Int
        var coreStart: Int?
        var coreEnd: Int?
    }
    struct Cue { let start, end, coreStart, coreEnd: Double }
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    /// Measure before trimming. Fail if adjacent speech cannot be separated reliably.
    static func compress(_ input: URL, to output: URL, count: Int, gap: Int) throws -> [Cue] {
        let file = try AVAudioFile(forReading: input, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        let rate = format.sampleRate
        func samples(_ ms: Int) -> Int { Int((Double(ms) * rate / 1000).rounded()) }
        guard format.channelCount == 1, rate >= 8_000, rate <= 96_000, file.length > 0, file.length <= samples(30_000),
              let source = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length))
        else { throw Failure("Expected short mono synthetic audio.") }
        try file.read(into: source)
        let pcm = source.floatChannelData![0]
        let length = Int(source.frameLength)
        var spans = [Span]()
        for i in stride(from: 0, to: length, by: samples(10)) {
            let end = min(length, i + samples(10))
            let energy = (i..<end).reduce(Float(0)) { $0 + pcm[$1] * pcm[$1] }
            // Quiet releases of terminal consonants can follow the main
            // syllable by tens of milliseconds. Retain those sounds when
            // spacing cues, while keeping the louder timing reference.
            if energy < Float(end - i) * pow(10, -6.5) { continue }
            if let last = spans.last, i - last.end <= samples(285) { spans[spans.count - 1].end = end }
            else { spans.append(Span(start: i, end: end)) }
            if energy >= Float(end - i) * pow(10, -3.6) {
                let index = spans.count - 1
                if spans[index].coreStart == nil { spans[index].coreStart = i }
                spans[index].coreEnd = end
            }
        }
        guard spans.count == count else {
            throw Failure("Check speech intervals in \(input.lastPathComponent).")
        }
        let size = samples(200) + spans.reduce(0) { $0 + $1.end - $1.start } + samples(gap) * (count - 1) + samples(800)
        guard size < samples(60_000), let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(size))
        else { throw Failure("Replay too long.") }
        result.frameLength = result.frameCapacity
        let target = result.floatChannelData![0]
        target.update(repeating: 0, count: size)
        var offset = samples(200)
        var cues = [Cue]()
        func ms(_ frame: Int) -> Double { Double(frame) * 1000 / rate }
        for span in spans {
            guard let a = span.coreStart, let b = span.coreEnd, b - a >= samples(30) else {
                throw Failure("Check speech levels in \(input.lastPathComponent).")
            }
            let first = max(0, span.start - samples(30))
            let last = min(length, span.end + samples(30))
            (target + (offset - (span.start - first))).update(from: pcm + first, count: last - first)
            let end = offset + span.end - span.start
            cues.append(Cue(start: ms(offset), end: ms(end),
                            coreStart: ms(offset + a - span.start), coreEnd: ms(offset + b - span.start)))
            offset = end + samples(gap)
        }
        try AVAudioFile(forWriting: output, settings: format.settings).write(from: result)
        return cues
    }

    static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data("Pacing replay failed. \(error.localizedDescription)\n".utf8))
            exit(2)
        }
    }

    static func run() async throws {
        let args = CommandLine.arguments
        guard args.count == 3, let gap = Int(args[2]), (80...800).contains(gap) else {
            throw Failure("Pass a generated voice-random directory and a gap in milliseconds (80–800).")
        }
        let dir = URL(fileURLWithPath: args[1], isDirectory: true)
        let plan = try JSONDecoder().decode([Trial].self, from: Data(contentsOf: dir.appendingPathComponent("cases.json")))
        let voice = Voice()
        voice.rapidCommands = true
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: target) }
        guard !plan.isEmpty else { throw Failure("No cases.") }
        var failed = false
        for item in plan {
            guard item.rapid != false, !item.name.contains("/"), !item.expected.isEmpty else { throw Failure("Invalid rapid case.") }
            let source = dir.appendingPathComponent(item.name + ".aiff")
            let cues = try compress(source, to: target, count: item.expected.count, gap: gap)
            var heard = [(String, Double)]()
            var status = ""
            func now() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
            var origin = now()
            voice.onTranscript = { if $1 { heard.append(($0.canonical, now() - origin)) } }
            voice.onStatus = { status = $0 }
            try await voice.start(file: target)
            origin = now()
            while voice.listening && now() - origin < cues.last!.end + 4000 { try await Task.sleep(for: .milliseconds(10)) }
            voice.stop()
            guard status == "Audio replay complete." else { throw Failure("Replay incomplete.") }
            let exact = heard.map(\.0) == item.expected.filter { !$0.isEmpty }
            failed = failed || !exact
            for i in item.expected.indices {
                let lower = i > 0 ? cues[i].start : -.infinity
                let upper = i + 1 < cues.count ? cues[i + 1].start : .infinity
                let observations = heard.filter { $0.1 >= lower && $0.1 < upper }
                let goal = item.expected[i]
                // A late callback can land during the next repetition of the
                // same word. Wait for at least the louder part of a direction.
                // Stop may interrupt within the sound. A callback during
                // the lead-in must still fail, even for the first Stop.
                let earliest = goal == "stop" ? cues[i].start : cues[i].coreEnd
                let timely = observations.allSatisfy { $0.1 >= earliest }
                let passed = timely && observations.map(\.0) == (goal.isEmpty ? [] : [goal])
                failed = failed || !passed
                let info: [String: Any] = [
                    "case": item.name, "cue": i + 1, "gap_ms": gap, "goal": goal, "passed": passed, "order": exact,
                    "start_ms": cues[i].start, "end_ms": cues[i].end,
                    "core_start_ms": cues[i].coreStart, "core_end_ms": cues[i].coreEnd,
                    "observed": observations.map(\.0), "after_end_ms": observations.map { $0.1 - cues[i].end },
                    "after_core_ms": observations.map { $0.1 - cues[i].coreEnd },
                ]
                FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: info, options: [.sortedKeys]) + Data([10]))
            }
        }
        if failed { exit(1) }
    }
}
