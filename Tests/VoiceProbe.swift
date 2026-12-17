import AVFoundation
import Foundation

/// Exercise the production Voice implementation with audio delivered in real time.
/// This is a recognizer test. No microphone, UI actions or model keys are used.
@main @MainActor
struct VoiceProbe {
    struct Case: Decodable {
        let name: String
        let rapid: Bool?
        let steering: Bool?
        let expected: [String] // An empty element means no command should be emitted.
    }
    struct Phrase: Encodable {
        let text: String
        let alternative: String?
        let final: Bool
        let ms: Double
    }
    struct Result: Encodable {
        let expected: String
        let speechEndMS: Double
        let finalText: [String]
        let firstMatchMS: Double?
        let finalMatchMS: Double?
        let correct: Bool
    }
    struct Trial: Encodable {
        let name: String
        let rapid: Bool
        let readyMS: Double
        let durationMS: Double
        let wallMS: Double
        let result: [Result]
        let events: [Phrase]
        let lateCallbacks: Int
        let cancellationMS: Double?
        let errors: [String]
    }
    struct Report: Encodable {
        let operatingSystem: String
        let method: String
        let trials: [Trial]
        let invalidFileRejected: Bool
        let medianDirectionFirstMatchMS: Double?
        let medianStopFirstMatchMS: Double?
        let matchedCommands: Int
        let totalCommands: Int
        let rejectedNonCommands: Int
        let totalNonCommands: Int
        let passed: Bool
    }
    struct EvaluationError: LocalizedError {
        var errorDescription: String?
        init(_ description: String) { errorDescription = description }
    }

    static func time() -> Double { ProcessInfo.processInfo.systemUptime * 1_000 }
    static func rounded(_ n: Double) -> Double { (n * 10).rounded() / 10 }
    static func median(_ times: [Double]) -> Double? {
        let sorted = times.sorted()
        guard !sorted.isEmpty else { return nil }
        return rounded((sorted[(sorted.count-1)/2] + sorted[sorted.count/2])/2)
    }
    static func canonical(_ s: String) -> String {
        s.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
            .replacingOccurrences(of: "text edit", with: "textedit")
            .replacingOccurrences(of: "and then", with: "and")
    }

    // Score the waveform independently of Voice's meter and endpoint detector.
    // Use the final sample above -43 dBFS before at least 300 ms of silence.
    static func expectedTimes(_ url: URL) throws -> ([Double], Double) {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let rate = file.processingFormat.sampleRate
        guard file.length > 0, file.length < 30 * Int(rate),
              let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw EvaluationError("Generate nonempty audio using Tests/test-voice.sh.") }
        try file.read(into: buf)
        let threshold = Float(pow(10, -43.0/20))
        let samples = buf.floatChannelData![0]
        var ends: [Double] = []
        var last: Int?
        for i in 0..<Int(buf.frameLength) where abs(samples[i]) >= threshold {
            if let previous = last, i - previous > Int(rate * 0.30) {
                ends.append(Double(previous + 1) * 1_000 / rate)
            }
            last = i
        }
        if let previous = last { ends.append(Double(previous + 1) * 1_000 / rate) }
        return (ends, Double(buf.frameLength) * 1_000 / rate)
    }

    static func trial(_ voice: Voice, file: URL, name: String, expected: [String],
                      rapid: Bool = false, cut: Bool = false, steering: Bool = false) async throws -> Trial {
        let (boundaries, duration) = try expectedTimes(file)
        // A single goal can contain a prosodic pause. Its acoustic end
        // is the last voiced sample, not the first internal pause.
        let ends = steering && expected.count == 1 ? Array(boundaries.suffix(1)) : boundaries
        guard cut || ends.count == expected.count else {
            throw EvaluationError("Waveform boundaries differed from the script in \(name). Check the installed system voice.")
        }
        var events: [Phrase] = []
        var errors: [String] = []
        var late = 0
        var stopped = false
        var stopMS: Double?
        var peak = 0.0, last = 0.0
        var status = ""
        var origin = time()
        voice.rapidCommands = rapid
        voice.onTranscript = { [weak voice] text, final in
            if stopped { late += 1 }
            events.append(Phrase(text: text, alternative: voice?.alternative, final: final, ms: rounded(time() - origin)))
        }
        voice.onStatus = { value in
            if stopped { late += 1 }
            status = value
        }
        voice.onLevel = { value in
            if stopped && value != 0 { late += 1 }
            last = value
            peak = max(peak, value)
        }
        let begin = time()
        try await voice.start(file: file)
        origin = time()
        if !voice.listening { errors.append("Recognizer did not start") }
        while voice.listening {
            let now = time()
            if cut && now - origin > 1_300 {
                stopped = true
                voice.stop()
                stopMS = rounded(time() - now)
                try await Task.sleep(for: .milliseconds(650))
                break
            }
            if now - origin > duration + 3_000 {
                errors.append("Timed out at EOF")
                voice.stop()
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        if late != 0 || voice.listening || last != 0 { errors.append("Callbacks or audio continued after stop") }
        if !(0.01...1.0).contains(peak) { errors.append("Audio meter never registered speech") }
        if cut {
            if stopMS == nil || events.isEmpty { errors.append("No active partial to cancel") }
        } else {
            if status != "Audio replay complete." { errors.append(status) }
            if time() - origin < duration - 20 { errors.append("Replay ran faster than real time") }
        }
        func matches(_ text: String) -> String? {
            guard steering else { return canonical(text) }
            if Local.stop(text, exact: true) { return "stop" }
            guard let request = try? ArrowLoop(text, source: "voice") else { return nil }
            return "\(request.limit) \(canonical(request.goal))"
        }
        var measured: [Result] = []
        for (i, command) in expected.enumerated() {
            let start = i == 0 ? -1 : ends[i-1] + 500
            let limit = i + 1 == ends.count ? .infinity : ends[i] + 500
            let observed = events.filter { $0.ms > start && $0.ms <= limit }
            let finals = observed.filter(\.final)
            let commands = finals.compactMap { matches($0.text) }
            let first = observed.first { matches($0.text) == command }
            let final = finals.first { matches($0.text) == command }
            let ok = command.isEmpty ? commands.isEmpty : commands.count == 1 && final != nil
            if !ok { errors.append(command.isEmpty ? "Unexpected command in a negative trial" : "Expected exactly one final for \(command)") }
            measured.append(Result(expected: command, speechEndMS: rounded(ends[i]),
                                   finalText: finals.map(\.text),
                                   firstMatchMS: first.map { rounded($0.ms - ends[i]) },
                                   finalMatchMS: final.map { rounded($0.ms - ends[i]) }, correct: ok))
        }
        if name == "sentence" && !events.contains(where: {
            !$0.final && $0.ms < ends[0] && canonical($0.text).hasPrefix("open textedit")
        }) { errors.append("No useful early partial before sentence end") }
        return Trial(name: name, rapid: rapid, readyMS: rounded(origin - begin), durationMS: rounded(duration),
                     wallMS: rounded(time() - origin), result: measured, events: events, lateCallbacks: late,
                     cancellationMS: stopMS, errors: errors)
    }

    static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(2)
        }
    }
    static func run() async throws {
        guard (2...3).contains(CommandLine.arguments.count) else {
            throw EvaluationError("Usage: probe AUDIO_DIRECTORY [RANDOM_CASES.json]")
        }
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let sentence = folder.appendingPathComponent("sentence.aiff")
        let directions = folder.appendingPathComponent("directions.aiff")
        let stop = folder.appendingPathComponent("stop.aiff")
        let voice = Voice()
        var invalid = false
        do { try await voice.start(file: folder.appendingPathComponent("missing.aiff")) }
        catch { invalid = !voice.listening }
        var trials: [Trial] = []
        if CommandLine.arguments.count == 3 {
            let url = URL(fileURLWithPath: CommandLine.arguments[2])
            let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
            guard !cases.isEmpty else { throw EvaluationError("Empty test plan") }
            for test in cases {
                let file = folder.appendingPathComponent(test.name + ".aiff")
                trials.append(try await trial(voice, file: file, name: test.name,
                                              expected: test.expected, rapid: test.rapid ?? true,
                                              steering: test.steering ?? false))
            }
        } else {
            trials.append(try await trial(voice, file: sentence, name: "sentence",
                expected: ["open textedit and type hello world", "scroll down", "click the blue button", "stop"]))
            trials.append(try await trial(voice, file: sentence, name: "cancel", expected: [], cut: true))
            trials.append(try await trial(voice, file: stop, name: "restart", expected: ["stop"]))
            for n in 1...5 {
                trials.append(try await trial(voice, file: directions, name: "directions-\(n)",
                                              expected: ["left", "up", "right", "down", "up", "stop"], rapid: true))
            }
        }
        let all = trials.flatMap(\.result)
        let positive = all.filter { !$0.expected.isEmpty }
        let negative = all.filter { $0.expected.isEmpty }
        let direction = trials.filter(\.rapid).flatMap(\.result).filter { !$0.expected.isEmpty && $0.expected != "stop" }
        let report = Report(
            operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
            method: "Local DictationTranscriber and installed SpeechTranscriber for rapid commands, 10 ms paced file audio. Signed milliseconds from the last sample above -43 dBFS before 300 ms quiet to the first matching transcript. Stop median combines normal and rapid trials. No physical microphone or desktop events.",
            trials: trials, invalidFileRejected: invalid,
            medianDirectionFirstMatchMS: median(direction.compactMap(\.firstMatchMS)),
            medianStopFirstMatchMS: median(all.filter { $0.expected == "stop" }.compactMap(\.firstMatchMS)),
            matchedCommands: positive.filter(\.correct).count, totalCommands: positive.count,
            rejectedNonCommands: negative.filter(\.correct).count, totalNonCommands: negative.count,
            passed: invalid && trials.allSatisfy { $0.errors.isEmpty }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: try encoder.encode(report), as: UTF8.self))
        if !report.passed { exit(1) }
    }
}
