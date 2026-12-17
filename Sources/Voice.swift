import AVFoundation
import Foundation
import Speech

private struct VoiceError: LocalizedError {
    let reason: String
    init(_ reason: String) { self.reason = reason }
    var errorDescription: String? { reason }
}

/// One producer per session. A microphone tap or a clock-paced file feeds the
/// same converter. Each converted buffer is immutable after being enqueued.
private final class SpeechInput: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let report: @Sendable (Double, CMTime, AnalyzerInput, ContinuousClock.Instant, Bool) -> Void
    private var sampleCount: Int64 = 0
    private var tapFailed = false

    init(
        from source: AVAudioFormat, to destination: AVAudioFormat,
        input: AsyncStream<AnalyzerInput>.Continuation, prime: Bool,
        report: @escaping @Sendable (Double, CMTime, AnalyzerInput, ContinuousClock.Instant, Bool) -> Void
    ) throws {
        guard source.channelCount > 0, source.sampleRate > 0,
            let converter = AVAudioConverter(from: source, to: destination)
        else {
            throw VoiceError("No compatible audio input. Check the selected input in Sound settings.")
        }
        self.converter = converter
        self.input = input
        self.report = report
        if prime {
            // Briefly pad the leading edge so a very short first word has
            // context just like later words after inter-command silence.
            let silence = try Self.silence(0.24, format: destination)
            input.yield(AnalyzerInput(buffer: silence))
            sampleCount = Int64(silence.frameLength)
        }
    }

    static func silence(_ seconds: Double, format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        let frames = AVAudioFrameCount(format.sampleRate * seconds)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
            throw VoiceError("Unable to prepare on-device speech.")
        }
        buffer.frameLength = frames
        for b in UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList) {
            if let data = b.mData { memset(data, 0, Int(b.mDataByteSize)) }
        }
        return buffer
    }

    private typealias Sample = (level: Double, end: CMTime, chunk: AnalyzerInput)

    static func level(_ buffer: AVAudioPCMBuffer, _ range: Range<Int>) -> Double {
        var energy = 0.0
        if let p = buffer.int16ChannelData?[0] {
            for i in range {
                let value = Double(p[i]) / 32768
                energy += value * value
            }
        } else if let p = buffer.floatChannelData?[0] {
            for i in range { energy += Double(p[i] * p[i]) }
        }
        return min(1, sqrt(energy / Double(range.count)) * 8)
    }

    private func convert(_ audio: AVAudioPCMBuffer) throws -> Sample? {
        guard audio.frameLength > 0 else { return nil }
        guard audio.format == converter.inputFormat else {
            throw VoiceError("The audio input changed. Turn the microphone on again.")
        }
        let format = converter.outputFormat
        let ratio = format.sampleRate / audio.format.sampleRate
        let size = AVAudioFrameCount(ceil(Double(audio.frameLength) * ratio)) + 64
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: size) else {
            throw VoiceError("Could not allocate a speech buffer.")
        }
        var error: NSError?
        var supplied = false
        let status = converter.convert(to: converted, error: &error) { _, result in
            if supplied {
                result.pointee = .noDataNow
                return nil
            }
            supplied = true
            result.pointee = .haveData
            return audio
        }
        if let error { throw error }
        guard status != .error else { throw VoiceError("Audio conversion failed.") }
        guard converted.frameLength > 0 else { return nil }
        let n = Int(converted.frameLength)
        sampleCount += Int64(n)
        let end = CMTime(value: sampleCount - 1, timescale: CMTimeScale(format.sampleRate))
        return (Self.level(converted, 0..<n), end, AnalyzerInput(buffer: converted))
    }

    private func offer(_ sample: Sample, captured: ContinuousClock.Instant, timed: Bool) throws -> Bool {
        // bufferingOldest rejects the new sample when full. Never advance
        // the phrase detector for audio the recognizer did not receive.
        switch input.yield(sample.chunk) {
        case .dropped: return false
        case .terminated: throw CancellationError()
        case .enqueued:
            report(sample.level, sample.end, sample.chunk, captured, timed)
            return true
        @unknown default: throw VoiceError("Speech input stopped unexpectedly.")
        }
    }

    func push(_ audio: AVAudioPCMBuffer, time: AVAudioTime? = nil) throws {
        // Input may have been queued before a typed correction. Use the
        // first frame, so a buffer crossing takeover cannot start an action.
        let now = ContinuousClock.now
        var timed = false
        var age = Double(audio.frameLength) / audio.format.sampleRate
        if let time, time.isHostTimeValid, time.hostTime > 0 {
            let host = mach_absolute_time()
            if host > time.hostTime {
                age = max(age, AVAudioTime.seconds(forHostTime: host - time.hostTime))
                timed = true
            }
        }
        // Never sleep or retry on a real-time microphone callback.
        if let sample = try convert(audio), try !offer(sample, captured: now - .seconds(age), timed: timed) {
            throw VoiceError("Speech analysis fell behind. Turn the microphone on again.")
        }
    }

    // Keep the callback off the main actor even when installed from the UI.
    func tap(failed: @escaping @Sendable (Error) -> Void) -> AVAudioNodeTapBlock {
        { [self] buffer, time in
            // The single tap producer can be called again before the main
            // actor removes it. Never resume across a gap in received audio.
            guard !tapFailed else { return }
            do { try push(buffer, time: time) } catch {
                tapFailed = true
                failed(error)
            }
        }
    }

    func replay(_ file: AVAudioFile) async throws {
        let source = file.processingFormat
        let frames = AVAudioFrameCount(max(1, (source.sampleRate * 0.01).rounded()))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: frames) else {
            throw VoiceError("Could not read replay audio.")
        }
        let clock = ContinuousClock()
        let start = clock.now
        while file.framePosition < file.length {
            try Task.checkCancellation()
            try file.read(into: buffer, frameCount: frames)
            guard buffer.frameLength > 0 else { break }
            // Sleep against the file's absolute sample clock to avoid cumulative drift.
            let seconds = Double(file.framePosition) / source.sampleRate
            let due = start + .seconds(seconds)
            try await clock.sleep(until: due)
            // A file can pause briefly without losing a word. Keep only
            // the rejected sample and never move the absolute clock.
            try await feedFile(buffer, due: due)
        }
        input.finish()
    }

    func feedFile(_ buffer: AVAudioPCMBuffer, due: ContinuousClock.Instant) async throws {
        try Task.checkCancellation()
        guard let sample = try convert(buffer) else { return }
        let captured = due - .seconds(Double(buffer.frameLength) / buffer.format.sampleRate)
        while ContinuousClock.now < due + .milliseconds(200) {
            try Task.checkCancellation()
            if try offer(sample, captured: captured, timed: true) { return }
            try await Task.sleep(for: .milliseconds(2))
        }
        throw VoiceError("Speech analysis fell behind the recording.")
    }
}

@MainActor
final class Voice {
    var onTranscript: (String, Bool) -> Void = { _, _ in }
    var onCorrection: (String) -> Void = { _ in }
    var onStatus: (String) -> Void = { _ in }
    var onUnexpectedEnd: (String) -> Void = { _ in }
    var onRapidOnset: (ContinuousClock.Instant?, Duration) -> Void = { _, _ in }
    var onPossibleStop: () -> Void = {}
    var hasActiveWork: () -> Bool = { false }
    var permitsParallelSpeech: (String) -> Bool = { _ in false }
    enum WorkControl: String { case stop, mute }
    var workControl: (String) -> WorkControl? = { _ in nil }
    var onLevel: (Double) -> Void = { _ in }
    /// For isolated direction commands. Leave off for sentences with natural pauses.
    var rapidCommands = false {
        didSet {
            if oldValue != rapidCommands { discardCurrentSpeech() }
        }
    }
    private(set) var listening = false

    private var generation = UUID()
    private var analyzer: SpeechAnalyzer?
    private var engine: AVAudioEngine?
    private var observation: NSObjectProtocol?
    private var stream: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<Void, Never>?
    private var wordResults: Task<Void, Never>?
    private var replay: Task<Void, Never>?
    private var pendingBoundary: Task<Void, Never>?
    private var endingReplay = false
    private var voiceTime: TimeInterval?
    private var onset: TimeInterval?
    private var quietBoundary: TimeInterval?
    private var nextDisplay = 0.0
    private var background = 0.01
    private var detectedSpeech: [(sample: TimeInterval, phrase: Int)] = []
    private var quietBursts = [CMTimeRange]()
    private var quietEdge: CMTime?
    private var quietFinal: (command: String, range: CMTimeRange, at: ContinuousClock.Instant, id: UUID)?
    private var quietConflicts = [CMTimeRange]()
    private var quotedControls = [CMTimeRange]()
    private var freshStart: CMTime?
    private var phrase = 0
    private var committedPhrase = 0
    private var deliveredThrough = CMTime.invalid
    private var discardedAt: ContinuousClock.Instant?
    private var typedPaceAt: ContinuousClock.Instant?
    private var paceThrough = -Double.infinity

    // A confirmed speed change supersedes only earlier pace instructions.
    // Keep independent speech, directions and interruptions in flight.
    func noteTypedPace() {
        typedPaceAt = .now
        paceThrough = max(paceThrough, detectedSpeech.last?.sample ?? -.infinity)
    }

    private static let rapidGrammar = [
        "up", "down", "left", "right", "mute", "hang up", "stop listening",
        "normal mode", "exit directions mode", "exit game mode",
    ]
    // Keep each decoder’s latest lexical reading. A punctuation-only final
    // can confirm its partial, while a different word replaces it.
    private var rapidCandidates = [Bool: String]()
    nonisolated private static func addressedCorrection(_ text: String) -> String? {
        guard text.utf8.count <= 540,
              let match = text.trim.groups(#"^(?:hey[\s,]+)?(?:friday|takeoff)[\s,]+(?:actually|instead)[\s,:]+(.+)$"#)
        else { return nil }
        let instruction = match[1].trim
        guard instruction.first?.isLetter == true,
              instruction.rangeOfCharacter(from: .controlCharacters) == nil,
              instruction.last.map(Self.isSpeechQuote) != true else { return nil }
        return instruction
    }
    private enum RapidRequest: Equatable {
        case pace(Pace)
        case arrows([Step])
        case steer(Int, String, region: String?)
        case policySteer(Int, String, region: String?)
        case localSteer(Int, ArrowLoop.Rule, region: String?)
        case parallelSpeech(String)
        case correction(Data)

        init?(_ text: String) {
            if let correction = Voice.addressedCorrection(text) { self = .correction(Data(correction.utf8)) }
            else if case .pace(let pace)? = Local.steering(text, active: true) { self = .pace(pace) }
            else if let moves = Local.rapidList(text) { self = .arrows(moves) }
            else if text.lowercased().contains("move"), let request = try? ArrowLoop(text, source: "voice") {
                let region = request.observedRegion?.label
                if let rule = request.rule { self = .localSteer(request.limit, rule, region: region) }
                else if request.modelPolicy { self = .policySteer(request.limit, request.goal.canonical, region: region) }
                else { self = .steer(request.limit, request.goal.canonical, region: region) }
            } else if text.utf8.count <= 540, text.lowercased().contains("question"),
                      let question = text.trim.groups(#"^(?:(?:hey +)?friday[, ]+)?(?:please +)?screen +question[\s,.:]+(.+)$"#)?[1],
                      !question.isEmpty {
                // Session applies the same read-only parser used for ordinary
                // speech. This routes a complete request, never a screen action.
                self = .parallelSpeech(question.canonical)
            } else { return nil }
        }
    }
    // A complete primary reading can include an interruption after a
    // continuation or progress cue. Keep the ordinary parser in Session.
    private func taskRequest(_ text: String) -> RapidRequest? {
        if let request = RapidRequest(text) {
            if case .correction = request, !hasActiveWork() { return nil }
            return request
        }
        guard text.utf8.count <= 540, text.contains(where: \.isWhitespace), hasActiveWork(),
              permitsParallelSpeech(text) else { return nil }
        return .parallelSpeech(text.canonical)
    }

    private var pendingRequest: RapidRequest?
    private var revisedPace: StopReading?
    private var commandPrefix: (text: String, final: Bool)?
    private var rejectedDirection = false
    // A final belongs to one decoder's current word. A later lexical
    // reading from that decoder withdraws its earlier confirmation.
    private var directionFinals = Set<Bool>()
    private var confirmedDirection: Bool { !directionFinals.isEmpty }
    // A word-only partial followed by punctuation may be a fragment.
    // Retain it to catch disagreements, but require a lexical final, a
    // primary reading or a fresh whole-phrase confirmation before acting.
    private var hasDirectionEvidence: Bool { confirmedDirection || rapidCandidates[false] != nil }
    private var discardedSample = -Double.infinity
    private var longerReading: StopReading?
    private var longerRange: CMTimeRange? { longerReading?.range }
    private var longerUtterance: Bool { longerRange != nil }
    private var retry: (start: Double, due: Double)?
    private var retryTask: Task<Void, Never>?
    private var wordLocale: Locale?
    // Never save microphone data. Only keep the most recent second of
    // immutable buffers in isolated-command mode, capped by both time and count.
    private var recentAudio: [(time: Double, chunk: AnalyzerInput)] = []

    private func clearCandidate(preserveFocus: Bool = false) {
        if !preserveFocus { onRapidOnset(nil, .zero) }
        rapidCandidates.removeAll()
        pendingRequest = nil
        revisedPace = nil
        commandPrefix = nil
        rejectedDirection = false
        directionFinals.removeAll()
        longerReading = nil
        retry = nil
        // Cancellation is cooperative. Keep the slot occupied until the task exits.
        retryTask?.cancel()
    }

    private func deliverCandidate(_ retry: String? = nil) {
        // A streaming final can end before the rest of a sentence has
        // arrived. Only a reading through the last voiced sample can act.
        if retry == nil, let last = detectedSpeech.last,
            !rapidCandidates.keys.contains(where: { reader in
                let reading = stopReadings[reader]?.last { $0.phrase == last.phrase }
                return (reading?.range.end.seconds ?? -.infinity) > last.sample
            }) { return }
        let readings = Set(rapidCandidates.values)
        guard rapidCommands, onset == nil, phrase > committedPhrase,
            retry != nil || hasDirectionEvidence,
            !longerUtterance,
            pendingMute == nil, pendingStops.isEmpty, let command = retry ?? readings.first,
            readings.allSatisfy({ $0 == command })
        else { return }
        // A word-only direction cannot overrule a conflicting sentence.
        // Keep the existing final requirement for microphone controls.
        if rejectedDirection {
            let confirmed = Local.directions.contains(command) ? directionFinals.contains(false) : confirmedDirection
            guard confirmed else { return }
        }
        committedPhrase = phrase
        rapidCandidates.removeAll()
        // A continuation requires a live task at the instant of delivery.
        // Never let an expired request fall through as an unrelated goal.
        if case .pace(let pace)? = pendingRequest {
            guard Local.steering(command, active: hasActiveWork()) == .pace(pace),
                  !detectedSpeech.contains(where: { $0.phrase == phrase && $0.sample <= paceThrough })
            else { return }
        }
        if case .parallelSpeech? = pendingRequest, !hasActiveWork() { return }
        if case .correction(let bytes)? = pendingRequest {
            guard hasActiveWork(), let last = detectedSpeech.last, last.phrase == phrase,
                  let primary = stopReadings[false]?.last(where: { $0.phrase == phrase }),
                  primary.final, primary.correction == bytes,
                  primary.range.end.seconds > last.sample else { return }
            onCorrection(String(decoding: bytes, as: UTF8.self))
        } else if Local.mute(command) { deliverStop(command, phrase: phrase) }
        else { onTranscript(command, true) }
    }

    // With no primary reading, a short word-only noncommand can mask
    // an interruption. Never reconsider a sentence, direction or mute.
    private var unresolvedWord: String? {
        guard rapidCandidates.isEmpty, !longerUtterance, pendingMute == nil, pendingStops.isEmpty,
              stopReadings[false]?.contains(where: { $0.phrase == phrase }) != true,
              let word = stopReadings[true]?.last(where: { $0.phrase == phrase }),
              !word.emergency, word.text.count > 1, word.text.allSatisfy(\.isLetter),
              Local.steering(word.text, active: false) == nil,
              !Self.rapidGrammar.contains(where: { $0.hasPrefix(word.text) })
        else { return nil }
        return word.text
    }

    // Require a complete independent final and the same word among
    // Speech's leading readings. A lower-ranked suggestion cannot act.
    nonisolated private static func interruption(_ text: String, alternatives: [String],
                                                  independent: String) -> String? {
        func word(_ raw: String) -> String {
            raw.trim.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:…"))
        }
        let first = word(text), vote = word(independent)
        guard !first.isEmpty, first.allSatisfy(\.isLetter), vote.allSatisfy(\.isLetter),
              Local.stop(vote, exact: true) else { return nil }
        let second = alternatives.lazy.map(word).first { !$0.isEmpty && $0 != first }
        return first == vote || (!first.hasPrefix(vote) && second == vote) ? vote : nil
    }

    // A late lexical revision can arrive while a retry is being decoded.
    // Only a bare reading or a compatible prefix can support a solo Stop.
    private func supportsRetryStop(_ word: String) -> Bool {
        !longerUtterance && stopReadings.values.allSatisfy { readings in
            readings.last { $0.phrase == phrase }.map { word.hasPrefix($0.text) } ?? true
        }
    }

    private var activePair: Bool {
        listening && analyzer != nil && results != nil && wordResults != nil && wordLocale != nil
    }

    // Ignore empty and punctuation-only final counts, but retain their
    // contents. A separate opening quote must still protect literal text.
    private struct RetryFinal {
        private var text = ""
        private var count = 0
        var single: String? { count == 1 ? text : nil }

        @discardableResult mutating func append(_ value: String) -> Bool {
            text += value
            guard value.contains(where: { !$0.isWhitespace && !$0.isPunctuation }) else { return false }
            count += 1
            return true
        }
    }

    // The streaming decoder may finalize just punctuation after a useful
    // partial. If both decoders missed, ask for a fresh whole-clip final.
    private func reconsider(from start: Double) {
        deliverCandidate()
        let unresolved = unresolvedWord
        guard unresolved == nil || activePair else { return }
        guard rapidCommands, phrase > committedPhrase, !rejectedDirection || unresolved != nil, !longerUtterance,
            pendingMute == nil, pendingStops.isEmpty, retryTask == nil, !hasDirectionEvidence,
            let locale = wordLocale, let first = recentAudio.first, first.time <= start
        else { return }
        let id = generation, number = phrase
        let samples = recentAudio.drop { $0.time < start - 0.06 }.map(\.chunk)
        retryTask = Task { [weak self] in
            defer { self?.retryTask = nil }
            guard let (text, vote) = try? await Self.decode(samples, locale: locale, verify: unresolved != nil),
                !Task.isCancelled, let self, self.generation == id, self.phrase == number,
                self.rapidCommands, self.committedPhrase < number,
                let first = self.recentAudio.first, first.time <= start
            else { return }
            if let unresolved {
                // Reject a late revision and a prefix clipped from a longer word.
                // The extra pass can only interrupt, never issue a direction.
                guard self.activePair, self.unresolvedWord == unresolved,
                      let vote, !unresolved.hasPrefix(vote) else { return }
                self.deliverStop(vote, phrase: number)
                return
            }
            let command = text.trim.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:…"))
            if !command.contains(where: { "\"“”‘’'«»".contains($0) }),
               self.supportsRetryStop(command), Local.stop(command, exact: true) {
                self.deliverStop(command, phrase: number)
            } else if Self.rapidGrammar.contains(command) {
                self.deliverCandidate(command)
            }
        }
    }

    nonisolated private static func decode(_ samples: [AnalyzerInput], locale: Locale, verify: Bool)
        async throws -> (String, String?)
    {
        try Task.checkCancellation()
        guard let format = samples.first?.buffer.format else { throw CancellationError() }
        let (inputs, stream) = AsyncStream<AnalyzerInput>.makeStream()
        stream.yield(AnalyzerInput(buffer: try SpeechInput.silence(0.24, format: format)))
        for sample in samples { stream.yield(sample) }
        stream.yield(AnalyzerInput(buffer: try SpeechInput.silence(0.10, format: format)))
        stream.finish()

        // Use the same inventory as the active stream. Module status can
        // report “supported” even for the pair already decoding this audio.
        if verify {
            guard SpeechTranscriber.isAvailable, await DictationTranscriber.installedLocales.contains(locale),
                  await SpeechTranscriber.installedLocales.contains(locale) else { throw CancellationError() }
            try Task.checkCancellation()
        }
        let decoder = SpeechTranscriber(locale: locale, preset: verify ? .transcriptionWithAlternatives : .transcription)
        var modules: [any SpeechModule] = [decoder]
        let primary = verify ? DictationTranscriber(locale: locale, preset: .progressiveLongDictation) : nil
        if let primary {
            guard primary.selectedLocales.contains(locale), decoder.selectedLocales.contains(locale)
            else { throw CancellationError() }
            modules.insert(primary, at: 0)
        }
        let analyzer = SpeechAnalyzer(
            modules: modules, options: .init(priority: .userInitiated, modelRetention: .lingering))
        return try await withTaskCancellationHandler {
            let vote = primary.map { reader in
                Task {
                    var result = RetryFinal()
                    for try await segment in reader.results where segment.isFinal {
                        result.append(String(segment.text.characters))
                    }
                    return result.single ?? ""
                }
            }
            defer { vote?.cancel() }
            if verify { try await analyzer.prepareToAnalyze(in: format) }
            try await analyzer.start(inputSequence: inputs)
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            try Task.checkCancellation()
            var result = RetryFinal(), alternatives = [String]()
            for try await segment in decoder.results where segment.isFinal {
                if result.append(String(segment.text.characters)), verify {
                    alternatives = segment.alternatives.map { String($0.characters) }
                }
            }
            guard let text = result.single else { return ("", nil) }
            guard let vote else { return (text, nil) }
            return (text, interruption(text, alternatives: alternatives, independent: try await vote.value))
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    private var emergencyPhrase = 0
    // A discarded, provisional or directions-only interruption may still
    // halt work. It cannot authorize an unrelated desktop action.
    private(set) var interruptionOnly = false
    // A final can trail several quick commands. Adjacent audio intervals
    // can also share one acoustic onset. Keep bounded evidence per decoder.
    private struct StopReading {
        let phrase: Int
        let text: String
        let emergency: Bool
        let final: Bool
        let range: CMTimeRange
        let quotedTail: String?
        var correction: Data? = nil

        // Command normalization strips closing punctuation. Keep evidence
        // of a complete final quotation separately, never across clauses.
        static func quotation(in text: String) -> String? {
            guard text.contains(where: { "\"“‘'".contains($0) }),
                  let match = text.groups(#"^\w(?:[\w ]|(?<=\w)['’-](?=\w))*:? (?:"([^"]+)"|“([^”]+)”|‘([^’]+)’|'([^']+)')[.!?]*$"#)
            else { return nil }
            return match.dropFirst().first { !$0.isEmpty }?.lowercased()
                .replacingOccurrences(of: #"[.!?]+$"#, with: "", options: .regularExpression)
        }

        func sameText(as other: Self) -> Bool {
            text.replacingOccurrences(of: "’", with: "'") == other.text.replacingOccurrences(of: "’", with: "'")
        }

        func sameWords(as other: Self) -> Bool {
            range == other.range && sameText(as: other)
        }

        // A full primary reading may trim leading quiet time differently.
        // Keep the end fixed so a later interruption still has its own scope.
        func agrees(with other: Self, speech: [(sample: TimeInterval, phrase: Int)]) -> Bool {
            guard phrase == other.phrase, quotedTail == other.quotedTail,
                  sameText(as: other), range.end == other.range.end else { return false }
            if range.start == other.range.start { return true }
            let from = min(range.start, other.range.start).seconds
            let to = max(range.start, other.range.start).seconds
            return !speech.contains { $0.sample >= from && $0.sample < to }
        }

        func containsClippedWord(_ command: String, in interval: CMTimeRange,
                                 speech: [(sample: TimeInterval, phrase: Int)]) -> Bool {
            guard !emergency, range.start == interval.start, interval.end <= range.end else { return false }
            // A decoder can trim silent padding when it shortens a final.
            // Never ignore a later word or a cut that drops voiced samples.
            if interval.end != range.end {
                let from = interval.start.seconds, cut = interval.end.seconds, to = range.end.seconds
                guard speech.contains(where: { $0.phrase == phrase && $0.sample >= from && $0.sample < cut }),
                      !speech.contains(where: { $0.sample >= cut && $0.sample < to }) else { return false }
            }
            if let quotedTail { return quotedTail == command }
            // A decoder can also repeat the first syllable of a longer
            // word. Don't let that repetition replace the full reading.
            if text.hasPrefix(command), text.allSatisfy(\.isLetter) { return true }
            return text.hasSuffix(" " + command)
                && text.allSatisfy { !$0.isPunctuation || $0 == "'" || $0 == "’" }
        }
    }
    private var stopReadings = [Bool: [StopReading]]()

    // Decoder timestamps can move through silence. A broad partial must
    // not hide a later interruption. Only use the latest agreement: either
    // decoder may have extended the earlier phrase to include this word.
    private func followsConfirmedReading(_ range: CMTimeRange) -> Bool {
        guard let estimate = longerRange,
              let prior = stopReadings[false]?.last(where: { $0.phrase == phrase }), prior.final, !prior.emergency,
              let other = stopReadings[true]?.last(where: { $0.phrase == phrase }),
              prior.quotedTail == other.quotedTail, prior.sameText(as: other),
              let end = Self.activity(in: prior.range, samples: detectedSpeech), end.sample < range.start.seconds,
              // The two decoders can include different amounts of silence.
              // Only relax timing for recognizing a *later* primary Stop.
              let span = speechSpan(prior.range, through: end.sample),
              let last = Self.activity(in: other.range, samples: detectedSpeech),
              speechSpan(other.range, through: last.sample) == span
        else { return false }
        let from = min(prior.range.start, estimate.start).seconds
        let to = max(prior.range.start, estimate.start).seconds
        if detectedSpeech.contains(where: { $0.phrase == phrase && $0.sample >= from && $0.sample < to }) { return false }
        // A repeated short final cannot disprove a different, longer reading.
        return !stopReadings.values.contains { recent in
            recent.contains { reading in
                guard reading.phrase == phrase, !reading.emergency, reading.range.end > range.start,
                      !reading.sameText(as: prior) else { return false }
                // Ignore disagreement confined to the prior voiced samples.
                let last = Self.activity(in: reading.range, samples: detectedSpeech)
                return (last?.sample ?? .infinity) >= range.start.seconds
            }
        }
    }

    private var endpointSilence: TimeInterval { rapidCommands ? 0.10 : 0.25 }
    private struct PendingStop {
        var wordsOnly: Bool
        var command: String
        var range: CMTimeRange
        let suffix: Bool
        var confirmed: Bool
        var clippedFrom: StopReading?
        var deadline: ContinuousClock.Instant
        var task: Task<Void, Never>
    }
    private var pendingStops = [Int: PendingStop]()

    // Do not treat ordinary speech, or turning off the microphone, as a
    // request to stop input. A revised partial releases this hold.
    var possibleStop: Bool {
        pendingStops.values.contains { !Local.mute($0.command) }
    }

    // This remains set even if the last provisional Stop is withdrawn.
    // A queued meter event may start a new phrase before the timer runs.
    private struct PendingMute {
        var phrase: Int
        var command: String
        // Each confirmed microphone request owns its interval even when
        // other phrases are buffered. A provisional mute has no final end.
        var confirmed: [Int: CMTime]
        let task: Task<Void, Never>
    }
    private var pendingMute: PendingMute?

    // Mute ends the spoken direction queue, but independent work can
    // continue. Hold the next arrow while a separate Stop can still win.
    func blocksInput(duringDirections: Bool) -> Bool {
        possibleStop || (duringDirections && pendingMute != nil)
    }

    private func cancelPendingStops() {
        pendingMute?.task.cancel()
        pendingMute = nil
        for (_, stop) in pendingStops { stop.task.cancel() }
        pendingStops.removeAll()
    }

    private func deliverStop(_ command: String, phrase number: Int, ordinaryFinal: Bool = false,
                             primaryRange: CMTimeRange? = nil) {
        guard number > emergencyPhrase else { return }
        // The microphone closes both decoders. If separate speech is
        // already buffered, its Stop can arrive either before or just
        // after the mute callback. Use one fixed deadline for both orders.
        guard Local.mute(command) else {
            commitStop(command, phrase: number, ordinaryFinal: ordinaryFinal)
            return
        }
        let separate = pendingMute != nil || pendingStops.keys.contains(where: { $0 != number })
            || detectedSpeech.contains(where: { $0.phrase != number && $0.phrase > emergencyPhrase })
        // Distinct primary finals can share one meter onset. If speech is
        // already buffered after a final mute, give a later Stop the same
        // fixed window. Never promote a clipped revision of the mute itself.
        let through = primaryRange?.end ?? .invalid
        let trailing = through.isNumeric && detectedSpeech.last.map {
            $0.phrase == number && $0.sample >= through.seconds
        } == true
        if separate || trailing {
            pendingStops.removeValue(forKey: number)?.task.cancel()
            committedPhrase = max(committedPhrase, phrase)
            if pendingMute != nil {
                pendingMute?.phrase = number
                pendingMute?.command = command
                pendingMute?.confirmed[number] = through
                return
            }
            let limit = ContinuousClock.now.advanced(by: .milliseconds(20))
            for (key, reading) in pendingStops where reading.deadline > limit && !Local.mute(reading.command) {
                reading.task.cancel()
                pendingStops[key]?.deadline = limit
                pendingStops[key]?.task = scheduleStop(phrase: key, deadline: limit)
            }
            let id = generation
            let timer = Task { [weak self] in
                do { try await Task.sleep(until: limit, clock: .continuous) } catch { return }
                guard let self, self.generation == id, !Task.isCancelled else { return }
                self.resolveInterruption()
            }
            pendingMute = PendingMute(phrase: number, command: command, confirmed: [number: through], task: timer)
            return
        }
        commitStop(command, phrase: number, ordinaryFinal: ordinaryFinal)
    }

    // At the mute deadline or end of input, prefer a separate Stop.
    // No further correction can arrive after closing the listener.
    private func resolveInterruption() {
        if let (number, reading) = pendingStops.first(where: { !Local.mute($0.value.command) }) {
            commitStop(reading.command, phrase: number)
        } else if let pendingMute {
            commitStop(pendingMute.command, phrase: pendingMute.phrase)
        } else if let last = pendingStops.keys.max(), let reading = pendingStops[last] {
            commitStop(reading.command, phrase: last)
        }
    }

    private func commitStop(_ command: String, phrase number: Int, ordinaryFinal: Bool = false) {
        quietFinal = nil
        cancelPendingStops()
        emergencyPhrase = number
        interruptionOnly = !ordinaryFinal || rapidCommands || number <= committedPhrase
        defer { interruptionOnly = false }
        committedPhrase = max(committedPhrase, number)
        onTranscript(command, true)
    }

    private func scheduleStop(phrase number: Int, deadline: ContinuousClock.Instant) -> Task<Void, Never> {
        let id = generation
        return Task { [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            guard let self, self.generation == id, !Task.isCancelled,
                let latest = self.pendingStops.removeValue(forKey: number)
            else { return }
            self.deliverStop(latest.command, phrase: number)
        }
    }

    // Both decoders can emit the same prefix while a word is still being
    // spoken. A secondary final or agreement after the acoustic endpoint
    // needs only a short window for a more specific primary reading.
    private func allowRevision(
        _ command: String, phrase number: Int, range: CMTimeRange, wordsOnly: Bool, suffix: Bool, matched: Bool, confirmed: Bool
    ) {
        // A drag can be waiting on the receiving process. Release held
        // input as soon as this starts, even before the next dispatch check.
        let wasPending = possibleStop
        defer { if !wasPending && possibleStop { onPossibleStop() } }
        let delay: Duration
        if matched { delay = .milliseconds(20) }
        else if onset != nil { delay = .milliseconds(320) }
        else { delay = .seconds(endpointSilence + 0.07) }
        let deadline = ContinuousClock.now.advanced(by: delay)
        // Revisions may change the wording or accelerate a deadline, never
        // extend it. A primary final can still interrupt synchronously.
        if let pending = pendingStops[number], pending.deadline <= deadline {
            pendingStops[number]?.wordsOnly = wordsOnly
            pendingStops[number]?.command = command
            pendingStops[number]?.range = range
            pendingStops[number]?.confirmed = confirmed
            return
        }
        pendingStops[number]?.task.cancel()
        let task = scheduleStop(phrase: number, deadline: deadline)
        pendingStops[number] = PendingStop(
            wordsOnly: wordsOnly, command: command, range: range, suffix: suffix,
            confirmed: confirmed, deadline: deadline, task: task)
    }

    // Distinguish an unfinished decoder from a final with no app suggestion.
    private var appPartial: (range: CMTimeRange, text: String)?
    private var secondReading: (span: ClosedRange<TimeInterval>, text: String?)?
    private(set) var alternative: String?
    private typealias Reading = (span: ClosedRange<TimeInterval>, tokens: [String])
    private var alternate: Reading?
    private var primaryHistory: [Reading] = []

    /// Resolve a single disputed article in literal dictation only if an earlier hypothesis
    /// AND the independent decoder support it. Never turn alternative text into an action.
    private func reconcile(_ input: String, range: CMTimeRange, last: TimeInterval) -> String {
        defer { primaryHistory.removeAll() }
        var original = input.split(separator: " ").map(String.init)
        let tokens = original.map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        // Adjacent results may share an acoustic onset. Require both full
        // readings to cover the same speech and an earlier matching prefix.
        guard tokens.first == "type", tokens.count >= 3, let secondary = alternate,
            tokens.count == secondary.tokens.count, let span = speechSpan(range, through: last),
            secondary.span == span else { return input }
        let alternate = secondary.tokens
        let differences = tokens.indices.filter { tokens[$0] != alternate[$0] }
        let articles = ["a", "an", "the"]
        guard differences.count == 1, let i = differences.first, i > 0, i + 1 < tokens.count,
            articles.contains(tokens[i]), articles.contains(alternate[i]),
            primaryHistory.contains(where: {
                $0.span.lowerBound == span.lowerBound && $0.span.upperBound <= span.upperBound
                    && $0.tokens.count > i && $0.tokens.prefix(i + 1).elementsEqual(alternate.prefix(i + 1))
            })
        else { return input }
        original[i] = alternate[i]
        return original.joined(separator: " ")
    }

    // Track only replay boundaries. Microphone input never waits for a prior cut.
    private func requestBoundary(_ analyzer: SpeechAnalyzer, through end: CMTime) {
        guard !endingReplay else { return }
        let id = generation, previous = pendingBoundary
        let task = Task { [weak self] in
            if let previous { await previous.value }
            guard self?.generation == id, !Task.isCancelled else { return }
            try? await analyzer.finalize(through: end)
        }
        if replay != nil { pendingBoundary = task }
    }

    private func finishReplay(_ id: UUID, analyzer: SpeechAnalyzer) async throws {
        try check(id)
        endingReplay = true  // Late meter callbacks cannot enqueue a cut after EOF.
        await pendingBoundary?.value
        try check(id)
        try await analyzer.finalizeAndFinishThroughEndOfInput()
    }

    // A tap can return 100 ms even when asked for 10 ms. A packet can
    // contain both speech and padding. Keep its original decoder input and
    // endpoint timing, but compare readings only with voiced meter windows.
    private func markSpeech(in buffer: AVAudioPCMBuffer, at end: CMTime, threshold: Double,
                            captured: ContinuousClock.Instant, timed: Bool) -> Duration {
        func record(_ sample: Double, from firstFrame: Int) {
            detectedSpeech.append((sample, phrase))
            // Only a timestamped packet can place a later voiced window
            // after a typed pace change. Keep uncertain packets together.
            if let typedPaceAt, captured <= typedPaceAt,
               !timed || captured + .seconds(Double(firstFrame) / buffer.format.sampleRate) <= typedPaceAt {
                paceThrough = max(paceThrough, sample)
            }
        }
        let frames = Int(buffer.frameLength)
        let step = max(1, Int((buffer.format.sampleRate * 0.01).rounded()))
        var first: Int?
        if frames > step {
            for lower in stride(from: 0, to: frames, by: step) {
                let upper = min(lower + step, frames)
                if SpeechInput.level(buffer, lower..<upper) <= threshold { continue }
                if first == nil { first = lower }
                let tick = end.value - Int64(frames - upper)
                record(Double(tick) / Double(end.timescale), from: lower)
            }
        }
        if first == nil { record(end.seconds, from: 0) }
        if detectedSpeech.count > 3_000 { detectedSpeech.removeFirst(1_000) }
        return .seconds(Double(first ?? 0) / buffer.format.sampleRate)
    }

    // A large tap can average two or more voiced 10 ms intervals below
    // the ordinary meter gate. Save their times only, never samples or
    // command authority. Require adjacent intervals to reject a single tick.
    private func rememberBurst(_ buffer: AVAudioPCMBuffer, at end: CMTime, threshold: Double) {
        let step = max(1, Int((buffer.format.sampleRate * 0.01).rounded()))
        let frames = Int(buffer.frameLength)
        // Carry just the end time of a complete voiced interval. A gap,
        // partial interval or takeover must break adjacency.
        let start = CMTime(value: end.value + 1 - Int64(frames), timescale: end.timescale)
        var previous = quietEdge == start
        quietEdge = nil
        guard frames > step else { return }
        for i in stride(from: 0, through: frames - step, by: step) {
            let voiced = SpeechInput.level(buffer, i..<(i + step)) > threshold
            if voiced && previous {
                let first = end.value + 1 - Int64(frames - i + step)
                quietBursts.append(CMTimeRange(start: CMTime(value: first, timescale: end.timescale),
                                               duration: CMTime(value: Int64(2 * step), timescale: end.timescale)))
                if quietBursts.count > 32 { quietBursts.removeFirst() }
            }
            previous = voiced
        }
        if previous && frames.isMultiple(of: step) {
            quietEdge = CMTime(value: end.value + 1, timescale: end.timescale)
        }
    }

    // The recognizer may wait over a second for a spontaneous phrase break.
    // After speech falls quiet, ask for a final result without closing the stream.
    private func sample(_ value: Double, at end: CMTime, chunk: AnalyzerInput, captured: ContinuousClock.Instant = .now,
                        timed: Bool = false) {
        // Base endpoints on consumed samples so a delayed UI callback cannot
        // turn a scheduling hiccup into an early phrase break.
        let now = end.seconds
        let stale = discardedAt.map { captured <= $0 } ?? false
        let early = quietFinal
        quietFinal = nil
        if !rapidCommands, !stale, freshStart == nil {
            freshStart = CMTime(value: end.value + 1 - Int64(chunk.buffer.frameLength), timescale: end.timescale)
        }
        if rapidCommands && wordLocale != nil && !stale {
            recentAudio.append((now, chunk))
            while let first = recentAudio.first, now - first.time > 1 || recentAudio.count > 150 {
                recentAudio.removeFirst()
            }
        }
        if now >= nextDisplay {
            nextDisplay = now + 0.04
            onLevel(value)
        }
        let threshold = max(rapidCommands ? 0.065 : 0.025, min(0.12, background * 2.5))
        if value > threshold {
            // If a new onset interrupts a short word's extended quiet tail,
            // end that word at the last silent buffer. Preserve the full tail
            // for isolated words. A true Stop must have its own interval.
            if rapidCommands, let start = onset, let last = voiceTime, let analyzer {
                let previous = end - CMTime(value: CMTimeValue(chunk.buffer.frameLength), timescale: end.timescale)
                let quiet = previous.seconds - last
                if previous.seconds >= 0.48, previous.seconds - start >= 0.24, quiet >= endpointSilence {
                    requestBoundary(analyzer, through: previous)
                    onset = nil
                }
            }
            quietBoundary = nil
            let starting = onset == nil
            if starting {
                // A new word can start before the previous quiet-tail retry.
                // Only flush an exact final through normal arbitration.
                if !stale, rapidCommands, retry != nil, confirmedDirection {
                    let id = generation
                    deliverCandidate()
                    guard generation == id else { return }
                }
                onset = now
                phrase += 1
                clearCandidate()
                commandPrefix = ("", false)
            }
            let offset = markSpeech(in: chunk.buffer, at: end, threshold: threshold, captured: captured, timed: timed)
            if starting && rapidCommands && !stale && !possibleStop {
                let span = Double(chunk.buffer.frameLength) / chunk.buffer.format.sampleRate
                if span.isFinite && span > 0 { onRapidOnset(captured + offset, .seconds(span) - offset) }
            }
            // Queued meter events may predate the user's last typed correction.
            // Keep their activity so an emergency Stop can still be recognized.
            if stale {
                committedPhrase = max(committedPhrase, phrase)
                discardedSample = max(discardedSample, now)
            }
            voiceTime = now
        } else {
            if !rapidCommands, !stale, value > 0 {
                rememberBurst(chunk.buffer, at: end, threshold: threshold)
                // The recognizer can consume a packet before its meter runs.
                // Only the next packet, fully captured before that result,
                // can complete the evidence for an exact primary interruption.
                if let early, early.id == generation, discardedAt.map({ captured > $0 }) ?? true {
                    let frames = Int64(chunk.buffer.frameLength)
                    let start = CMTime(value: end.value + 1 - frames, timescale: end.timescale)
                    let through = CMTime(value: end.value + 1, timescale: end.timescale)
                    let finished = captured + .seconds(Double(frames) / chunk.buffer.format.sampleRate)
                    if finished <= early.at, finished.duration(to: .now) <= .milliseconds(120),
                       start < early.range.end, early.range.end <= through,
                       deliverQuietStop(early.command, range: early.range) { return }
                }
            }
            background = background * 0.92 + value * 0.08
            if let retry, now >= retry.due {
                self.retry = nil
                reconsider(from: retry.start)
            }
            // In isolated-command mode, close the quiet tail once. This
            // keeps the previous word's release out of the next utterance
            // without delaying the first result or guessing a homophone.
            if let boundary = quietBoundary, now >= boundary {
                quietBoundary = nil
                if rapidCommands, let analyzer {
                    requestBoundary(analyzer, through: end)
                }
            }
            guard let start = onset, let last = voiceTime, let analyzer else { return }
            // A short consonant gap within a single word is not a command boundary.
            // Brief vowel sounds need more trailing context to distinguish
            // the final consonant. Longer words can be committed earlier.
            let short = last - start < 0.20
            var silence = rapidCommands && short ? 0.20 : endpointSilence
            // A provisional Stop can precede the rest of a microphone request.
            // If its deadline is near and speech has fallen quiet, ask for the
            // final wording before the fallback fires. Never delay the Stop.
            if !rapidCommands, let pending = pendingStops[phrase],
                captured < pending.deadline, captured.advanced(by: .milliseconds(70)) >= pending.deadline
            {
                silence = 0.05
            }
            // Give both decoders their initial context before the first forced break.
            guard now >= 0.48, now - last >= silence, now - start >= (rapidCommands ? 0.24 : 0.36) else {
                return
            }
            // Anchor the optional second cut to the last voiced sample so a
            // longer first wait preserves the next word's leading silence.
            if rapidCommands { quietBoundary = last + (short ? 0.39 : 0.32) }
            // Let the fast streaming path finish first. Keep the complete
            // short utterance and a quiet tail available to the optional retry.
            if rapidCommands, last - start < 0.65 {
                retry = (start, max(last + 0.18, now + 0.06))
            }
            voiceTime = nil
            onset = nil
            if rapidCommands && retry == nil && confirmedDirection { deliverCandidate() }
            requestBoundary(analyzer, through: end)
        }
    }

    // Waiting for an alternate spelling must not block the next Stop on
    // the primary result stream. Only ordinary revisions queue behind it.
    private struct WaitingReading {
        let text: String
        let final: Bool
        let range: CMTimeRange
        let appSample: TimeInterval?
        let deadline: ContinuousClock.Instant
    }
    private var waitingReadings = [WaitingReading]()
    private var readingTask: Task<Void, Never>?

    private func clearReadings() {
        readingTask?.cancel()
        readingTask = nil
        waitingReadings.removeAll()
    }

    private func primary(_ text: String, final: Bool, range: CMTimeRange) {
        let quotedControl = !rapidCommands && Self.quotedInterruption(text)
        if final, quotedControl { rememberQuotation(range) }
        let mayWait = final && !rapidCommands && wordResults != nil
        let app = mayWait && appCommand(text) ? Self.activity(in: range, samples: detectedSpeech) : nil
        let needsApp = app.map { $0.phrase > committedPhrase && secondReading?.span.upperBound != $0.sample } ?? false
        let needsText = mayWait && text.lowercased().hasPrefix("type ")
        // A Stop or a microphone request can supersede earlier instructions.
        if (!needsApp && !needsText && waitingReadings.isEmpty) ||
            (!quotedControl && (Local.stop(text) || Local.mute(text, final: final))) {
            let previous = emergencyPhrase
            receive(text, final: final, range: range, wordsOnly: false)
            if possibleStop || previous != emergencyPhrase { clearReadings() }
            return
        }
        // A complete interruption in a fresh clause must not sit behind
        // spelling checks. Never lift words out of a queued app or text final.
        if final, !rapidCommands, !quotedControl, let earlier = waitingReadings.first, earlier.final,
           earlier.range.end <= range.start, hasActiveWork(), range.start.seconds > discardedSample,
           !deliveredThrough.isValid || range.start >= deliveredThrough,
           let activity = Self.activity(in: range, samples: detectedSpeech),
           activity.phrase == phrase, phrase > committedPhrase, phrase > emergencyPhrase,
           let control = workControl(text),
           !detectedSpeech.contains(where: {
               $0.phrase == phrase && $0.sample >= earlier.range.end.seconds &&
                   ($0.sample < range.start.seconds || $0.sample >= range.end.seconds)
           }),
           waitingReadings.dropFirst().allSatisfy({ prior in
               !prior.final && prior.range.start >= range.start && prior.range.end <= range.end &&
                   text.lowercased().hasPrefix(prior.text.lowercased())
           }) {
            clearReadings()
            deliverStop(control.rawValue, phrase: activity.phrase, primaryRange: range)
            return
        }
        guard waitingReadings.count < 20 else {
            end(generation, message: "Speech analysis fell behind. Listening stopped.")
            return
        }
        let wait = needsApp ? 100 : (needsText ? 45 : 0)
        waitingReadings.append(WaitingReading(
            text: text, final: final, range: range, appSample: app?.sample,
            deadline: .now.advanced(by: .milliseconds(wait))))
        drainReadings()
    }

    private func drainReadings() {
        while let next = waitingReadings.first {
            // A matching app final can release the wait before its deadline.
            if wordResults != nil, ContinuousClock.now < next.deadline,
                next.appSample == nil || next.appSample != secondReading?.span.upperBound {
                guard readingTask == nil else { return }
                let id = generation
                readingTask = Task { [weak self] in
                    do { try await Task.sleep(until: next.deadline, clock: .continuous) } catch { return }
                    guard let self, self.generation == id, !Task.isCancelled else { return }
                    self.readingTask = nil
                    self.drainReadings()
                }
                return
            }
            readingTask?.cancel()
            readingTask = nil
            waitingReadings.removeFirst()
            receive(next.text, final: next.final, range: next.range, wordsOnly: false)
        }
    }

    private func appCommand(_ text: String) -> Bool {
        text.range(of: #"^\s*(?:please )?(?:switch to|open|launch|bring) "#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    // Decoders may include different amounts of leading silence. Only compare
    // readings covering exactly the same voiced samples, even under one onset.
    private func speechSpan(_ range: CMTimeRange, through last: TimeInterval) -> ClosedRange<TimeInterval>? {
        let start = range.start.seconds
        // A late meter sample must not make an invalid interval.
        guard let first = detectedSpeech.first(where: { $0.sample >= start })?.sample, first <= last else { return nil }
        return first...last
    }

    private func noteAppReading(_ clean: String, final: Bool, range: CMTimeRange, last: TimeInterval) {
        let words = clean.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let full = appCommand(words) ? words : nil
        guard final else {
            if !words.isEmpty { appPartial = full.map { (range, $0) } }
            return
        }
        // The on-device decoder can terminate a complete reading with just
        // punctuation or a punctuated suffix over the identical audio range.
        // This can only offer clarification, never issue an app command.
        var suggestion = full
        if full == nil, let previous = appPartial, previous.range == range,
            words.isEmpty || (clean.first?.isPunctuation == true && previous.text.lowercased().hasSuffix(" " + words.lowercased()))
        {
            suggestion = previous.text
        }
        appPartial = nil
        secondReading = speechSpan(range, through: last).map { ($0, suggestion) }
    }

    // CMTimeRange excludes its end. A sample on the next boundary belongs to the next phrase.
    static func activity(in range: CMTimeRange, samples: [(sample: TimeInterval, phrase: Int)])
        -> (sample: TimeInterval, phrase: Int)?
    {
        let from = range.start.seconds, to = range.end.seconds
        guard to > from, let point = samples.last(where: { $0.sample < to }), point.sample >= from else { return nil }
        return point
    }

    private func deliverQuietStop(_ command: String, range: CMTimeRange) -> Bool {
        guard listening, !rapidCommands, let freshStart, range.start >= freshStart,
              Self.activity(in: range, samples: detectedSpeech) == nil else { return false }
        var supported = false
        for pair in quietBursts where range.start <= pair.start && range.end >= pair.end {
            guard !quietConflicts.contains(where: { $0.start < pair.end && $0.end > pair.start }),
                  !waitingReadings.contains(where: { $0.range.start < pair.end && $0.range.end > pair.start })
            else { return false }
            supported = true
        }
        guard supported else { return false }
        quietBursts.removeAll()
        quietEdge = nil
        commitStop(command, phrase: phrase)
        return true
    }

    // Wait for the phrase to close before using a direction partial. An
    // opening word can belong to a longer sentence. Stop has its own path.
    nonisolated private static func isSpeechQuote(_ character: Character) -> Bool {
        character == "\"" || character == "'" || character.unicodeScalars.contains {
            $0.properties.generalCategory == .initialPunctuation || $0.properties.generalCategory == .finalPunctuation
        }
    }

    private static func quotedInterruption(_ text: String) -> Bool {
        let edges = text.trim.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:…"))
        if edges.first.map(isSpeechQuote) == true { return Local.stop(text) || Local.mute(text) }
        // A closing quote can survive a clipped reading. A quote around a
        // later argument must never suppress an unquoted leading Stop.
        guard edges.last.map(isSpeechQuote) == true, !edges.dropLast().contains(where: isSpeechQuote) else { return false }
        return Local.stop(text, exact: true) || Local.mute(text)
    }

    private func rememberQuotation(_ range: CMTimeRange) {
        guard listening, range.start.isNumeric, range.end.isNumeric, range.end > range.start,
              !quotedControls.contains(range) else { return }
        if quotedControls.count >= 8 { quotedControls.removeFirst() }
        quotedControls.append(range)
        // Record the quote immediately, even when an earlier dictation is
        // still waiting for a spelling check. Revisions cannot erase it.
        if let reading = Self.activity(in: range, samples: detectedSpeech),
           let pending = pendingStops[reading.phrase],
           Self.activity(in: pending.range.intersection(range), samples: detectedSpeech)?.phrase == reading.phrase {
            pendingStops.removeValue(forKey: reading.phrase)?.task.cancel()
        }
    }

    // Speech readers can switch apostrophe styles as a contraction grows.
    // Compare only the words. Quotation checks still use the original text.
    private static func prefixWords(_ text: String) -> String {
        ArrowLoop.speechWords(text).replacingOccurrences(of: "’", with: "'")
    }

    // Let two complete readings agree on the same rule or observed area even
    // with different phrasing. Growing partials still use the prefix path.
    private static func sameSteering(_ text: String, _ prior: String) -> Bool? {
        let local = text.contains("local") && prior.contains("local")
        let scoped = text.contains("observe") && prior.contains("observe")
        guard text != prior, local || scoped,
              let a = RapidRequest(text), let b = RapidRequest(prior) else { return nil }
        if scoped, a == b { return true }
        switch (a, b) {
        case (.localSteer, .localSteer): return a == b ? true : nil
        case let (.localSteer(_, rule, a), .steer(_, goal, b)), let (.steer(_, goal, b), .localSteer(_, rule, a)):
            // “local c…” can still grow into “local cycle”.
            return a == b && ("local " + rule.order.rawValue).hasPrefix(Local.steeringWords(goal)) ? nil : false
        default: return nil
        }
    }

    private func receive(_ text: String, final: Bool, range: CMTimeRange, wordsOnly: Bool) {
        let revision = revisedPace
        revisedPace = nil
        let quotedControl = !rapidCommands && Self.quotedInterruption(text)
        if quotedControl, final, !wordsOnly { rememberQuotation(range) }
        // A clipped final may be the tail of a sentence or quoted text.
        // Keep only interval evidence. Ignore silence shared between words.
        if listening, !rapidCommands {
            let clean = text.trim
            if let early = quietFinal, early.range.start < range.end, early.range.end > range.start,
               clean.contains(where: \.isLetter),
               clean.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:…")) != early.command {
                quietFinal = nil
            }
            if !clean.isEmpty, (final && !wordsOnly) || clean.contains(where: { $0.isWhitespace || "\"“”‘’'«»".contains($0) }),
               quotedControl || !Local.stop(clean, exact: true) || clean.requestClauses != clean {
                if quietConflicts.last != range { quietConflicts.append(range) }
                if quietConflicts.count > 8 { quietConflicts.removeFirst() }
            }
        }
        guard let activity = Self.activity(in: range, samples: detectedSpeech) else {
            // Only an exact primary final can interrupt with this evidence.
            // Never lower the gate for dictation, directions or microphone controls.
            guard listening, !rapidCommands, !quotedControl, !wordsOnly, final, range.start.isNumeric,
                  range.start >= .zero, range.end.isNumeric, range.end > range.start else { return }
            let command = text.trim.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:…"))
            guard command.first?.isLetter == true, command.last?.isLetter == true,
                  command.requestClauses == command, Local.stop(command, exact: true) else { return }
            guard !quotedControls.contains(where: { $0.start < range.end && $0.end > range.start }) else { return }
            if !deliverQuietStop(command, range: range), quietFinal == nil,
               freshStart.map({ range.start >= $0 }) ?? true,
               !quietConflicts.contains(where: { $0.start < range.end && $0.end > range.start }),
               !waitingReadings.contains(where: { $0.range.start < range.end && $0.range.end > range.start }) {
                quietFinal = (command, range, .now, generation)
            }
            return
        }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let plain = clean.lowercased().trimmingCharacters(
            in: .whitespacesAndNewlines.union(.punctuationCharacters))
        // Keep quote boundaries around a literal isolated word. Sentence
        // fragments use the existing cross-decoder quotation check below.
        // An apostrophe inside a valid unstripped request is a contraction.
        let literal = quotedControl || rapidCommands && !plain.isEmpty && clean.contains(where: Self.isSpeechQuote)
            && (plain.allSatisfy(\.isLetter) || Self.rapidGrammar.contains(plain) || Local.mute(plain)
                || RapidRequest(plain) != nil) && RapidRequest(clean) == nil
        let addressedControl = rapidCommands && !literal ? Self.addressedCorrection(clean).flatMap {
            Local.stop($0) || Local.mute($0, final: final) ? $0.lowercased() : nil
        } : nil
        let command = addressedControl ?? (literal ? clean.lowercased() : plain)
        let number = activity.phrase
        let isEmergency = !literal && Local.stop(command)
        if !quotedControl, isEmergency || Local.mute(command),
           quotedControls.contains(where: { quote in
               Self.activity(in: quote.intersection(range), samples: detectedSpeech)?.phrase == number
           }) { return }
        // A contradictory reading remains a veto even if a later callback
        // replaces its timestamp in the per-decoder history.
        if rapidCommands, number == phrase, let prefix = commandPrefix {
            // Readers can insert punctuation while retaining every word.
            let words = Self.prefixWords(command)
            let earlier = Self.prefixWords(prefix.text)
            // An incomplete quoted clause may lack a goal and therefore
            // fail RapidRequest before the reader drops the quote marks.
            let quoted = clean.first.map(Self.isSpeechQuote) == true || clean.last.map(Self.isSpeechQuote) == true
            if literal || quoted || isEmergency {
                commandPrefix = nil
            } else if let agrees = Self.sameSteering(command, prefix.text) {
                commandPrefix = agrees ? (command, final || prefix.final) : nil
            } else if (prefix.final && words != earlier)
                || (!words.hasPrefix(earlier) && (final || !earlier.hasPrefix(words))) {
                commandPrefix = nil
            } else if words.hasPrefix(earlier) { commandPrefix = (command, final || prefix.final) }
        }
        // The last voiced sample can belong to a new phrase even when the
        // transcript starts in discarded speech. A mixed span cannot revise
        // the new phrase's pending Stop or consume its final. Let an old
        // phrase still correct its own provisional Stop.
        if !isEmergency, number > committedPhrase, range.start.seconds <= discardedSample { return }
        // A decoder may include the first sample of the next word in a
        // result about the previous one. Never authorize a direction with
        // audio spanning two distinct commands. Stop retains priority.
        if rapidCommands, !isEmergency,
            let prior = detectedSpeech.last(where: { $0.phrase < number }),
            range.start.seconds <= prior.sample { return }
        let correction = rapidCommands && !literal && !isEmergency ? Self.addressedCorrection(clean) : nil
        let observed = StopReading(phrase: number, text: command, emergency: isEmergency, final: final, range: range,
                                   quotedTail: rapidCommands && !isEmergency ? StopReading.quotation(in: clean) : nil,
                                   correction: correction.map { Data($0.utf8) })
        if literal && number == phrase { longerReading = observed }
        // Decoder ranges can overlap in padding between commands under
        // one acoustic onset. Only shared speech can revise a pending Stop
        // or supply a competing reading of the same word.
        func sharesSpeech(_ earlier: CMTimeRange) -> Bool {
            let shared = earlier.intersection(range)
            return Self.activity(in: shared, samples: detectedSpeech)?.phrase == number
        }
        var correctedStop = false
        if let old = pendingStops[number], !command.isEmpty, !isEmergency {
            // A primary final can disprove a clipped suffix. An unconfirmed
            // prefix can also be withdrawn by a revised reading.
            let restored = !wordsOnly && final && old.clippedFrom?.agrees(with: observed, speech: detectedSpeech) == true
            let revised = !old.confirmed && sharesSpeech(old.range) && (old.wordsOnly == wordsOnly || command.hasPrefix(old.command))
            if restored || revised {
                correctedStop = revised && final && !wordsOnly && !old.wordsOnly
                pendingStops.removeValue(forKey: number)?.task.cancel()
                // A later direction may have closed while this interruption
                // held the keyboard. Keep all normal candidate checks.
                if final, old.range == range, number < phrase, confirmedDirection { deliverCandidate() }
            }
        }
        guard number > emergencyPhrase else { return }
        // A delayed second decoder must not turn the same completed
        // microphone request into a task interruption.
        if let through = pendingMute?.confirmed[number] {
            guard !wordsOnly, final else { return }
            if through.isNumeric {
                guard range.start >= through else { return }
                pendingMute?.confirmed[number] = range.end
                guard !clean.contains(where: Self.isSpeechQuote), Local.stop(command, exact: true) else { return }
            }
        }
        let pending = pendingStops[number]
        // A punctuation-only terminal result can confirm the last partial.
        // Give a more specific primary reading time to arrive first.
        let terminal = rapidCommands && final && command.isEmpty && onset == nil
            && pending.map { $0.wordsOnly == wordsOnly && sharesSpeech($0.range) } == true
        // Reject a clipped ending before it replaces the longer reading.
        // Otherwise a repeated callback can turn the same audio into Stop.
        let suffix = (isEmergency || terminal)
            && detectedSpeech.contains { $0.phrase == number && $0.sample < range.start.seconds }
        if number == phrase, let longerRange, pending == nil, suffix {
            guard !wordsOnly, (final && range.start >= longerRange.end) || followsConfirmedReading(range) else { return }
        }
        // A secondary decoder can finish by shortening a longer word to its
        // first syllable. Leave that reading open to a primary revision.
        func reading(_ secondary: Bool) -> StopReading? {
            guard let recent = stopReadings[secondary] else { return nil }
            return recent.last { $0.phrase == number && $0.range == range }
                ?? recent.last { $0.phrase == number && sharesSpeech($0.range) }
        }
        let other = reading(!wordsOnly)
        let previous = reading(wordsOnly)
        let shortened = wordsOnly && final && isEmergency && previous.map {
            !$0.emergency && $0.text.hasPrefix(command)
        } == true
        // The word decoder sometimes finalizes only part of a
        // longer reading. Require independent agreement on the *whole*
        // uninterrupted interval. Keep that evidence across duplicate finals.
        var clippedFrom = terminal ? pending?.clippedFrom : nil
        if rapidCommands, wordsOnly, isEmergency,
            pending == nil || pending?.clippedFrom != nil,
            let full = previous, full.containsClippedWord(command, in: range, speech: detectedSpeech)
        {
            // An older partial may have the exact timestamp while the
            // final primary trimmed silence. Use the latest shared reading.
            if let primary = stopReadings[false]?.last(where: { $0.phrase == number && sharesSpeech($0.range) }),
                primary.final, primary.agrees(with: full, speech: detectedSpeech) { return }
            clippedFrom = full
        } else if !command.isEmpty {
            var recent = stopReadings[wordsOnly] ?? []
            // A final supersedes provisional estimates with the same start,
            // even if the final ends sooner. Keep distinct later intervals.
            recent.removeAll { $0.range == range || (final && !$0.final && $0.range.start == range.start) }
            if recent.count == 4 { recent.removeFirst() }
            recent.append(observed)
            stopReadings[wordsOnly] = recent
        }
        if isEmergency || terminal {
            // In dictation the optional decoder may corroborate a Stop,
            // but must not issue new commands independently.
            if !rapidCommands && wordsOnly && pending == nil { return }
            // Primary finals always interrupt immediately, even after a typed
            // correction. Keep the primary wording if the scope differs.
            let keepPrimary = wordsOnly && pending?.wordsOnly == false
            let accepted = (terminal || keepPrimary) ? (pending?.command ?? command) : command
            if final && !terminal && (!wordsOnly || (keepPrimary && Local.mute(accepted))) {
                let fresh = !wordsOnly && waitingReadings.isEmpty && range.start.seconds > discardedSample
                    && (!deliveredThrough.isValid || range.start >= deliveredThrough)
                deliverStop(accepted, phrase: number, ordinaryFinal: fresh, primaryRange: wordsOnly ? nil : range)
                return
            }
            if let other, !other.emergency, other.text.hasPrefix(accepted),
                !final || terminal || shortened
            {
                return
            }
            // A secondary result can still be followed by a more specific
            // primary request. Preserve that scope during the same brief window.
            let matched = final || (onset == nil && other?.emergency == true)
            // An independent rapid-mode final waits only to preserve scope.
            // An unrelated primary revision must not revoke that confirmation.
            let confirmed = pending?.confirmed == true
                || (rapidCommands && wordsOnly && final && !terminal && !shortened)
            let interval = (terminal || keepPrimary) ? pending?.range ?? range : range
            allowRevision(
                accepted, phrase: number, range: interval, wordsOnly: wordsOnly && !keepPrimary,
                suffix: suffix, matched: matched, confirmed: confirmed)
            pendingStops[number]?.clippedFrom = clippedFrom
            return
        }
        if !rapidCommands {
            // Ordinary finals consume audio, not words. A late revision of an
            // already-dispatched interval cannot authorize a second action.
            // Adjacent intervals can repeat a command even under one onset.
            guard !deliveredThrough.isValid || range.start >= deliveredThrough else { return }
            // Consume a quoted primary final without handing its normalized
            // text to the task parser as a spoken interruption.
            if quotedControl {
                if final, !wordsOnly, number > committedPhrase { deliveredThrough = range.end }
                return
            }
            if wordsOnly {
                noteAppReading(clean, final: final, range: range, last: activity.sample)
                let tokens = clean.split(separator: " ").map {
                    String($0).lowercased().trimmingCharacters(in: .punctuationCharacters)
                }
                if tokens.first == "type", let span = speechSpan(range, through: activity.sample) {
                    alternate = (span, tokens)
                }
                if final { drainReadings() }
                return
            }
            if !final, clean.lowercased().hasPrefix("type "), let span = speechSpan(range, through: activity.sample) {
                if primaryHistory.first?.span.lowerBound != span.lowerBound { primaryHistory.removeAll() }
                if primaryHistory.count < 22 {
                    let tokens = clean.split(separator: " ").prefix(40).map { String($0).lowercased() }
                    primaryHistory.append((span, tokens))
                }
            }
            if number > committedPhrase {
                if Local.mute(command, final: final) {
                    deliverStop(command, phrase: number, primaryRange: final ? range : nil)
                    return
                }
                // A new clause can arrive before the Stop deadline. Do not
                // issue clicks, launches or edits while that decision is open.
                guard pendingMute == nil, pendingStops.isEmpty else { return }
                if final, !command.isEmpty { deliveredThrough = range.end }
                if final, range.start.seconds <= paceThrough,
                   case .pace? = Local.steering(clean, active: hasActiveWork()) { return }
                if final, appCommand(clean), secondReading?.span == speechSpan(range, through: activity.sample) {
                    alternative = secondReading?.text
                }
                defer { alternative = nil }
                onTranscript(final ? reconcile(clean, range: range, last: activity.sample) : clean, final)
            }
            return
        } else {
            guard number > committedPhrase, range.start.seconds > discardedSample else { return }
            // A primary final can request microphone disconnection in either
            // mode. Never treat a clipped suffix of dictation as that request.
            if final, !wordsOnly, !literal, Local.mute(command),
                !detectedSpeech.contains(where: {
                    $0.phrase == number && ($0.sample < range.start.seconds || $0.sample >= range.end.seconds)
                })
            {
                // Retire a competing interruption from the same audio.
                deliverStop(command, phrase: number, primaryRange: range)
                return
            }
            guard number == phrase, pendingMute == nil else { return }
            // A cropped primary final needs the same word covering its
            // onset, or an explicit revision of its own provisional Stop.
            // Overlap with an unrelated word cannot authorize a key press.
            if Self.rapidGrammar.contains(command),
               let first = detectedSpeech.first(where: { $0.phrase == number }),
               let last = detectedSpeech.last {
                let coversStart = first.sample >= range.start.seconds || (!wordsOnly && final &&
                    Local.directions.contains(command) && [previous, other].contains { reading in
                        guard let reading, reading.range.start.seconds <= first.sample,
                              sharesSpeech(reading.range) else { return false }
                        return reading.text == command || (correctedStop && reading.emergency)
                    })
                guard coversStart, last.sample < range.end.seconds else {
                    rapidCandidates[wordsOnly] = nil
                    directionFinals.remove(wordsOnly)
                    return
                }
            }
            func coversPhrase() -> Bool {
                detectedSpeech.allSatisfy {
                    $0.phrase != number || ($0.sample >= range.start.seconds && $0.sample < range.end.seconds)
                }
            }
            if let queued = pendingRequest, !command.isEmpty {
                // Matching words alone cannot extend a final through new
                // speech. Only a complete primary final can cover a new span.
                if taskRequest(clean) == queued,
                   wordsOnly || (coversPhrase() && (final || previous?.range == range)) { return }
                pendingRequest = nil
                rapidCandidates[false] = nil
                directionFinals.remove(false)
                longerReading = observed
            }
            // A secondary partial may extend the spelling of its final word
            // without adding speech. Retain the original pace reading only
            // across matching primary callbacks. Any other reading clears it.
            if wordsOnly, commandPrefix?.final == false, commandPrefix?.text == command,
               let prior = previous, !prior.final,
               prior.range == range, longerReading?.sameWords(as: prior) == true,
               case .pace? = RapidRequest(prior.text), command.hasPrefix(prior.text),
               command.count > prior.text.count, command.dropFirst(prior.text.count).allSatisfy(\.isLetter),
               !rejectedDirection, pendingStops.isEmpty, coversPhrase() {
                revisedPace = prior
            } else if !wordsOnly, revision?.agrees(with: observed, speech: detectedSpeech) == true,
                      case .pace? = RapidRequest(clean), !literal, pendingStops.isEmpty, coversPhrase() {
                revisedPace = observed
            }
            // Reconsider only a full primary pace final corroborated by an
            // identical secondary final. Never recover directions or keys.
            let corroborated = wordsOnly && final && !literal && revision?.final == true &&
                revision?.agrees(with: observed, speech: detectedSpeech) == true &&
                longerReading?.sameWords(as: observed) == true
            // Keep the complete primary request until its acoustic endpoint.
            // A secondary reading may be a shorter prefix or cropped suffix,
            // never an unrelated instruction or a different pace. An
            // explicit arrow list keeps the original onset focus and cannot
            // authorize a bare suffix or a conflicting sequence.
            if (!wordsOnly || corroborated), final, let request = taskRequest(clean),
               pendingStops.isEmpty, coversPhrase(),
               [corroborated ? nil : previous, other, longerReading].compactMap({ $0 }).allSatisfy({ reading in
                   guard !reading.emergency else { return false }
                   switch request {
                   case .correction(let bytes):
                       if reading.final { return reading.correction == bytes }
                       return ArrowLoop.speechWords(command).hasPrefix(ArrowLoop.speechWords(reading.text))
                   case .steer, .policySteer, .localSteer, .parallelSpeech:
                       return taskRequest(reading.text) == request ||
                           (!reading.final && ArrowLoop.speechWords(command).hasPrefix(ArrowLoop.speechWords(reading.text)))
                   default: break
                   }
                   if case .arrows = request {
                       return RapidRequest(reading.text) == request || (!reading.final && command.hasPrefix(reading.text))
                   }
                   if let prior = RapidRequest(reading.text) { return prior == request }
                   if !reading.final, commandPrefix?.text == command,
                      Self.prefixWords(command).hasPrefix(Self.prefixWords(reading.text)) { return true }
                   return (!reading.final && command.hasPrefix(reading.text)) ||
                       (reading.range.start > range.start && command.hasSuffix(" " + reading.text))
               }) {
                // A compound instruction can be much longer than either
                // reader’s latest evidence. Keep earlier contradictions binding.
                if case .pace = request, Local.steering(clean, active: false) == nil,
                   commandPrefix?.text != command { return }
                // Handing off to reviewed steering needs an uncontested
                // primary final. Drop any focus bound to a manual direction.
                switch request {
                case .steer, .policySteer, .localSteer, .parallelSpeech, .correction:
                    guard !wordsOnly, commandPrefix?.text == command else { return }
                default: break
                }
                switch request {
                case .arrows, .correction: clearCandidate(preserveFocus: true)
                default: clearCandidate()
                }
                pendingRequest = request
                rapidCandidates[false] = corroborated ? command : clean
                directionFinals.insert(false)
                deliverCandidate()
                return
            }

            if !command.isEmpty {
                directionFinals.remove(wordsOnly)
                // A decoder sometimes ends a full partial with only its initial.
                // Clear it and let a fresh whole-phrase pass decide. An initial
                // alone never authorizes a command or overrides a contrary word.
                let fragment = command.count == 1 && rapidCandidates[wordsOnly]?.hasPrefix(command) == true
                rapidCandidates[wordsOnly] = Self.rapidGrammar.contains(command) ? command : nil
                if final && !fragment && rapidCandidates[wordsOnly] == nil { rejectedDirection = true }
                let extended = command.contains(where: { $0.isWhitespace })
                    || Local.steering(clean, active: false) != nil
                    || Self.rapidGrammar.contains(where: { command.hasPrefix($0) })
                if extended && !Self.rapidGrammar.contains(where: { $0.hasPrefix(command) }) {
                    // Both finals can narrow an initially overlong partial.
                    if longerRange.map({ range.end > $0.end }) ?? true ||
                        (range.start == longerRange?.start && final && other?.final == true &&
                            other?.sameWords(as: observed) == true) {
                        longerReading = observed
                    }
                    // A separate instruction in the same onset cannot
                    // withdraw a Stop. Decoder padding may overlap in silence.
                    if let pending = pendingStops[number], pending.suffix, sharesSpeech(pending.range) {
                        pendingStops.removeValue(forKey: number)?.task.cancel()
                    }
                }
            }
            if final, rapidCandidates[wordsOnly] != nil {
                if !command.isEmpty { directionFinals.insert(wordsOnly) }
                // Reuse the existing endpoint so a conflicting primary
                // reading can veto a word-only direction. The next onset
                // may still flush the final. Stop and mute do not wait.
                if wordsOnly, retry != nil, !directionFinals.contains(false),
                    let candidate = rapidCandidates[true], Local.directions.contains(candidate) { return }
                deliverCandidate()
            }
        }
    }

    /// Invalidate older, still decoding audio without restarting capture or dropping the next phrase.
    func discardCurrentSpeech() {
        clearReadings()
        discardedAt = .now
        quietBursts.removeAll()
        quietEdge = nil
        quietFinal = nil
        quietConflicts.removeAll()
        freshStart = nil
        alternate = nil
        primaryHistory.removeAll()
        appPartial = nil
        secondReading = nil
        recentAudio.removeAll()
        clearCandidate()
        if listening {
            committedPhrase = max(committedPhrase, phrase)
            discardedSample = max(discardedSample, detectedSpeech.last?.sample ?? -.infinity)
        }
    }

    private func lostSecondary(_ id: UUID) {
        guard generation == id else { return }
        // The optional reader can end mid-word. Never act on its last
        // direction partial. Primary readings and pending Stops survive.
        wordResults = nil
        wordLocale = nil
        rapidCandidates[true] = nil
        directionFinals.remove(true)
        alternate = nil
        secondReading = nil
        recentAudio.removeAll()
        retryTask?.cancel()
        onStatus("Speech switched to dictation only.")
        drainReadings()
    }

    func start(file: URL? = nil) async throws {
        try Task.checkCancellation()
        stop()
        let id = generation
        onStatus("Preparing on-device speech…")
        do {
            let audioFile = try file.map { try AVAudioFile(forReading: $0) }
            if let audioFile, audioFile.length == 0 { throw VoiceError("The audio file is empty.") }
            // Neither live capture nor file replay may initiate an asset download.
            // Check the inventory before asking for microphone access.
            func isEnglishUS(_ locale: Locale) -> Bool {
                locale.identifier.replacingOccurrences(of: "_", with: "-").lowercased() == "en-us"
            }
            guard let locale = await DictationTranscriber.installedLocales.first(where: isEnglishUS) else {
                throw VoiceError(
                    "US English speech is unavailable. Set up English (US) Dictation in System Settings → Keyboard, then retry. Typing still works.")
            }
            try check(id)
            if audioFile == nil {
                let authorized = await AVCaptureDevice.requestAccess(for: .audio)
                guard authorized else {
                    throw VoiceError("Enable FRIDAY in System Settings → Privacy & Security → Microphone.")
                }
            }
            try check(id)
            let transcriber = DictationTranscriber(locale: locale, preset: .progressiveLongDictation)
            // Both decoders take the same real-time audio. Dictation handles
            // sentences. An installed SpeechTranscriber catches short words
            // that Dictation can miss. Switching modes keeps the stream open.
            var modules: [any SpeechModule] = [transcriber]
            var words: SpeechTranscriber?
            if SpeechTranscriber.isAvailable,
                let wordLocale = await SpeechTranscriber.installedLocales.first(where: isEnglishUS)
            {
                let candidate = SpeechTranscriber(locale: wordLocale, preset: .progressiveTranscription)
                if await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber, candidate])
                    != nil
                {
                    modules.append(candidate)
                    words = candidate
                }
            }
            guard let target = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else {
                throw VoiceError("No audio format is available for English transcription.")
            }
            try check(id)
            let analyzer = SpeechAnalyzer(
                modules: modules,
                options: .init(priority: .userInitiated, modelRetention: .lingering))
            self.analyzer = analyzer
            // In the restricted grammar these hints can turn similar sounds
            // into a control. Keep ordinary dictation context unchanged.
            let context = AnalysisContext()
            var hints = ["TextEdit", "Finder", "Preview", "FRIDAY", "Safari", "Calculator", "Command"]
            if !rapidCommands {
                hints.append(contentsOf: ["Stop", "Up", "Down", "Left", "Right", "Steer"])
            }
            hints.append(contentsOf: [
                "heading", "bullets", "numbered list", "bullet points",
                "draft", "title", "outline", "paragraph", "annotation",
            ])
            context.contextualStrings = [.general: hints]
            try await analyzer.setContext(context)
            try check(id)
            try await analyzer.prepareToAnalyze(in: target)
            try check(id)
            let (inputs, continuation) = AsyncStream<AnalyzerInput>.makeStream(
                bufferingPolicy: .bufferingOldest(20))
            stream = continuation
            try await analyzer.start(inputSequence: inputs)
            try check(id)

            if let words {
                wordLocale = words.selectedLocales.first { $0 == locale && transcriber.selectedLocales.contains($0) }
                wordResults = Task { [weak self] in
                    do {
                        for try await segment in words.results {
                            guard let self, self.generation == id else { return }
                            self.receive(
                                String(segment.text.characters), final: segment.isFinal,
                                range: segment.range, wordsOnly: true)
                        }
                        if file == nil { self?.lostSecondary(id) }
                    } catch {
                        self?.lostSecondary(id)
                    }
                }
            }
            results = Task { [weak self] in
                do {
                    for try await segment in transcriber.results {
                        guard let self, self.generation == id else { return }
                        self.primary(String(segment.text.characters), final: segment.isFinal, range: segment.range)
                    }
                    // Do not wait on a secondary decoder or flush a pending
                    // direction after losing the live command channel.
                    guard file != nil else {
                        self?.end(id, message: "Listening ended.")
                        return
                    }
                    if self?.generation == id { await self?.wordResults?.value }
                    while self?.generation == id, let pending = self?.readingTask { await pending.value }
                    // A natural end of input can precede the final quiet gap.
                    // Explicit cancellation already invalidated this generation.
                    if let self, self.generation == id {
                        self.onset = nil
                        if self.pendingMute != nil || !self.pendingStops.isEmpty {
                            self.resolveInterruption()
                        } else if self.rapidCommands && self.confirmedDirection {
                            self.deliverCandidate()
                        }
                    }
                    self?.end(id, message: "Audio replay complete.", completedReplay: true)
                } catch {
                    self?.end(id, message: error.localizedDescription)
                }
            }
            let meter: @Sendable (Double, CMTime, AnalyzerInput, ContinuousClock.Instant, Bool) -> Void = {
                [weak self] level, end, chunk, captured, timed in
                Task { @MainActor [weak self] in
                    if self?.generation == id { self?.sample(level, at: end, chunk: chunk, captured: captured, timed: timed) }
                }
            }
            if let audioFile {
                let input = try SpeechInput(
                    from: audioFile.processingFormat, to: target, input: continuation, prime: rapidCommands, report: meter)
                replay = Task.detached(priority: .userInitiated) { [weak self] in
                    do {
                        try await input.replay(audioFile)
                        try await self?.finishReplay(id, analyzer: analyzer)
                    } catch {
                        await self?.end(id, message: error.localizedDescription)
                    }
                }
            } else {
                let engine = AVAudioEngine()
                let node = engine.inputNode
                let source = node.outputFormat(forBus: 0)
                let input = try SpeechInput(from: source, to: target, input: continuation, prime: rapidCommands, report: meter)
                let tap = input.tap { [weak self] error in
                    Task { @MainActor [weak self] in self?.end(id, message: error.localizedDescription) }
                }
                let frames = AVAudioFrameCount(max(1, (source.sampleRate * 0.01).rounded()))
                node.installTap(onBus: 0, bufferSize: frames, format: nil, block: tap)
                self.engine = engine
                engine.prepare()
                try engine.start()
                observation = NotificationCenter.default.addObserver(
                    forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.end(id, message: "Audio device changed. Turn the microphone on again.")
                    }
                }
            }
            listening = true
            onStatus(file == nil ? "Listening" : "Listening to replay")
        } catch {
            guard id == generation else { throw CancellationError() }
            stop()
            throw error
        }
    }

    private func check(_ id: UUID) throws {
        try Task.checkCancellation()
        guard generation == id else { throw CancellationError() }
    }

    private func end(_ id: UUID, message: String, completedReplay: Bool = false) {
        guard generation == id else { return }
        let interrupted = listening && !completedReplay
        stop()
        onStatus(message)
        if interrupted { onUnexpectedEnd(message) }
    }

    func stop() {
        generation = UUID()  // Invalidate pending permission, model and transcript callbacks first.
        listening = false
        voiceTime = nil
        onset = nil
        quietBoundary = nil
        nextDisplay = 0
        background = 0.01
        detectedSpeech.removeAll()
        quietBursts.removeAll()
        quietEdge = nil
        quietFinal = nil
        quietConflicts.removeAll()
        quotedControls.removeAll()
        freshStart = nil
        phrase = 0
        committedPhrase = 0
        deliveredThrough = .invalid
        discardedAt = nil
        typedPaceAt = nil
        paceThrough = -.infinity
        clearCandidate()
        wordLocale = nil
        recentAudio.removeAll()
        emergencyPhrase = 0
        stopReadings.removeAll()
        discardedSample = -.infinity
        cancelPendingStops()
        clearReadings()
        appPartial = nil
        secondReading = nil
        alternative = nil
        alternate = nil
        primaryHistory.removeAll()
        if let observation { NotificationCenter.default.removeObserver(observation) }
        observation = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        replay?.cancel()
        replay = nil
        pendingBoundary?.cancel()
        pendingBoundary = nil
        endingReplay = false
        results?.cancel()
        results = nil
        wordResults?.cancel()
        wordResults = nil
        stream?.finish()
        stream = nil
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        analyzer = nil
        onLevel(0)
    }
}
