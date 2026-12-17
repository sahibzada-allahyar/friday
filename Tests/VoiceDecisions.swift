// Appended to Voice.swift in a temporary file by test-voice-decisions.sh.
// No transcriber, permission request, capture device or saved audio.
private enum Decoder { case primary, secondary }

private extension Voice {
    static func checkCaptureTime() async throws {
        final class Evidence: @unchecked Sendable {
            private let lock = NSLock()
            private var times = [ContinuousClock.Instant]()
            private var known = [Bool]()
            func mark(_ start: ContinuousClock.Instant, _ timed: Bool) {
                lock.withLock { times.append(start); known.append(timed) }
            }
            var timestamps: [Bool] { lock.withLock { known } }
            var values: [ContinuousClock.Instant] { lock.withLock { times } }
        }
        let observed = Evidence()
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let packet = try SpeechInput.silence(0.10, format: format)
        let (stream, sink) = AsyncStream<AnalyzerInput>.makeStream()
        let input = try SpeechInput(from: format, to: format, input: sink, prime: false) {
            _, _, _, start, timed in observed.mark(start, timed)
        }
        let tap = input.tap { _ in preconditionFailure("Synthetic input failed") }
        let old = mach_absolute_time() - AVAudioTime.hostTime(forSeconds: 0.5)
        let before = ContinuousClock.now
        tap(packet, AVAudioTime(hostTime: old))
        let crossing = Trial("Typed pace during a packet without host time")
        crossing.voice.noteTypedPace()
        tap(packet, AVAudioTime(sampleTime: 0, atRate: 16_000))
        let due = ContinuousClock.now - .milliseconds(40)
        try await input.feedFile(packet, due: due)
        sink.finish()
        var count = 0
        for await _ in stream { count += 1 }
        let stamps = observed.values
        precondition(count == 3 && stamps.count == 3)
        precondition(observed.timestamps == [true, false, true])
        precondition(stamps[0] < before - .milliseconds(450))
        precondition(stamps[1] <= due - .milliseconds(59))
        precondition(stamps[2] == due - .milliseconds(100))
        try crossing.speak(captured: stamps[1])
        crossing.read("go faster")
        crossing.close()
        crossing.expect([])
        crossing.voice.stop()
        for command in ["left", "stop"] {
            for stamp in stamps {
                let t = Trial("Takeover during queued input")
                t.voice.discardCurrentSpeech()
                try t.speak(captured: stamp)
                t.read(command)
                t.close()
                t.expect(command == "stop" ? ["stop"] : [])
            }
        }
    }

    static func checkTypedPace() throws {
        for rapid in [false, true] {
            for variant in ["late", "delayed packet", "fresh", "endpoint", "partial", "continuation", "restart",
                            "direction", "question", "stop", "held stop", "mute"] {
                let t = Trial("Pace precedence " + variant, rapid: rapid)
                let v = t.voice
                v.hasActiveWork = { true }
                let stamp = ContinuousClock.now
                let typedFirst = variant == "delayed packet" || variant == "fresh"
                if typedFirst { v.noteTypedPace() }
                try t.speak(captured: variant == "delayed packet" ? stamp : .now)
                if variant == "endpoint" && rapid { t.primary("go faster", t.range) }
                if variant == "partial" { t.primary("go fa", t.range, final: false) }
                if variant == "held stop" { t.primary("stop", t.range, final: false) }
                let hold = t.timer
                if variant != "endpoint" { t.close() }
                if !typedFirst { v.noteTypedPace() }
                if variant == "held stop" { t.check(hold != nil && hold == t.timer, "lost Stop deadline") }
                if variant == "restart" { t.restart(); try t.speak() }
                let text: String
                switch variant {
                case "continuation": text = "While you work, go faster"
                case "direction": text = "down"
                case "question": text = "Screen question which field is active"
                case "stop", "held stop": text = "stop"
                case "mute": text = "mute"
                default: text = "go faster"
                }
                if variant != "endpoint" || !rapid { t.primary(text, t.range) }
                t.close()
                let stale = ["late", "delayed packet", "endpoint", "partial", "continuation"].contains(variant)
                let earlier = !rapid && variant == "partial" ? ["partial go fa"] : []
                t.expect(stale ? earlier : [text])
                if stale {
                    try t.speak()
                    t.primary("go faster", t.range)
                    t.close()
                    t.expect(earlier + ["go faster"])
                }
                v.stop()
            }
        }
        // A large input packet can straddle the typed instruction. Use
        // measured leading silence only when the first voiced window is known.
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        for rapid in [false, true] {
            for onset in [0, 20, 40, 60, 70] {
                let t = Trial("Typed pace inside a large packet", rapid: rapid)
                t.restart()
                let v = t.voice
                v.noteTypedPace()
                let start = v.typedPaceAt! - .milliseconds(40)
                let packet = try SpeechInput.silence(0.1, format: format)
                for n in (onset * 16)..<1_440 { packet.floatChannelData![0][n] = 0.04 }
                v.sample(SpeechInput.level(packet, 0..<1_600), at: CMTime(value: 1_599, timescale: 16_000),
                         chunk: AnalyzerInput(buffer: packet), captured: start, timed: onset != 70)
                for ms: Int64 in [160, 290, 430, 520] { try t.sample(0.4, after: ms) }
                t.close()
                t.primary("go faster", CMTimeRange(start: .zero, duration: CMTime(value: 600, timescale: 1_000)))
                t.expect(onset == 60 ? ["go faster"] : [])
                v.stop()
            }
        }
        for timed in [false, true] {
            let t = Trial("Two ordinary clauses in one packet", rapid: false)
            let v = t.voice
            v.noteTypedPace()
            let packet = try SpeechInput.silence(0.1, format: format)
            for i in 0..<1_600 where i < 480 || i >= 960 { packet.floatChannelData![0][i] = 0.04 }
            v.sample(SpeechInput.level(packet, 0..<1_600), at: CMTime(value: 1_599, timescale: 16_000),
                     chunk: AnalyzerInput(buffer: packet), captured: v.typedPaceAt! - .milliseconds(40), timed: timed)
            let half = CMTime(value: 50, timescale: 1_000)
            t.primary("slow down", CMTimeRange(start: .zero, duration: half))
            t.primary("go faster", CMTimeRange(start: half, duration: half))
            t.expect(timed ? ["go faster"] : [])
            v.stop()
        }
        // Ordinary speech can deliver adjacent clauses under one meter onset.
        let t = Trial("Fresh pace under the same onset", rapid: false)
        try t.speak()
        t.voice.noteTypedPace()
        try t.sample(0.4, after: 350)
        let next = CMTimeRange(start: t.range.end, duration: CMTime(value: 100, timescale: 1_000))
        t.primary("slow down", t.range)
        t.primary("go faster", next)
        t.expect(["go faster"])
        t.voice.stop()
    }

    static func checkQuietInterruptions() throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let range = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 10))
        for control in ["stop", "pause", "cancel", "never mind", "please stop"] {
            for mode in ["primary", "secondary", "partial", "stale", "outside", "cancelled",
                         "silence", "transient", "rapid", "quoted", "longer", "type", "mute"] {
                let t = Trial("Quiet interruption " + mode, rapid: mode == "rapid")
                let v = t.voice
                let b = try SpeechInput.silence(0.1, format: format)
                let age = ContinuousClock.now
                v.discardCurrentSpeech()
                let duration = mode == "silence" ? 0 : mode == "transient" ? 160 : 640
                for n in 160..<(160 + duration) { b.floatChannelData![0][n] = n.isMultiple(of: 2) ? 0.004 : -0.004 }
                let level = SpeechInput.level(b, 0..<1600)
                t.check(level < 0.025, "invalid padded fixture")
                v.sample(level, at: CMTime(value: 1599, timescale: 16_000), chunk: AnalyzerInput(buffer: b),
                         captured: mode == "stale" ? age : .now)
                if mode == "cancelled" { v.discardCurrentSpeech() }
                let span = mode == "outside" ? CMTimeRange(start: range.end, duration: range.duration) : range
                let word = mode == "quoted" ? "“" + control + "”" : mode == "longer" ? control + " the video" :
                    mode == "type" ? "type hello" : mode == "mute" ? "mute" : control
                if mode == "secondary" { t.read(word, from: .secondary, in: span) }
                else { v.primary(word, final: mode != "partial", range: span) }
                if mode == "primary" { v.primary(word, final: true, range: span) }
                t.expect(mode == "primary" ? [control] : [])
            }
        }
        // A primary final can clip a quoted or negated command. Require
        // uncontested speech, not merely disjoint decoder padding.
        for mode in ["primary", "secondary", "queued", "negated", "partial", "delayed meter",
                     "separate", "padding", "trimmed", "old", "fresh", "restart"] {
            let t = Trial("Quiet overlap " + mode, rapid: false)
            let v = t.voice
            let b = try SpeechInput.silence(0.1, format: format)
            for n in 160..<800 { b.floatChannelData![0][n] = 0.004 }
            let level = SpeechInput.level(b, 0..<1600)
            func packet(_ start: Int64) {
                v.sample(level, at: CMTime(value: start + 1599, timescale: 16_000), chunk: AnalyzerInput(buffer: b))
            }
            func span(_ first: Int64, _ last: Int64) -> CMTimeRange {
                CMTimeRange(start: CMTime(value: first, timescale: 1000), end: CMTime(value: last, timescale: 1000))
            }
            packet(0)
            if mode == "old" || mode == "fresh" { v.discardCurrentSpeech() }
            if mode != "delayed meter" { packet(1600) }
            if mode == "queued" { v.wordResults = Task {} }
            let prior = span(0, mode == "separate" ? 100 : mode == "padding" ? 108 : 200)
            let sentence = mode == "negated" ? "do not stop" : "type “stop”"
            if mode == "secondary" { t.read(sentence, from: .secondary, in: prior) }
            else if !["old", "fresh", "trimmed", "restart"].contains(mode) {
                v.primary(sentence, final: mode != "partial", range: prior)
            }
            if mode == "delayed meter" { packet(1600) }
            if mode == "restart" { t.restart() }
            let start: Int64 = mode == "old" ? 0 : mode == "trimmed" ? 120 : 100
            v.primary("stop", final: true, range: span(start, 180))
            t.expect(["separate", "padding", "fresh", "trimmed"].contains(mode) ? ["stop"] : [])
            v.stop()
        }
    }

    static func checkQuotedOrdinaryControls() async throws {
        for (quoted, command) in [("“stop”", "stop"), ("'cancel'.", "cancel"),
                                  ("«stop listening»", "stop listening"), ("“stop working", "stop working")] {
            let t = Trial("A quoted ordinary control cannot interrupt work", rapid: false)
            t.voice.hasActiveWork = { true }
            var holds = 0
            t.voice.onPossibleStop = { holds += 1 }
            try t.speak()
            t.primary(quoted, t.range, final: false)
            t.primary(quoted, t.range)
            t.primary(command, t.range)
            t.close()
            t.expect([])
            t.check(holds == 0 && !t.voice.possibleStop && t.muteTimer == nil, "Quoted words held work")
            try t.speak()
            t.primary(command, t.range)
            t.close()
            await t.muteTimer?.value
            t.expect([command])
            t.voice.stop()
        }

        let correction = Trial("A quoted final withdraws an ordinary provisional Stop", rapid: false)
        try correction.speak()
        correction.primary("stop", correction.range, final: false)
        correction.check(correction.voice.possibleStop, "Missing provisional hold")
        correction.primary("“stop”", correction.range)
        correction.close()
        correction.check(!correction.voice.possibleStop, "Quoted final left work held")
        correction.expect([])
        correction.voice.stop()

        let revisions = Trial("Another revision cannot remove a confirmed quotation", rapid: false)
        try revisions.speak()
        revisions.primary("“stop”", revisions.range)
        revisions.primary("stopped", revisions.range, final: false)
        revisions.primary("stop", revisions.range)
        revisions.close()
        revisions.expect([])
        revisions.voice.stop()

        let modeChange = Trial("A confirmed quotation survives a directions-mode change", rapid: false)
        try modeChange.speak()
        modeChange.primary("“stop”", modeChange.range)
        modeChange.voice.rapidCommands = true
        modeChange.primary("stop", modeChange.range)
        modeChange.finishInput()
        modeChange.expect([])
        modeChange.close()
        try modeChange.speak()
        modeChange.primary("stop", modeChange.range)
        modeChange.expect(["stop"])
        modeChange.voice.stop()

        let laterArgument = Trial("A quote in a later argument cannot swallow a leading Stop", rapid: false)
        try laterArgument.speak()
        let instruction = "Stop, don’t type “red”"
        laterArgument.primary(instruction, laterArgument.range)
        laterArgument.close()
        laterArgument.expect([instruction.canonical])
        laterArgument.voice.stop()

        let secondary = Trial("A secondary quotation cannot override the primary interruption", rapid: false)
        try secondary.speak()
        secondary.primary("stop", secondary.range, final: false)
        secondary.read("“stop”", from: .secondary)
        secondary.primary("stop", secondary.range)
        secondary.finishInput()
        secondary.expect(["stop"])
        secondary.voice.stop()

        let queued = Trial("A quotation cannot overtake earlier dictation", rapid: false)
        queued.voice.wordResults = Task {}
        try queued.speak()
        queued.primary("type disposable text", queued.range)
        queued.check(!queued.voice.waitingReadings.isEmpty, "Missing queued dictation")
        queued.close()
        try queued.speak()
        queued.primary("“stop”", queued.range)
        queued.primary("stop", queued.range)
        await queued.voice.readingTask?.value
        queued.expect(["type disposable text"])
        queued.voice.stop()

        let dictation = Trial("A quoted word stays inside an explicit dictation", rapid: false)
        try dictation.speak()
        let phrase = "type the word “stop” in the heading"
        dictation.primary(phrase, dictation.range)
        dictation.close()
        dictation.expect([phrase])
        dictation.voice.stop()
    }

    // Moving a 20 ms burst across the packet boundary must not change
    // whether the same primary final can interrupt.
    static func checkQuietBoundary() throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let span = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 5))
        for mode in ["inside", "boundary", "gap", "missing", "typed", "restart", "negation", "quote",
                     "secondary", "partial", "direction", "stale", "late", "duplicate"] {
            let t = Trial("Quiet boundary " + mode, rapid: false)
            let v = t.voice
            let before = ContinuousClock.now
            v.discardCurrentSpeech()
            for packet in 0...1 {
                let b = try SpeechInput.silence(0.1, format: format)
                let ticks: Range<Int> = mode == "inside" ? 1_280..<1_600 : 1_440..<1_760
                for n in 0..<1_600 where ticks.contains(n + packet * 1_600) {
                    if packet == 1 && mode == "missing" { continue }
                    b.floatChannelData![0][n] = 0.004
                }
                let end = Int64(packet * 1_600 + 1_599 + (mode == "gap" ? packet : 0))
                v.sample(SpeechInput.level(b, 0..<1_600), at: CMTime(value: end, timescale: 16_000),
                         chunk: AnalyzerInput(buffer: b), captured: packet == 0 && mode == "stale" ? before : .now)
                if packet == 0 && mode == "typed" { v.discardCurrentSpeech() }
                if packet == 0 && mode == "restart" { t.restart() }
            }
            if mode == "negation" { t.read("do not stop", from: .secondary, in: span) }
            if mode == "quote" { t.read("type “stop”", final: false, in: span) }
            if mode == "late" { v.discardCurrentSpeech() }
            if mode == "secondary" { t.read("stop", from: .secondary, in: span) }
            else { v.primary(mode == "direction" ? "left" : "stop", final: mode != "partial", range: span) }
            if mode == "duplicate" { v.primary("stop", final: true, range: span) }
            t.expect(["inside", "boundary", "duplicate"].contains(mode) ? ["stop"] : [])
            v.stop()
        }
    }

    static func checkEarlyQuietFinal() throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        for mode in ["first", "boundary", "typed", "restart", "stale", "late", "future", "gap",
                     "quoted", "partial", "secondary", "negation", "earlier conflict", "queued", "newer",
                     "contradiction", "unseen tail", "future tail", "new phrase", "wrong packet", "loud", "direction", "empty", "mute", "duplicate"] {
            let t = Trial("Early quiet final " + mode, rapid: false)
            let v = t.voice
            let ticks: Int64 = mode == "first" ? 1 : mode == "unseen tail" ? 3 : 2
            let span = CMTimeRange(start: .zero, duration: CMTime(value: ticks, timescale: 10))
            let start = ContinuousClock.now - .milliseconds(mode == "first" ? 125 : 215)
            v.discardedAt = start - .milliseconds(50)
            func send(_ index: Int, stamp: ContinuousClock.Instant? = nil, level: Float = 0.004) throws {
                let b = try SpeechInput.silence(0.1, format: format)
                let voiced = mode == "first" ? 160..<480 : 1440..<1760
                for i in 0..<1600 where voiced.contains(i + index * 1600) { b.floatChannelData![0][i] = level }
                let end = Int64((index + 1) * 1600 - 1 + (mode == "gap" && index == 1 ? 1 : 0))
                v.sample(SpeechInput.level(b, 0..<1600), at: CMTime(value: end, timescale: 16_000),
                         chunk: AnalyzerInput(buffer: b), captured: stamp ?? (start + .milliseconds(index * 100)))
            }
            if mode != "first" { try send(0) }
            if mode == "earlier conflict" { t.read("type “stop”", from: .secondary, in: span) }
            let word = mode == "direction" ? "left" : mode == "mute" ? "mute" : mode == "quoted" ? "“stop”" : "stop"
            if mode == "secondary" { t.read(word, from: .secondary, in: span) }
            else { v.primary(word, final: mode != "partial", range: span) }
            t.expect([])
            if mode == "typed" { v.discardCurrentSpeech() }
            if mode == "restart" { t.restart() }
            if mode == "stale" { v.discardedAt = start + .milliseconds(110) }
            if mode == "negation" { t.read("do not stop", from: .secondary, in: span) }
            if mode == "contradiction" { t.read("stock", from: .secondary, in: span) }
            if mode == "newer" { v.primary("type “stop”", final: false, range: span) }
            if mode == "queued" { v.wordResults = Task {}; v.primary("type hello", final: true, range: span) }
            if mode == "new phrase" { v.rapidCommands = true; v.rapidCommands = false }
            if mode == "wrong packet" { try send(2) }
            let stamp: ContinuousClock.Instant? = mode == "late" ? start - .milliseconds(40)
                : mode == "future" ? .now : mode == "future tail" ? .now - .milliseconds(50) : nil
            let energy: Float = mode == "loud" ? 0.5 : mode == "empty" ? 0 : 0.004
            try send(mode == "first" ? 0 : 1, stamp: stamp, level: energy)
            if mode == "duplicate" { v.primary("stop", final: true, range: span) }
            t.expect(["first", "boundary", "duplicate"].contains(mode) ? ["stop"] : [])
            v.stop()
        }
    }

    static func checkPaddedPacket() throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let buffer = try SpeechInput.silence(0.10, format: format)
        // Speech occupies only 20–60 ms inside a single 100 ms tap.
        for index in 320..<960 { buffer.floatChannelData![0][index] = 0.05 }
        let packet = AnalyzerInput(buffer: buffer)
        let level = SpeechInput.level(buffer, 0..<1_600)
        func time(_ ms: Int64) -> CMTime { CMTime(value: ms, timescale: 1_000) }
        for word in ["left", "stop"] {
            for mode in ["full", "clipped start", "clipped end", "takeover"] {
                let t = Trial("Padded packet \(word), \(mode)")
                t.restart()
                let capture = ContinuousClock.now - .milliseconds(100)
                var focus: ContinuousClock.Instant?
                var span: Duration = .zero
                t.voice.onRapidOnset = { focus = $0; span = $1 }
                if mode == "takeover" { t.voice.discardCurrentSpeech() }
                t.voice.sample(level, at: CMTime(value: 1_599, timescale: 16_000), chunk: packet, captured: capture)
                if mode == "takeover" {
                    t.check(focus == nil, "stale packet acquired focus")
                } else {
                    t.check(focus == capture + .milliseconds(20) && span == .milliseconds(80), "wrong onset")
                }
                t.range = CMTimeRange(start: time(mode == "clipped start" ? 40 : 20),
                                      end: time(mode == "clipped end" ? 40 : 60))
                t.read(word)
                t.close()
                t.expect(word == "stop" || mode == "full" ? [word] : [])
            }
        }
    }

    static func checkBufferPressure() async throws {
        // Use real PCM conversion with one slot and no recognizer. Only
        // successfully delivered samples may reach the phrase detector.
        final class Meter: @unchecked Sendable {
            private let lock = NSLock()
            private var ends = [Int64]()
            func mark(_ time: CMTime) { lock.withLock { ends.append(time.value) } }
            var values: [Int64] { lock.withLock { ends } }
        }
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let audio = try SpeechInput.silence(0.01, format: format)
        do {
            let meter = Meter()
            let (stream, sink) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(1))
            let input = try SpeechInput(from: format, to: format, input: sink, prime: false) {
                _, end, _, _, _ in meter.mark(end)
            }
            let tap = input.tap { _ in meter.mark(.zero) }
            let time = AVAudioTime(sampleTime: 0, atRate: 16_000)
            tap(audio, time)
            tap(audio, time)
            var reader = stream.makeAsyncIterator()
            _ = await reader.next()
            // The consumer has space again but teardown is still pending.
            tap(audio, time)
            tap(audio, time)
            sink.finish()
            let extra = await reader.next()
            precondition(meter.values == [159, 0] && extra == nil)
        }
        for mode in ["microphone", "file", "cancel", "late", "terminated"] {
            let meter = Meter()
            let (stream, sink) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(1))
            let input = try SpeechInput(from: format, to: format, input: sink, prime: false) {
                _, end, _, _, _ in meter.mark(end)
            }
            try input.push(audio)
            var reader = stream.makeAsyncIterator()
            precondition(meter.values == [159])
            if mode == "microphone" {
                do {
                    try input.push(audio)
                    preconditionFailure("a full live buffer must stop delivery")
                } catch is VoiceError {}
            } else {
                let due = ContinuousClock.now - .milliseconds(mode == "late" ? 201 : 0)
                let send = Task { try await input.feedFile(audio, due: due) }
                try await Task.sleep(for: .milliseconds(12))
                if mode == "cancel" { send.cancel() }
                if mode == "terminated" { sink.finish() }
                if mode == "file" { _ = await reader.next() }
                do {
                    try await send.value
                    precondition(mode == "file")
                } catch is CancellationError {
                    precondition(mode == "cancel" || mode == "terminated")
                } catch is VoiceError {
                    precondition(mode == "late")
                }
            }
            precondition(meter.values == (mode == "file" ? [159, 319] : [159]))
            sink.finish()
            let last = await reader.next()
            let extra = await reader.next()
            precondition(last != nil && extra == nil)
        }
    }

    static func checkQueuedReadings() async throws {
        for text in ["Open Atlas", "type alpha"] {
            for event in ["final", "partial", "playback", "takeover", "restart", "ordinary", "loss", "full"] {
                let t = Trial("waiting for another reading: \(text), \(event)", rapid: false)
                let v = t.voice
                try t.speak()
                v.wordResults = Task {} // No recognizer. Simulate an unanswered alternate reading.
                v.primary(text, final: true, range: t.range)
                let wait = v.readingTask
                t.check(wait != nil, "the first final must wait for clarification")
                t.close()
                try t.speak()
                v.primary("another", final: false, range: t.range)
                t.expect([])
                switch event {
                case "final":
                    v.primary("Stop!", final: true, range: t.range)
                    t.expect(["stop"]) // Synchronous, before either pending reading can dispatch.
                case "partial":
                    v.primary("Stop", final: false, range: t.range)
                    t.check(v.possibleStop, "a provisional Stop held up behind an earlier final")
                    v.primary("stopwatch", final: true, range: t.range)
                    t.check(!v.possibleStop, "the revision did not lift the hold")
                case "playback":
                    var restricted = false
                    v.onTranscript = { [weak v] _, _ in restricted = v?.interruptionOnly == true }
                    v.primary("pause music", final: true, range: t.range)
                    t.check(restricted, "a pending command must not turn Pause into playback")
                case "takeover": v.discardCurrentSpeech()
                case "restart": t.restart()
                case "loss": v.lostSecondary(v.generation)
                case "full":
                    for _ in 0..<19 { v.primary("word", final: false, range: t.range) }
                    t.check(!v.listening, "a full queue must fail closed")
                default: break
                }
                await wait?.value
                switch event {
                case "final": t.expect(["stop"])
                case "partial": t.expect(["stopwatch"])
                case "ordinary", "loss": t.expect([text, "partial another"])
                default: t.expect([])
                }
                t.check(v.waitingReadings.isEmpty && v.readingTask == nil, "readings left in queue")
                v.stop()
            }
        }
        for order in ["before", "during", "unrelated", "partial", "no alternate"] {
            let t = Trial("matching app final: \(order)", rapid: false)
            let v = t.voice
            v.wordResults = Task {}
            try t.speak()
            if order == "before" { t.read("Open Delta", from: .secondary) }
            v.primary("Open Atlas", final: true, range: t.range)
            if order != "before" { t.expect([]) }
            if order == "unrelated" {
                let old = t.range
                t.close()
                try t.speak()
                t.read("Open Delta", from: .secondary)
                t.expect([])
                t.read("Open Cedar", from: .secondary, in: old)
            } else if order != "before" {
                if order == "partial" {
                    t.read("Open Delta", from: .secondary, final: false)
                    t.expect([])
                }
                t.read(order == "no alternate" ? "unclear" : "Open Delta", from: .secondary)
            }
            t.expect(["Open Atlas"])
            let choice = order == "unrelated" ? "Open Cedar" : "Open Delta"
            t.check(t.choices == (order == "no alternate" ? [] : [choice]), "wrong alternate reading")
            t.check(v.readingTask == nil, "matching final did not end the wait")
            v.stop()
        }

        let t = Trial("two pending commands with different deadlines", rapid: false)
        let v = t.voice
        v.wordResults = Task {}
        try t.speak()
        let old = t.range
        v.primary("Open Atlas", final: true, range: old)
        let first = v.readingTask
        t.close()
        try t.speak()
        v.primary("type beta", final: true, range: t.range)
        t.expect([])
        t.read("Open Delta", from: .secondary, in: old)
        t.expect(["Open Atlas"])
        t.check(first?.isCancelled == true && v.readingTask != nil, "new command lost its deadline")
        await first?.value
        await v.readingTask?.value
        t.expect(["Open Atlas", "type beta"])
        v.stop()
    }

    static func checkListenerEnd() {
        let voice = Voice()
        var lost = [String]()
        voice.onUnexpectedEnd = { lost.append($0) }
        voice.listening = true
        let old = voice.generation
        voice.stop()
        voice.listening = true
        voice.end(old, message: "Late device notification")
        precondition(voice.listening && lost.isEmpty)
        voice.end(voice.generation, message: "Done", completedReplay: true)
        precondition(!voice.listening && lost.isEmpty)
        voice.listening = true
        let current = voice.generation
        voice.end(current, message: "Input lost")
        voice.end(current, message: "Duplicate")
        precondition(!voice.listening && lost == ["Input lost"])
    }

    static func checkSecondaryLoss() async throws {
        for primary in [true, false] {
            for final in [true, false] {
                let t = Trial("Optional reader ended before phrase closed")
                try t.speak()
                if primary { t.read("left", final: false) }
                t.read("left", from: .secondary, final: final)
                t.voice.lostSecondary(t.voice.generation)
                t.close()
                t.expect(primary ? ["left"] : [])
                t.check(t.voice.listening && !t.voice.confirmedDirection, "stale confirmation")
            }
        }
        let t = Trial("Preserve interruption on optional reader loss")
        try t.speak()
        t.read("stop", from: .secondary)
        t.voice.lostSecondary(t.voice.generation)
        await t.timer?.value
        t.expect(["stop"])
    }

    @MainActor final class Trial {
        static var scenarios = 0
        static var assertions = 0
        let voice = Voice()
        private(set) var choices = [String]()
        private var heard = [String]()
        var range = CMTimeRange.zero
        private let name: String

        init(_ name: String, rapid: Bool = true) {
            Self.scenarios += 1
            self.name = name + (rapid ? " (rapid)" : " (ordinary)")
            voice.rapidCommands = rapid
            voice.listening = true
            voice.onTranscript = { [weak self] text, final in
                if let reading = self?.voice.alternative { self?.choices.append(reading) }
                self?.heard.append(final ? text : "partial \(text)")
            }
        }

        func restart() {
            voice.stop()
            voice.listening = true
        }

        func check(_ pass: Bool, _ detail: String, line: Int = #line) {
            guard pass else {
                print("FAIL \(name) at line \(line) — \(detail). Heard \(heard)")
                exit(1)
            }
            Self.assertions += 1
        }

        func expect(_ output: [String], line: Int = #line) {
            check(heard == output, "expected \(output)", line: line)
        }

        // Supply the same sample timestamps and energy a meter callback would.
        func speak(captured: ContinuousClock.Instant = .now, spacingMS: Int64 = 1_000) throws {
            precondition(voice.analyzer == nil && voice.wordLocale == nil, "unexpected recognizer")
            let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                       channels: 1, interleaved: false)!
            let chunk = try AnalyzerInput(buffer: SpeechInput.silence(0.01, format: format))
            let start = 1_000 + Int64(voice.phrase) * spacingMS
            func time(_ ms: Int64) -> CMTime { CMTime(value: start + ms, timescale: 1_000) }
            range = CMTimeRange(start: time(0), end: time(300))
            for ms: Int64 in [10, 120, 230] {
                voice.sample(0.4, at: time(ms), chunk: chunk, captured: captured)
            }
        }

        // Leave the quiet-tail retry outstanding as the next word starts.
        func nextBeforeRetry(endpoint: Bool = true) throws {
            if endpoint { voice.retry = (range.start.seconds, voice.voiceTime! + 0.18) }
            voice.onset = nil
            voice.voiceTime = nil
            try speak(spacingMS: 350) // 130 ms after the last voiced sample
        }

        // Inject an endpoint without a SpeechAnalyzer, then run the actual
        // quiet-tail decision. With no word locale it cannot start a retry.
        func close() {
            voice.onset = nil
            voice.voiceTime = nil
            voice.reconsider(from: range.start.seconds)
        }

        func read(_ text: String, from decoder: Decoder = .primary, final: Bool = true,
                  in span: CMTimeRange? = nil) {
            voice.receive(text, final: final, range: span ?? range, wordsOnly: decoder == .secondary)
        }

        func quietTail() {
            voice.retry = (range.start.seconds, voice.voiceTime! + 0.18)
            voice.onset = nil
            voice.voiceTime = nil
        }

        func silence(after milliseconds: Int64) throws {
            try sample(0, after: milliseconds)
        }

        func sample(_ level: Double, after milliseconds: Int64) throws {
            let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                       channels: 1, interleaved: false)!
            let input = try AnalyzerInput(buffer: SpeechInput.silence(0.01, format: format))
            voice.sample(level, at: range.start + CMTime(value: milliseconds, timescale: 1_000), chunk: input)
        }

        func confirm(_ retry: String) { voice.deliverCandidate(retry) }
        func reverseSamples() { voice.detectedSpeech.reverse() }
        func singleFinal(_ pieces: [String]) -> String? {
            var result = Voice.RetryFinal()
            for piece in pieces { result.append(piece) }
            return result.single
        }
        var readersActive: Bool { voice.activePair }
        var canCheckStop: Bool { voice.unresolvedWord != nil }
        var permitsSoloStop: Bool { voice.supportsRetryStop("stop") }
        func stopVote(_ top: String, _ alternatives: [String], _ confirmation: String) -> String? {
            Voice.interruption(top, alternatives: alternatives, independent: confirmation)
        }
        var appPending: Bool { voice.appPartial != nil }
        var timer: Task<Void, Never>? { voice.pendingStops[voice.phrase]?.task }
        var muteTimer: Task<Void, Never>? { voice.pendingMute?.task }
        func finishInput() { voice.resolveInterruption() }
        func primary(_ text: String, _ span: CMTimeRange, final: Bool = true) {
            if voice.listening { voice.primary(text, final: final, range: span) }
        }
        func waitForTranscript() async {
            let limit = ContinuousClock.now.advanced(by: .seconds(1))
            while heard.isEmpty && ContinuousClock.now < limit { await Task.yield() }
        }
        var timers: [Task<Void, Never>] { voice.pendingStops.values.map(\.task) }
    }
}

private extension Voice {
    static func checkQueuedWorkControls() async throws {
        for early in ["Open Atlas", "type a short note"] {
            for (next, control) in [("While you work, stop now.", WorkControl.stop),
                                    ("Keep working and stop listening.", WorkControl.mute)] {
                for variant in ["new", "adjacent", "prefix", "overlap", "contradiction", "tentative",
                                "idle", "takeover", "restart", "mixed", "negative", "mute then stop",
                                "new onset", "other final", "crop start", "crop end", "quoted", "negated"] {
                    let t = Trial("Queued continuation: " + variant, rapid: false)
                    let v = t.voice
                    v.hasActiveWork = { variant != "idle" }
                    v.workControl = { $0 == next ? control : nil }
                    v.wordResults = Task {}
                    try t.speak()
                    let first = t.range, middle = first.start + CMTime(value: 130, timescale: 1_000)
                    let prior = variant == "adjacent" ? CMTimeRange(start: first.start, end: middle) : first
                    v.primary(early, final: true, range: prior)
                    t.check(v.waitingReadings.count == 1, "missing pending spelling wait")
                    if variant != "adjacent" { t.close(); try t.speak() }
                    var span = t.range
                    let cut = span.start + CMTime(value: 130, timescale: 1_000)
                    if variant == "new onset" { t.close(); try t.speak() }
                    if variant == "other final" { t.primary("Other instruction", span); t.close(); try t.speak(); span = t.range }
                    if variant == "crop end" { span = CMTimeRange(start: span.start, end: cut) }
                    if ["crop start", "quoted", "negated"].contains(variant) {
                        if variant != "crop start" {
                            let old = CMTimeRange(start: span.start, end: cut)
                            t.primary(variant == "quoted" ? "“" : "Do not", old, final: false)
                        }
                        span = CMTimeRange(start: cut, end: span.end)
                    }
                    if variant == "adjacent" { span = CMTimeRange(start: middle, end: first.end) }
                    if variant == "overlap" { span = first }
                    if variant == "mixed" { span = CMTimeRange(start: first.start, end: span.end) }
                    if variant == "takeover" { v.discardCurrentSpeech() }
                    if variant == "restart" { t.restart() }
                    if variant == "prefix" || variant == "contradiction" {
                        t.primary(variant == "prefix" ? String(next.prefix(6)) : "Do not", span, final: false)
                    }
                    let wait = v.readingTask
                    t.primary(variant == "negative" ? "While you work, do not stop." : next, span, final: variant != "tentative")
                    if ["new", "adjacent", "prefix", "mute then stop"].contains(variant) {
                        t.check(v.waitingReadings.isEmpty && v.readingTask == nil, "kept an older action")
                        let late = variant == "mute then stop" && control == .mute
                        if late { t.primary("stop", first) }
                        if control == .stop || late { t.expect(["stop"]) }
                        t.finishInput()
                        await wait?.value
                        t.expect([late ? "stop" : control.rawValue])
                    } else {
                        t.expect([])
                        t.check(v.pendingMute == nil && !v.possibleStop, "uncertain control was promoted")
                    }
                    v.stop()
                }
            }
        }
    }
}

@main @MainActor private struct VoiceDecisions {
    typealias Trial = Voice.Trial

    static func emergency(rapid: Bool) async throws {
        for phrase in ["could you please stop", "actually, pause", "would you stop listening"] {
            let addressed = Trial("addressed interruption", rapid: rapid)
            var releases = 0
            addressed.voice.onPossibleStop = { releases += 1 }
            try addressed.speak()
            addressed.read(phrase, final: false)
            addressed.check(addressed.timer != nil, "must arm the local interruption timer")
            addressed.check(addressed.voice.possibleStop == !Local.mute(phrase), "hold only for a task interruption")
            addressed.check(releases == (Local.mute(phrase) ? 0 : 1), "release held input immediately, except for mute")
            addressed.read(phrase, final: false)
            addressed.check(releases == (Local.mute(phrase) ? 0 : 1), "duplicate release for repeated partial")
            addressed.read(phrase)
            addressed.check(!addressed.voice.possibleStop, "hold retained after final")
            addressed.expect([phrase])
            addressed.check(addressed.timer == nil, "confirmed stop must cancel the timer")
        }

        let indirect = Trial("completion changes intent", rapid: rapid)
        try indirect.speak()
        indirect.read("could you pause", final: false)
        indirect.check(indirect.timer != nil, "emergency partial")
        indirect.check(indirect.voice.possibleStop, "partial ambiguity should hold the next key")
        indirect.read("could you pause the video", final: false)
        indirect.check(!indirect.voice.possibleStop, "unrelated longer request should release keyboard")
        indirect.check(indirect.timer == nil, "cancel the provisional stop for a longer request")

        let confirmed = Trial("primary final before endpoint", rapid: rapid)
        try confirmed.speak()
        confirmed.read("takeoff, please stop now")
        confirmed.expect(["takeoff, please stop now"])
        confirmed.check(confirmed.timer == nil, "final must be synchronous")

        for first in [Decoder.primary, .secondary] {
            let second: Decoder = first == .primary ? .secondary : .primary
            let t = Trial("corroboration, \(first) first", rapid: rapid)
            try t.speak()
            t.read("stop", from: first, final: false)
            t.expect([])
            let pending = t.timer
            t.read("Stop!", from: second)
            if second == .secondary {
                t.expect([])
                await t.timer?.value
            }
            t.expect(["stop"])
            t.read("Stop!", from: first)
            t.read("Stop!", from: second)
            await pending?.value
            t.expect(["stop"])

            let extended = Trial("longer opposite reading, \(first) first", rapid: rapid)
            try extended.speak()
            func send(_ d: Decoder) {
                extended.read(d == .primary ? "stop" : "stopwatch", from: d, final: d == .secondary)
            }
            send(first)
            let prior = extended.timer
            send(second)
            await prior?.value
            extended.check(extended.timer == nil, "compound must veto either provisional order")
            extended.expect([])
            extended.read("Stop!")
            extended.expect(["stop"])
        }

        let revision = Trial("same decoder revision", rapid: rapid)
        try revision.speak()
        revision.read("cancel", final: false)
        revision.check(revision.voice.possibleStop, "short cancel")
        let cancelled = revision.timer
        revision.read("cancellation")
        await cancelled?.value
        revision.check(!revision.voice.possibleStop, "corrected reading retained keyboard hold")
        revision.expect(rapid ? [] : ["cancellation"])

        // Await the actual timer. No arbitrary sleep or upper bound on scheduler latency.
        let fallback = Trial("single reading preserves latest wording", rapid: rapid)
        try fallback.speak()
        let began = ContinuousClock.now
        fallback.read("stop", final: false)
        let timer = fallback.timer
        fallback.read("stop listening", final: false)
        fallback.check(timer != nil && timer == fallback.timer, "revision restarted the deadline")
        fallback.expect([])
        await timer?.value
        fallback.check(began.duration(to: .now) >= .milliseconds(rapid ? 100 : 250), "early fallback")
        fallback.expect(["stop listening"])

        if !rapid {
            let secondary = Trial("secondary alone cannot interrupt dictation", rapid: false)
            try secondary.speak()
            secondary.read("stop", from: .secondary)
            secondary.check(secondary.timer == nil, "unconfirmed secondary timer")
            secondary.expect([])
        }

        let scope = Trial("secondary confirmation preserves primary scope", rapid: rapid)
        try scope.speak()
        scope.read("stop", final: false)
        scope.read("stop listening", final: false)
        scope.read("stop", from: .secondary)
        scope.expect(["stop listening"])

        if rapid {
            let direct = Trial("full microphone request in directions mode")
            try direct.speak()
            direct.read("could you", final: false)
            direct.read("could you hang up")
            direct.close()
            direct.expect(["could you hang up"])

            let clipped = Trial("a microphone request must be complete")
            try clipped.speak()
            clipped.read("could you write", final: false)
            let tail = CMTimeRange(start: clipped.range.start + CMTime(value: 100, timescale: 1_000),
                                   end: clipped.range.end)
            clipped.read("could you hang up", in: tail)
            clipped.close()
            clipped.expect([])
        }
    }

    static func revisionWindow(rapid: Bool) async throws {
        for first in [Decoder.primary, .secondary] {
            let second: Decoder = first == .primary ? .secondary : .primary
            for ended in [false, true] {
                let t = Trial("same provisional prefix, revised by \(second), closed \(ended)", rapid: rapid)
                try t.speak()
                if ended { t.close() }
                t.read("cancel", from: first, final: false)
                t.read("cancel", from: second, final: false)
                t.expect([])
                let timer = t.timer
                t.check(timer != nil, "provisional agreement needs a deadline")
                t.read("cancellation", from: second, final: false)
                await timer?.value
                let partial = !rapid && second == .primary ? ["partial cancellation"] : []
                t.expect(partial)
                t.check(t.timer == nil, "compound did not retire the pending prefix")
                t.read("Cancel!")
                t.expect(partial + ["cancel"])
            }
        }

        if rapid {
            for first in [Decoder.primary, .secondary] {
                let t = Trial("complete secondary Stop, \(first) first")
                try t.speak()
                t.close()
                func send(_ d: Decoder) {
                    t.read(d == .primary ? "stopped" : "stop", from: d)
                }
                send(first)
                send(first == .primary ? .secondary : .primary)
                await t.timer?.value
                t.expect(["stop"])

                let mute = Trial("complete microphone request, \(first) first")
                try mute.speak()
                mute.close()
                func command(_ d: Decoder) {
                    mute.read(d == .primary ? "hang up" : "stop", from: d)
                }
                command(first)
                command(first == .primary ? .secondary : .primary)
                await mute.timer?.value
                mute.expect(["hang up"])
            }
        }

        let paired = Trial("corroborated partials after the endpoint", rapid: rapid)
        try paired.speak()
        paired.close()
        paired.read("stop", final: false)
        let single = paired.timer
        paired.read("stop", from: .secondary, final: false)
        paired.check(single?.isCancelled == true && paired.timer != nil, "shorter agreement deadline")
        paired.expect([])
        await paired.timer?.value
        paired.expect(["stop"])

        let scope = Trial("updated primary scope after provisional agreement", rapid: rapid)
        try scope.speak()
        scope.close()
        scope.read("stop", final: false)
        scope.read("stop", from: .secondary, final: false)
        scope.read("stop listening", final: false)
        scope.read("stop", from: .secondary)
        scope.expect(["stop listening"])
        scope.check(scope.timer == nil, "final should cancel all deadlines")

        for secondary in ["stop", "stop listening"] {
            let scope = Trial("primary scope follows secondary final", rapid: rapid)
            try scope.speak()
            scope.read("stop", final: false)
            scope.read(secondary, from: .secondary)
            scope.expect([])
            scope.read("stop listening")
            scope.expect(["stop listening"])
        }

        if rapid {
            for primaryFirst in [false, true] {
                let t = Trial("secondary final shortens a longer reading, primary first \(primaryFirst)")
                try t.speak()
                t.close()
                t.read("pause", final: false)
                t.read("pause", from: .secondary, final: false)
                t.read("pauses", from: .secondary, final: false)
                if primaryFirst { t.read("pauses") }
                t.read(". Pause.", from: .secondary)
                let timer = t.timer
                if !primaryFirst { t.read("pauses") }
                await timer?.value
                t.expect([])
                t.read("Pause!")
                t.expect(["pause"])
            }

            let solo = Trial("sole secondary confirmation")
            try solo.speak()
            solo.close()
            solo.read("stopped", from: .secondary, final: false)
            solo.read("stop", from: .secondary)
            await solo.timer?.value
            solo.expect(["stop"])

            let period = Trial("punctuation confirms a completed interruption")
            try period.speak()
            period.close()
            period.read("halt", from: .secondary, final: false)
            let slow = period.timer
            period.read(".", from: .secondary)
            period.expect([])
            period.check(slow?.isCancelled == true && period.timer != nil, "terminal accelerates the deadline")
            await period.timer?.value
            period.expect(["halt"])

            let mute = Trial("late primary refines scope after punctuation")
            try mute.speak()
            mute.close()
            mute.read("stop", from: .secondary, final: false)
            mute.read(".", from: .secondary)
            let early = mute.timer
            mute.read("stop listening")
            await early?.value
            mute.expect(["stop listening"])
        }
    }

    static func cancellation(rapid: Bool) async throws {
        let restart = Trial("previous generation cannot consume new timer", rapid: rapid)
        try restart.speak()
        restart.read("cancel", final: false)
        let stale = restart.timer
        restart.restart()
        try restart.speak()
        restart.read("stop", final: false)
        let current = restart.timer
        restart.check(stale?.isCancelled == true && current != nil && restart.timer == current, "stale timer")
        restart.expect([])
        restart.read("stop")
        await stale?.value
        await current?.value
        restart.expect(["stop"])

        let newer = Trial("newer final supersedes older provisional", rapid: rapid)
        try newer.speak()
        let earlier = newer.range
        newer.read("cancel", final: false)
        let pending = newer.timer
        newer.close()
        try newer.speak()
        newer.read("please stop")
        newer.read("cancel", in: earlier)
        await pending?.value
        newer.expect(["please stop"])

        let overlap = Trial("late correction must not consume the next timer", rapid: rapid)
        try overlap.speak()
        let previous = overlap.range
        overlap.read("stop", final: false)
        let expired = overlap.timer
        overlap.close()
        try overlap.speak()
        overlap.read("cancel", final: false)
        let active = overlap.timer
        overlap.read("stopped", from: .secondary, final: false, in: previous)
        overlap.check(expired?.isCancelled == true && active != nil && active == overlap.timer, "wrong timer")
        overlap.read("cancel")
        await expired?.value
        overlap.expect(["cancel"])

        let steer = Trial("explicit interruption survives mode change", rapid: rapid)
        try steer.speak()
        steer.read("stop", final: false)
        steer.voice.rapidCommands.toggle()
        steer.read("stop")
        steer.expect(["stop"])
    }

    // Preserve the order within each decoder. Interleave the two streams
    // every possible way and move the acoustic endpoint through each order.
    static func interleavings(rapid: Bool) throws {
        typealias Reading = (String, Bool)
        struct Update { let words: String; let final: Bool; let from: Decoder }
        func orders(_ a: [Update], _ b: [Update]) -> [[Update]] {
            guard let first = a.first else { return [b] }
            guard let second = b.first else { return [a] }
            return orders(Array(a.dropFirst()), b).map { [first] + $0 }
                + orders(a, Array(b.dropFirst())).map { [second] + $0 }
        }
        let halt: [Reading] = [("stop", false), ("stop", true)]
        let mute: [Reading] = [("stop", false), ("stop listening", true)]
        let longer: [Reading] = [("pause", false), ("pauses", true)]
        let tests: [([Reading], [Reading], [String])] = [
            (halt, halt, ["stop"]),
            (halt, [("stop", false), ("stops", true)], ["stop"]),
            ([("stop", false), ("stop listening", false), ("stop listening", true)], halt, ["mute"]),
            (mute, [("stop", false), (".", true)], ["mute"]),
            (mute, mute, ["mute"]),
            (longer, [("pause", false), ("pauses", false), (".", true)], []),
            (longer, [("pause", false), ("pauses", false), (". pause.", true)], []),
            ([("please cancel", false), ("please cancel", true)], [("please", false), ("please cancel", true)], ["stop"]),
        ]
        for (a, b, expected) in tests {
            let primary = a.map { Update(words: $0.0, final: $0.1, from: .primary) }
            let secondary = b.map { Update(words: $0.0, final: $0.1, from: .secondary) }
            for script in orders(primary, secondary) {
                for endpoint in 0...script.count {
                    let t = Trial("decoder order \(script), endpoint \(endpoint)", rapid: rapid)
                    var actions = [String]()
                    t.voice.onTranscript = { text, final in
                        if Local.mute(text, final: final) { actions.append("mute") }
                        else if Local.stop(text) { actions.append("stop") }
                    }
                    try t.speak()
                    for (i, reading) in script.enumerated() {
                        if endpoint == i { t.close() }
                        t.read(reading.words, from: reading.from, final: reading.final)
                    }
                    if endpoint == script.count { t.close() }
                    t.check(actions == expected, "expected \(expected), got \(actions)")
                    t.check(t.timer == nil, "unresolved timer after both finals")
                    t.voice.stop()
                }
            }
        }
    }

    static func rapidContinuation() throws {
        // Punctuation can change before the first full recognition. Both
        // the stored phrase and the last partial must still agree on words.
        for (prefix, command) in [
            ("While you work, could", "While you work could you slow down?"),
            ("While you're working", "While you’re working, go faster."),
            ("While you’re doing that, use normal", "While you're doing that, use normal speed."),
            ("Keep working. Friday", "Keep working, Friday, go faster."),
            ("Please, go", "Please go slower.")
        ] {
            for reader in [Decoder.primary, .secondary] {
                for mode in ["valid", "next", "negated", "quoted", "prior final", "earlier", "typed", "stop"] {
                    let t = Trial("Pace prefix punctuation " + mode)
                    t.voice.hasActiveWork = { true }
                    try t.speak()
                    let head = CMTimeRange(start: t.range.start, duration: CMTime(value: 150, timescale: 1000))
                    let earlier = mode == "negated" ? "do not " + prefix : mode == "quoted" ? "“" + prefix : prefix
                    if mode == "earlier" { t.read("do not", from: reader, final: false, in: head) }
                    t.read(earlier, from: reader, final: mode == "prior final", in: head)
                    if mode == "typed" { t.voice.discardCurrentSpeech() }
                    if mode == "stop" { t.read("stop") }
                    t.read(command)
                    if mode == "next" { try t.nextBeforeRetry(); t.read("left") }
                    t.close()
                    switch mode {
                    case "valid": t.expect([command])
                    case "next": t.expect([command, "left"])
                    case "stop": t.expect(["stop"])
                    default: t.expect([])
                    }
                }
            }
        }

        for early in ["While you work could", "While you work; could", "While you work — could",
                      "While you work not", "While you work never", "While you work and"] {
            let t = Trial("punctuation changes during pace dictation")
            t.voice.hasActiveWork = { true }
            try t.speak()
            let first = CMTimeRange(start: t.range.start, duration: CMTime(value: 1, timescale: 10))
            t.read(early, final: false, in: first)
            t.read("While you work, could you", final: false)
            let line = "While you work, could you slow down?"
            t.read(line, from: .secondary)
            t.read(line)
            t.close()
            t.expect(early.hasSuffix("could") ? [line] : [])
        }
        for command in ["While you work, could you slow down?", "Keep working. Friday, go faster.",
                        "Please slow down and keep going.", "Speed up while you're doing that, please",
                        "Use normal speed while you’re working."] {
            for mode in ["active", "paired", "next", "idle", "finished", "typed", "stop",
                         "literal", "more", "conflict", "other pace", "earlier", "earlier final", "earlier quote"] {
                let t = Trial("continued work and pace — " + mode)
                t.voice.hasActiveWork = { mode != "idle" }
                try t.speak()
                let text = mode == "literal" ? "“" + command + "”" : mode == "more" ? command + " Then press up." : command
                if mode.hasPrefix("earlier") {
                    let head = CMTimeRange(start: t.range.start, duration: CMTime(value: 1, timescale: 10))
                    let prior = mode == "earlier quote" ? "“" + command + "”" : "do not"
                    t.read(prior, from: .secondary, final: mode == "earlier final", in: head)
                    t.read(text, from: .secondary, final: false)
                }
                t.read(text, final: false)
                if mode == "conflict" { t.read("Don't " + command, from: .secondary) }
                if mode == "other pace" {
                    let other = Local.steering(command, active: true) == .pace(.fast) ? "slower" : "faster"
                    t.read(other, from: .secondary)
                }
                t.read(text)
                if mode == "paired" { t.read(text, from: .secondary) }
                t.expect([])
                if mode == "finished" { t.voice.hasActiveWork = { false } }
                if mode == "typed" { t.voice.discardCurrentSpeech() }
                if mode == "stop" { t.read("stop") }
                if mode == "next" { try t.nextBeforeRetry(); t.read("right") }
                t.close()
                switch mode {
                case "active", "paired": t.expect([command])
                case "next": t.expect([command, "right"])
                case "stop": t.expect(["stop"])
                default: t.expect([])
                }
            }
        }
    }

    static func rapidPacing() throws {
        for word in ["normal speed", "go faster", "slow down", "balanced speed"] {
            for mode in ["agree", "leading silence", "extra word", "negation", "quoted", "other pace",
                         "conflicting primary", "longer primary", "earlier contrary", "final contrary",
                         "literal primary", "primary partial", "secondary partial", "wrong final",
                         "voice gap", "trimmed end", "new onset", "typed", "stop", "missing first"] {
                let t = Trial("temporary spelling during pace confirmation — " + mode)
                try t.speak()
                let quiet = CMTime(value: 160, timescale: 1000)
                let full = CMTimeRange(start: t.range.start - quiet, end: t.range.end)
                let head = mode == "leading silence" ? t.range : full
                if mode != "missing first" { t.read(word, from: .secondary, final: false, in: full) }
                if mode == "earlier contrary" { t.read("not " + word, from: .secondary, final: false, in: full) }
                let alternate = word == "go faster" ? "slow down" : "go faster"
                let unstable: String
                switch mode {
                case "extra word": unstable = word + " than that"
                case "negation": unstable = "do not " + word
                case "quoted": unstable = "“" + word + "”"
                case "other pace": unstable = alternate
                default: unstable = word + "abc"
                }
                t.read(unstable, from: .secondary, final: mode == "final contrary", in: full)
                let prior = mode == "conflicting primary" ? alternate : mode == "longer primary" ? word + " later" : word
                t.read(prior, final: false, in: full)
                t.close()
                t.read(mode == "literal primary" ? "“" + word + "”" : word, final: mode != "primary partial", in: head)
                t.expect([])
                if mode == "typed" { t.voice.discardCurrentSpeech() }
                if mode == "new onset" { try t.speak() }
                if mode == "stop" { t.read("stop", in: full) }
                var end = full
                if mode == "voice gap" { end.start = t.range.start + CMTime(value: 50, timescale: 1000) }
                if mode == "trimmed end" { end.duration = end.duration - CMTime(value: 10, timescale: 1000) }
                t.read(mode == "wrong final" ? alternate : word + ".", from: .secondary,
                       final: mode != "secondary partial", in: end)
                t.close()
                if mode == "stop" { t.expect(["stop"]) }
                else { t.expect(mode == "agree" || mode == "leading silence" ? [word] : []) }
            }
        }
        for (reader, text, final) in [(Decoder.secondary, "do not", false), (.primary, "no, wait", false),
                                      (.secondary, "left", true), (.primary, "slow down", true),
                                      (.primary, "do not go faster", false), (.secondary, "go faster now", false)] {
            for earlier in [true, false] {
                let t = Trial("conflict before the final pacing pair")
                try t.speak()
                let full = CMTimeRange(start: t.range.start - CMTime(value: 140, timescale: 1000), end: t.range.end)
                let partial = CMTimeRange(start: t.range.start, duration: CMTime(value: 160, timescale: 1000))
                if earlier { t.read(text, from: reader, final: final, in: partial) }
                t.read("go faster", from: .secondary, final: false, in: full)
                if !earlier { t.read(text, from: reader, final: final, in: t.range) }
                t.read("go fasterer", from: .secondary, final: false, in: full)
                t.read("go faster", final: false, in: full)
                t.close()
                t.read("go faster")
                t.read("go faster", from: .secondary, in: full)
                t.expect([])
            }
        }
        for text in ["faster", "slow down", "Please go faster.", "Speed up!", "Friday, go slower",
                     "normal speed", "go back to balanced speed"] {
            let t = Trial("rapid steering \(text)")
            try t.speak()
            t.read(text, final: false)
            t.expect([])
            t.close()
            t.read(text)
            t.expect([text])
            t.read(text)
            t.read("down", from: .secondary)
            t.expect([text])
            try t.speak()
            t.read("left")
            t.close()
            t.expect([text, "left"])
        }
        for phrase in ["Type speed up", "Faster than what", "Don't go faster", "slow down the video",
                       "“go faster”", "speed up then open the app", "right now go faster"] {
            let t = Trial("rapid noncommand \(phrase)")
            try t.speak()
            t.read(phrase)
            t.close()
            t.expect([])
        }
        for word in ["slow down", "speed up"] {
            for reader in [Decoder.primary, .secondary] {
                let tail = Trial("direction from the end of a speed command")
                try tail.speak()
                tail.close()
                let part = CMTimeRange(start: tail.range.start + CMTime(value: 15, timescale: 100), end: tail.range.end)
                tail.read(word == "speed up" ? "up" : "down", from: reader, in: part)
                tail.expect([])
                tail.read(word)
                tail.expect([word])
            }
            let altered = Trial("a longer request cannot be shortened to pace")
            try altered.speak()
            altered.read(word + " the movie", final: false)
            altered.read(word)
            altered.close()
            altered.expect([])
            let conflict = Trial("competing pace requests")
            try conflict.speak()
            conflict.read(word == "speed up" ? "slow down" : "speed up", from: .secondary)
            conflict.read(word)
            conflict.close()
            conflict.expect([])

            let secondary = Trial("secondary alone")
            try secondary.speak()
            secondary.read(word, from: .secondary)
            secondary.close()
            secondary.expect([])
            let clipped = Trial("partial span")
            try clipped.speak()
            let last = CMTimeRange(start: clipped.range.start + CMTime(value: 15, timescale: 100), end: clipped.range.end)
            clipped.read(word, in: last)
            clipped.close()
            clipped.expect([])
            let mixed = Trial("typed steering")
            try mixed.speak()
            mixed.voice.discardCurrentSpeech()
            mixed.read(word)
            mixed.close()
            mixed.expect([])
            let pending = Trial("pending Stop")
            try pending.speak()
            pending.read("stop", from: .secondary, final: false)
            pending.read(word)
            pending.close()
            pending.expect([])
            pending.read("stop")
            pending.expect(["stop"])
        }
    }


    static func rapidCommandScope() throws {
        // Multiword mode and microphone controls must retain quotation
        // boundaries just as a single quoted word does.
        for phrase in ["normal mode", "exit directions mode", "exit game mode", "hang up",
                       "stop listening", "disconnect voice", "mute yourself", "press left then up",
                       "Speed up while you're working", "Use normal speed while you’re working"] {
            for mark in ["“", "”", "'", "\""] {
                for text in [mark + phrase, phrase + mark] {
                    let t = Trial("quoted command " + text)
                    t.voice.hasActiveWork = { true }
                    try t.speak()
                    t.read(text, from: .secondary)
                    t.read(text)
                    t.close()
                    t.finishInput()
                    t.expect([])
                }
            }
            let t = Trial("unquoted command " + phrase)
            t.voice.hasActiveWork = { true }
            try t.speak()
            t.read(phrase)
            t.close()
            t.finishInput()
            t.expect([phrase])
        }
        for (word, stem) in [("up","speed"), ("down","slow"), ("left","turn"), ("right","look")] {
            for reader in [Decoder.primary, .secondary] {
                for earlier in [stem, "um", word] {
                    let t = Trial("cropped final following an earlier reading")
                    try t.speak()
                    let tail = CMTimeRange(start: t.range.start + CMTime(value: 15, timescale: 100), end: t.range.end)
                    t.read(earlier, from: reader, final: false)
                    t.read(word, in: tail)
                    t.close()
                    t.expect(earlier == word ? [word] : [])
                }
                let prefix = Trial("direction missing the rest of the speech")
                try prefix.speak()
                let head = CMTimeRange(start: prefix.range.start, duration: CMTime(value: 15, timescale: 100))
                prefix.read(word, from: reader, in: head)
                prefix.close()
                prefix.expect([])
            }
        }
        for pace in ["faster", "slower", "go faster", "slow down", "normal speed"] {
            for secondaryFirst in [true, false] {
                let t = Trial("Conflicting pace cannot authorize a direction")
                try t.speak()
                if secondaryFirst { t.read(pace, from: .secondary) }
                t.read("right")
                if !secondaryFirst { t.read(pace, from: .secondary) }
                t.close()
                t.expect([])
            }
        }
        // A clipped microphone command must not fall through from the
        // primary mute check to the rapid grammar. Mode changes also need
        // a complete phrase. Stop retains its separate interruption path.
        for control in ["mute", "hang up", "normal mode", "exit directions mode", "exit game mode", "disconnect voice"] {
            for reader in [Decoder.primary, .secondary] {
                for suffix in [false, true] {
                    let t = Trial("partial microphone or mode control")
                    try t.speak()
                    let mid = t.range.start + CMTime(value: 15, timescale: 100)
                    let part = suffix ? CMTimeRange(start: mid, end: t.range.end) : CMTimeRange(start: t.range.start, end: mid)
                    t.read(control, from: reader, in: part)
                    t.close()
                    t.expect([])
                }
            }
        }
        for pace in ["faster", "slow down", "normal speed"] {
            for correction in ["stop", "mute", "typed", "natural", "early"] {
                let t = Trial("pace superseded before acoustic endpoint")
                try t.speak()
                t.read(pace)
                t.expect([])
                switch correction {
                case "stop", "mute":
                    t.read(correction)
                    t.expect([correction])
                case "typed": t.voice.discardCurrentSpeech()
                case "early": try t.nextBeforeRetry()
                default: t.read(pace + " the video")
                }
                t.close()
                switch correction {
                case "stop", "mute": t.expect([correction])
                case "early": t.expect([pace])
                default: t.expect([])
                }
            }
        }
        for (full, short) in [("speed this up", "speed up"), ("go much faster in the video", "go faster"),
                              ("please, slow down the movie", "please slow down")] {
            let t = Trial("longer partial followed by repeated shorter finals")
            try t.speak()
            t.read(full, final: false)
            t.read(short)
            t.read(short)
            t.close()
            t.expect([])
        }
    }

    // Directions mode may request a fresh, reviewed arrow loop. It cannot
    // convert an early reading or inferred suffix into permission to act.
    static func rapidScreenQuestions() throws {
        // The host classifies the complete question. Voice still requires
        // a fresh primary final through all voiced samples and active work.
        for line in ["While you work, stop now.", "What are you doing? Stop.",
                     "Screen question? What is selected?", "Keep going and stop listening."] {
            for mode in ["primary", "paired", "partial", "secondary", "idle", "expired",
                         "typed", "conflict", "quoted", "clipped", "not approved", "direct stop"] {
                let t = Trial("Parallel speech in Directions mode " + mode)
                t.voice.hasActiveWork = { mode != "idle" }
                t.voice.permitsParallelSpeech = { mode != "not approved" && $0.canonical == line.canonical }
                try t.speak()
                if mode == "conflict" { t.read("do not", from: .secondary, final: false) }
                if mode == "quoted" { t.read("“" + line + "”", final: false) }
                if mode == "typed" { t.voice.discardCurrentSpeech() }
                if mode == "paired" { t.read(line, from: .secondary) }
                let tail = CMTimeRange(start: t.range.start + CMTime(value: 1, timescale: 10), end: t.range.end)
                t.read(line, from: mode == "secondary" ? .secondary : .primary, final: mode != "partial",
                       in: mode == "clipped" ? tail : t.range)
                t.expect([])
                if mode == "expired" { t.voice.hasActiveWork = { false } }
                if mode == "direct stop" { t.read("stop") }
                t.close()
                t.expect(["primary", "paired"].contains(mode) ? [line] : mode == "direct stop" ? ["stop"] : [])
            }
        }

        for variant in ["primary", "agreement", "secondary", "stale", "idle", "conflict", "quoted", "stop"] {
            let t = Trial("screen question in Directions mode")
            let question = "Screen question, which tab is selected?"
            t.voice.hasActiveWork = { variant != "idle" }
            try t.speak()
            t.read("Screen question", final: false)
            if variant == "stale" { t.voice.discardCurrentSpeech() }
            if variant == "agreement" { t.read(question, from: .secondary) }
            if variant == "conflict" { t.read("Screen question, which window is visible?", from: .secondary) }
            if variant == "quoted" { t.read("“" + question + "”") }
            else { t.read(question, from: variant == "secondary" ? .secondary : .primary) }
            if variant == "stop" { t.read("stop") }
            t.close()
            switch variant {
            case "primary", "agreement": t.expect([question])
            case "stop": t.expect(["stop"])
            default: t.expect([])
            }
        }
    }

    static func rapidHandoff() throws {
        // Different decoders can use different spellings of the same
        // count throughout a long sequence of growing partials.
        let readings = Array(zip(1...12, ["one", "two", "three", "four", "five", "six",
                                          "seven", "eight", "nine", "ten", "eleven", "twelve"]))
            + [(13, "thirteen"), (30, "thirty"), (75, "seventy-five"), (90, "ninety")]
        for (count, word) in readings {
            for digitFirst in [false, true] {
                let t = Trial("equivalent move budget")
                try t.speak()
                let start = ["Steer for ", "Please steer up to ", "Friday, steer for up to "][(count - 1) % 3]
                let primary = start + (digitFirst ? String(count) : word)
                let secondary = start + (digitFirst ? word : String(count))
                let tail = " moves toward marker 8"
                t.read(primary + " move", final: false)
                for part in ["", " mov", " moves", " moves to", tail] {
                    t.read(secondary + part, from: .secondary, final: false)
                }
                t.read(secondary + tail + ".", from: .secondary)
                t.read(primary + tail)
                t.close()
                t.expect([primary + tail])
            }
        }
        for prior in ["Steer for 4 moves toward marker 8", "Steer for 3 moves toward marker eight",
                      "Steer for 3 moves toward marker 7", "Steer for 3 moves toward marker 8 then",
                      "Steer for 03 moves", "Never steer for 3 moves", "“Steer for 3 moves”", "‹Steer›", "‹Steer for 3 moves›"] {
            let t = Trial("non-equivalent handoff")
            try t.speak()
            t.read(prior, from: .secondary, final: false)
            t.read("Steer for 3 moves toward marker 8", from: .secondary)
            t.read("Steer for three moves toward marker 8")
            t.close()
            t.expect([])
        }
        for mode in ["same", "budget", "destination", "negation", "literal", "misheard"] {
            let t = Trial("numeric takeover " + mode)
            try t.speak()
            let handoff = "Take over for three moves toward the exit"
            let alternate = "Take over for 3 moves toward the exit"
            t.read("Take over", final: false)
            t.read("Take over for 3 mov", from: .secondary, final: false)
            switch mode {
            case "budget": t.read("Take over for 4 moves toward the exit", from: .secondary)
            case "destination": t.read("Take over for 3 moves toward the entrance", from: .secondary)
            case "negation": t.read("Never " + alternate, from: .secondary, final: false)
            case "literal": t.read("“" + alternate + "”", from: .secondary, final: false)
            case "misheard": t.read("Dear for 3 moves toward the exit", from: .secondary)
            default: break
            }
            t.read(alternate, from: .secondary)
            t.read(handoff)
            t.close()
            t.expect(mode == "same" ? [handoff] : [])
        }
        let cycle = "Steer for six moves, locally cycle left, left, down and right."
        for (alternate, agrees) in [
            ("Steer for 6 moves locally cycle left left down then right", true),
            ("Steer for 6 moves, local: cycle left, left, down, and right!", true),
            ("Steer for 5 moves local cycle left left down right", false),
            ("Steer for 6 moves local cycle left down left right", false),
            ("Steer for 6 moves local cycle left left up right", false),
            ("Steer for 6 moves local cycle left down right", false),
            ("Steer for 6 moves locally cycle left, left, down", false),
            ("Steer for 6 moves toward the exit", false)
        ] {
            for early in [false, true] {
                let t = Trial("competing local steering readings")
                try t.speak()
                if early { t.read(alternate, from: .secondary) }
                t.read(cycle)
                if !early { t.read(alternate, from: .secondary) }
                t.expect([])
                t.close()
                t.expect(agrees ? [cycle] : [])
            }
        }
        let local = "Steer for six moves local cycle left right"
        let malformed = "Steer for 6 moves local. cycle left right"
        precondition((try? ArrowLoop(malformed, source: "voice")) == nil)
        let invalidFinal = Trial("malformed primary cannot switch to model steering")
        try invalidFinal.speak()
        invalidFinal.read(local, from: .secondary)
        invalidFinal.read(malformed)
        invalidFinal.close()
        invalidFinal.expect([])
        for (other, valid) in [
            ("Steer for 6 moves local c", true),
            ("Steer for 6 moves locally cycle left then right", true),
            ("Steer for 6 moves locally prefer left right", false),
            (malformed, true)
        ] {
            let t = Trial("earlier rule survives a reader revision: " + other)
            try t.speak()
            t.read(other, from: .secondary, final: false)
            t.read(local, from: .secondary)
            t.read(local)
            t.close()
            t.expect(valid ? [local] : [])
        }
        let policy = "Steer with a rule for six moves toward the marker"
        let conflictingMode = Trial("a single-arrow goal cannot corroborate rule steering")
        try conflictingMode.speak()
        conflictingMode.read("Steer for six moves toward the marker", from: .secondary)
        conflictingMode.read(policy)
        conflictingMode.close()
        conflictingMode.expect([])
        let scoped = "Steer for three moves observe the left half of this window toward the marker"
        for (other, agrees) in [
            ("Steer for 3 moves, observe left half, toward the marker.", true),
            ("Steer for 3 moves observe the right half of this window toward the marker", false),
            ("Steer for 3 moves toward the marker", false)
        ] {
            for early in [false, true] {
                let t = Trial("steering readers agree on the observed area")
                try t.speak()
                if early { t.read(other, from: .secondary) }
                t.read(scoped)
                if !early { t.read(other, from: .secondary) }
                t.expect([])
                t.close()
                t.expect(agrees ? [scoped] : [])
            }
        }
        for phrase in [cycle, policy, "Steer for two moves east", "Friday, please steer for up to 12 moves. Reach the marker.",
                       "Take over for one move toward the exit", "Please take over for twelve moves towards blue.",
                       "Take over for seventy-five moves toward the exit", "Steer for 90 moves toward blue"] {
            for mode in ["primary", "prefix", "paired", "late match", "late primary", "cropped", "early end",
                         "secondary", "partial", "conflict", "late conflict", "earlier conflict", "earlier quote",
                         "typed", "longer", "stop", "pending stop", "suffix", "new samples", "duplicate"] {
                let t = Trial("bounded handoff " + mode)
                var bound = false
                t.voice.onRapidOnset = { bound = $0 != nil; _ = $1 }
                try t.speak()
                let head = CMTimeRange(start: t.range.start, duration: CMTime(value: 1, timescale: 10))
                let cut = CMTimeRange(start: head.end, end: t.range.end)
                let other = "Steer for one move west"
                switch mode {
                case "prefix": t.read(String(phrase.prefix(5)), final: false)
                case "paired": t.read(phrase, from: .secondary)
                case "earlier conflict", "earlier quote":
                    t.read(mode == "earlier quote" ? "“" + phrase + "”" : "do not", from: .secondary,
                           final: false, in: head)
                    t.read(phrase, from: .secondary, final: false)
                case "conflict": t.read(other, from: .secondary)
                case "suffix": t.read("east", from: .secondary, in: cut)
                case "longer": t.read(phrase + " near the bottom", final: false)
                case "late primary": t.close()
                default: break
                }
                t.read(phrase, from: mode == "secondary" ? .secondary : .primary, final: mode != "partial",
                       in: mode == "cropped" ? cut : mode == "early end" ? head : t.range)
                if mode != "late primary" { t.expect([]) }
                switch mode {
                case "late match": t.read(phrase, from: .secondary)
                case "late conflict": t.read(other, from: .secondary)
                case "typed": t.voice.discardCurrentSpeech()
                case "stop": t.read("stop")
                case "pending stop": t.read("stop", final: false)
                case "new samples": try t.sample(0.4, after: 370)
                case "duplicate": t.read(phrase)
                default: break
                }
                let valid = ["primary", "prefix", "paired", "late match", "late primary", "duplicate"].contains(mode)
                if valid { t.check(!bound, "kept a manual key destination") }
                t.close()
                t.finishInput()
                t.expect(valid ? [phrase] : mode.hasSuffix("stop") ? ["stop"] : [])
            }
        }
        for text in ["Steer for 91 moves east", "Steer for a move north", "/steer 3 east",
                     "Steer 2 moves", "Steer for 2 moves there", "Steer for 2 moves using only one image",
                     "Steer for three moves east, cancel", "“Steer for two moves north”",
                     "Type steer for two moves east", "Do not steer for two moves east",
                     "Take over", "Take over for 2 moves", "Take over for 2 moves toward",
                     "I will take over for 2 moves toward blue", "Do not take over for 2 moves toward blue",
                     "Type take over for two moves toward the exit", "Dear for 2 moves toward the exit",
                     "Take over for 2 moves toward that", "Take over for 2 moves toward blue, abort"] {
            let t = Trial("noncommand")
            try t.speak()
            t.read(text)
            t.close()
            t.expect([])
        }
    }

    static func rapidLists() throws {
        for phrase in ["press left up", "go faster"] {
            for whole in [false, true] {
                for final in [false, true] {
                    let t = Trial("matching words after speech resumes")
                    try t.speak()
                    t.read(phrase)
                    try t.sample(0.4, after: 305)
                    try t.sample(0.4, after: 390)
                    let more = CMTimeRange(start: whole ? t.range.start : t.range.end,
                                           end: t.range.end + CMTime(value: 200, timescale: 1000))
                    t.read(phrase, final: final, in: more)
                    t.close()
                    t.expect(whole && final ? [phrase] : [])
                }
            }
        }
        for phrase in ["Press down and then down", "Hit left, up, right", "Press up, up, down, down"] {
            for mode in ["normal", "prefix", "cropped", "typed", "stop", "secondary", "partial", "conflict",
                         "later conflict", "quote", "negation", "agree", "broader", "superseded"] {
                let t = Trial("rapid list " + mode)
                var bound = false
                t.voice.onRapidOnset = { bound = $0 != nil; _ = $1 }
                try t.speak()
                let later = CMTimeRange(start: t.range.start + CMTime(value: 1, timescale: 10), end: t.range.end)
                switch mode {
                case "prefix": t.read(String(phrase.prefix(3)), final: false)
                case "conflict": t.read("press up and left", from: .secondary)
                case "quote": t.read("“" + phrase + "”", final: false)
                case "agree": t.read(phrase, from: .secondary)
                case "negation": t.read("do not " + phrase, from: .secondary, final: false)
                case "broader": t.read(phrase + " to navigate the menu", final: false)
                default: break
                }
                t.read(phrase, from: mode == "secondary" ? .secondary : .primary, final: mode != "partial",
                       in: mode == "cropped" ? later : t.range)
                t.expect([])
                switch mode {
                case "stop": t.read("stop")
                case "typed": t.voice.discardCurrentSpeech()
                case "later conflict": t.read("press up and left", from: .secondary)
                case "superseded": t.read(phrase + " inside the dialog")
                default: break
                }
                let valid = ["normal", "prefix", "agree"].contains(mode)
                if valid { t.check(bound, "lost focus binding") }
                t.close()
                t.expect(valid ? [phrase] : mode == "stop" ? ["stop"] : [])
            }
        }
        for invalid in ["press up down left right up", "press down and type left", "“press left up”",
                        "down, right", "press left or right", "type press left right"] {
            let t = Trial("invalid rapid list")
            try t.speak()
            t.read(invalid)
            t.close()
            t.expect([])
        }
    }

    static func rapidOnsets() throws {
        for decoder in [Decoder.primary, .secondary] {
            let other: Decoder = decoder == .primary ? .secondary : .primary
            let t = Trial("rapid finals before the next onset, \(decoder)")
            try t.speak()
            t.read("left", from: decoder)
            let first = t.range
            t.expect([])
            try t.nextBeforeRetry()
            t.expect(["left"])
            t.read("left", from: other, in: first)
            t.read("up", from: decoder)
            t.close()
            t.expect(["left", "up"])

            // A forced split can occur inside a word. No settled endpoint,
            // so neither an early nor a late reading should move the cursor.
            for early in [false, true] {
                let split = Trial("unsettled split, early \(early), \(decoder)")
                try split.speak()
                let prior = split.range
                if early { split.read("left", from: decoder) }
                try split.nextBeforeRetry(endpoint: false)
                if !early { split.read("left", from: decoder, in: prior) }
                split.read("leftward", from: other)
                split.close()
                split.expect([])
            }

            let quiet = Trial("disputed or incomplete readings, \(decoder)")
            try quiet.speak()
            for i in 0..<96 {
                switch i % 6 {
                case 0: quiet.read("right", from: decoder, final: false)
                case 1:
                    quiet.read("up", from: decoder)
                    quiet.read("up next", from: other, final: false)
                case 2:
                    quiet.read("left", from: decoder)
                    quiet.read("right", from: other)
                case 3:
                    quiet.read("down", from: decoder)
                    quiet.read("downtown", from: decoder)
                case 4: quiet.read("please turn the volume down", from: decoder)
                default:
                    quiet.read("left", from: decoder)
                    quiet.voice.discardCurrentSpeech()
                }
                try quiet.nextBeforeRetry()
                quiet.expect([])
            }
        }
    }

    static func latePrimary() throws {
        for correction in ["ride", "right here", "the right one", "up"] {
            for primaryFirst in [false, true] {
                let t = Trial("word final followed by \(correction), primary first \(primaryFirst)")
                try t.speak()
                t.quietTail()
                if primaryFirst { t.read(correction) }
                if primaryFirst && correction == "up" {
                    t.expect(["up"])
                    continue
                }
                t.read("Right.", from: .secondary, final: false)
                t.read(". right.", from: .secondary)
                t.expect([])
                if !primaryFirst { t.read(correction) }
                try t.silence(after: 411)
                t.expect([])
            }
        }
        let mute = Trial("a secondary mute still closes the microphone")
        try mute.speak()
        mute.quietTail()
        mute.read("note")
        mute.read("mute", from: .secondary)
        mute.expect(["mute"])

        let extensionTest = Trial("provisional primary later expands")
        try extensionTest.speak()
        extensionTest.quietTail()
        extensionTest.read("up", final: false)
        extensionTest.read("up", from: .secondary)
        extensionTest.expect([])
        extensionTest.read("up next")
        try extensionTest.silence(after: 411)
        extensionTest.expect([])

        for next in ["stop", "stop listening", "left", "takeover", "next onset", "deadline", "contradiction"] {
            let t = Trial("secondary final pending \(next)")
            try t.speak()
            t.quietTail()
            t.read("left", from: .secondary)
            try t.silence(after: 400)
            t.expect([])
            switch next {
            case "takeover": t.voice.discardCurrentSpeech()
            case "next onset", "contradiction":
                if next == "contradiction" { t.read("lift") }
                try t.nextBeforeRetry(endpoint: false)
                t.expect(next == "contradiction" ? [] : ["left"])
                t.read("stop")
                t.expect(next == "contradiction" ? ["stop"] : ["left", "stop"])
                continue
            case "deadline":
                try t.silence(after: 411)
                t.expect(["left"])
                t.read("lift")
            default:
                t.read(next)
                t.expect([next])
            }
            try t.silence(after: 430)
            t.expect(next == "takeover" ? [] : [next == "deadline" ? "left" : next])
        }
    }

    static func directions() throws {
        // Move the endpoint before, between or after the two callbacks.
        for first in [Decoder.primary, .secondary] {
            for boundary in 0...2 {
                let t = Trial("exact direction, \(first) first, endpoint \(boundary)")
                try t.speak()
                let order: [Decoder] = first == .primary ? [.primary, .secondary] : [.secondary, .primary]
                for (i, d) in order.enumerated() {
                    if i == boundary { t.close() }
                    t.read(d == .primary ? "right" : "write", from: d)
                }
                if boundary == 2 {
                    t.expect([])
                    t.close()
                }
                t.expect(["right"])
                let old = t.range
                try t.speak()
                t.read("left", in: old)
                t.read("right", from: .secondary)
                t.close()
                t.expect(["right", "right"])
            }
        }
        for other in ["left", "write", "right behind you"] {
            let t = Trial("disputed direction against \(other)")
            try t.speak()
            t.read("right", final: false)
            t.read(other, from: .secondary)
            t.close()
            t.expect([])
        }

        for final in [Decoder.primary, .secondary] {
            let partial: Decoder = final == .primary ? .secondary : .primary
            let revised = Trial("a prefix loses its final confirmation")
            try revised.speak()
            revised.read("right", from: partial, final: false)
            revised.read(".", from: partial)
            revised.read("right", from: final)
            revised.read("side", from: final)
            revised.close()
            revised.expect([])

            let across = Trial("previous cue crossed into a fresh onset")
            try across.speak()
            let first = across.range
            across.close()
            try across.speak()
            let mixed = CMTimeRange(start: first.start, end: across.range.end)
            across.read("left", from: final, in: mixed)
            across.close()
            across.expect([])
            across.read("down", from: partial)
            across.expect(["down"])
            across.read("stop", from: .primary, in: mixed)
            across.expect(["down", "stop"])
        }

        for delayed in [false, true] {
            let t = Trial("unconfirmed word decoder punctuation, delayed \(delayed)")
            try t.speak()
            if delayed { t.close() }
            t.read("right", from: .secondary, final: false)
            t.read(".", from: .secondary)
            if !delayed { t.close() }
            t.expect([])
            t.read("up, right?")
            t.expect([])
            try t.speak()
            t.read("down", from: .secondary, final: false)
            t.read(".", from: .secondary)
            t.read("down")
            t.close()
            t.expect(["down"])
            try t.speak()
            t.read("left", from: .secondary)
            t.close()
            t.expect(["down", "left"])
            try t.speak()
            t.read("up", from: .secondary, final: false)
            t.read(".", from: .secondary)
            t.read("down")
            t.close()
            t.expect(["down", "left"])
        }

        let missing = Trial("A fresh Stop vote requires a missing primary reading")
        try missing.speak()
        missing.check(!missing.readersActive, "a missing reader cannot authorize a fresh vote")
        missing.check(missing.singleFinal([" ", "Stop", ".", " "]) == " Stop. ", "lost lexical final")
        missing.check(missing.singleFinal(["…", " "]) == nil, "punctuation counted as speech")
        missing.check(missing.singleFinal(["Do not ", "stop"]) == nil, "more than one lexical final")
        missing.check(missing.singleFinal(["“", "stop", "”"]) == "“stop”", "quote boundaries lost")
        missing.read("shore", from: .secondary)
        missing.check(missing.canCheckStop, "expected an independent check")
        missing.read("shore")
        missing.check(!missing.canCheckStop, "a late primary blocks an alternate")
        missing.expect([])
        let late = Trial("Late lexical reading invalidates an unverified retry")
        try late.speak()
        late.check(late.permitsSoloStop, "missing reading should allow a fresh pass")
        late.read("near")
        late.check(!late.permitsSoloStop, "late disagreement ignored")
        for quoted in ["“stop”", "‘pause’", "\"cancel\"", "“shore”", "«left»"] {
            let t = Trial("Quoted single word is not a rapid command")
            try t.speak()
            t.read(quoted, from: .secondary)
            t.read(quoted)
            t.close()
            t.check(!t.canCheckStop && !t.permitsSoloStop, "quoted word authorized a fresh Stop")
            t.expect([])
        }
        for text in ["left", "mute", "faster", "slower", "keep going", "l", "lef", "we should pause"] {
            let t = Trial("No fresh vote on an existing command or sentence \(text)")
            try t.speak()
            t.read(text, from: .secondary, final: false)
            t.check(!t.canCheckStop, "unexpected second vote")
        }
        for word in ["stop", "pause", "cancel"] {
            let t = Trial("Whole-word control needs exact independent support")
            func agrees(_ top: String, _ alternatives: [String], _ confirmation: String) -> String? {
                t.stopVote(top, alternatives, confirmation)
            }
            t.check(agrees(word, [], word.uppercased()) == word, "exact agreement")
            t.check(agrees("shore", ["“" + word + "”"], word) == nil, "quoted alternative")
            t.check(agrees(word, [], "“" + word + "”") == nil, "quoted independent final")
            t.check(agrees("shore", ["Shore.", word + "."], word) == word, "leading alternate")
            t.check(agrees("shore", ["water", word], word) == nil, "weak alternate")
            t.check(agrees("shore", [word], "") == nil, "missing independent final")
            t.check(agrees("shore", [word], "say " + word) == nil, "longer request")
            t.check(agrees("do not " + word, [word], word) == nil, "longer primary")
            t.check(agrees(word + "ping", [word], word) == nil, "longer word")
            t.check(agrees("shore", [word], "left") == nil, "no ordinary keys")
        }

        let retry = Trial("whole-phrase confirmation of a provisional direction")
        try retry.speak()
        retry.read("down", from: .secondary, final: false)
        retry.read(".", from: .secondary)
        retry.close()
        retry.expect([])
        retry.confirm("right")
        retry.expect([])
        retry.confirm("down")
        retry.confirm("down")
        retry.expect(["down"])

        let punctuation = Trial("punctuation-only terminal reading")
        try punctuation.speak()
        punctuation.read("left", final: false)
        punctuation.read(".")
        punctuation.close()
        punctuation.expect(["left"])
    }

    static func ordinaryIntervals() throws {
        for nextPhrase in [false, true] {
            let held = Trial("Stop before an unrelated clause", rapid: false)
            try held.speak()
            let split = held.range.start + CMTime(value: 120, timescale: 1_000)
            let first = CMTimeRange(start: held.range.start, end: split)
            let second = CMTimeRange(start: split, end: held.range.end)
            held.read("stop", final: false, in: first)
            if nextPhrase { held.close(); try held.speak() }
            let span = nextPhrase ? held.range : second
            held.read("click title and then type", final: false, in: span)
            held.read("open Music", in: span)
            held.expect([])
            held.check(held.voice.possibleStop, "a separate clause revoked Stop")
            held.read("stop", in: first)
            held.expect(["stop"])
        }

        let t = Trial("late ordinary decoder callbacks", rapid: false)
        try t.speak()
        let span = t.range
        t.read("click first")
        t.read("click first")
        t.read("click different")
        t.read("type stale", final: false)
        t.read("click second", from: .secondary)
        let half = CMTime(value: 150, timescale: 1_000)
        t.read("click another", in: CMTimeRange(start: span.start, duration: half))
        t.read("click third", in: CMTimeRange(start: span.start + half, duration: span.duration))
        t.expect(["click first"])
        t.close()
        try t.speak()
        t.read("click previous and then type stale", in: CMTimeRange(start: span.start, end: t.range.end))
        t.read("click first")
        t.read("type old", in: span)
        t.expect(["click first", "click first"])
        t.read("stop", in: span)
        t.expect(["click first", "click first", "stop"])

        t.restart()
        try t.speak()
        let a = CMTimeRange(start: t.range.start, duration: half)
        let b = CMTimeRange(start: a.end, end: t.range.end)
        t.read("type fresh", final: false, in: a)
        t.read("type fresh", in: a)
        t.read("type fresh", in: b)
        t.read("type changed", in: a)
        t.expect(["click first", "click first", "stop", "partial type fresh", "type fresh", "type fresh"])
    }

    static func discardedPrefix() throws {
        let t = Trial("mixed interval after typed steering", rapid: false)
        try t.speak()
        let old = t.range
        t.voice.discardCurrentSpeech()
        t.close()
        try t.speak()
        let joined = CMTimeRange(start: old.start, end: t.range.end)
        t.read("click First then type old", final: false, in: joined)
        t.read("type old", in: joined)
        t.expect([])
        t.read("type fresh")
        t.read("stop", in: old)
        t.expect(["type fresh", "stop"])
    }

    static func clarification() throws {
        for (ending, expected) in [
            ("...", ["Open Atlas"]), (".. Atlas.", ["Open Atlas"]),
            ("Open Orbit.", ["Open Orbit"]), (".. open Orbit.", ["open Orbit"]),
            (".. Orbit.", []), ("Scroll up", []),
        ] {
            let t = Trial("app decoder ending", rapid: false)
            try t.speak()
            t.read("Open Atlas.", from: .secondary, final: false)
            t.read(ending, from: .secondary)
            t.expect([])
            t.read("Open At", final: false)
            t.check(t.choices.isEmpty, "never suggest on a primary partial")
            t.read("Open At Last")
            t.expect(["partial Open At", "Open At Last"])
            t.check(t.choices == expected && t.voice.alternative == nil, "one callback only")
        }

        let earlier = Trial("app partial does not cover final", rapid: false)
        try earlier.speak()
        let half = CMTime(value: 150, timescale: 1_000)
        let head = CMTimeRange(start: earlier.range.start, duration: half)
        earlier.read("Open Atlas", from: .secondary, final: false, in: head)
        earlier.read(".", from: .secondary)
        earlier.read("Open Orbit")
        earlier.check(earlier.choices.isEmpty, "reject a truncated reading")

        let shared = Trial("adjacent app commands under one onset", rapid: false)
        try shared.speak()
        let tail = CMTimeRange(start: head.end, end: shared.range.end)
        shared.read("Open Atlas", from: .secondary, in: head)
        shared.read("Open Orbit", in: tail)
        shared.check(shared.choices.isEmpty, "same onset but different speech")

        let overlap = Trial("overlapping app commands", rapid: false)
        try overlap.speak()
        overlap.read("Open Atlas", from: .secondary)
        overlap.read("Open Orbit", in: tail)
        overlap.check(overlap.choices.isEmpty, "same end but different speech")

        let silence = Trial("app reading with leading silence", rapid: false)
        try silence.speak()
        let lead = CMTimeRange(start: silence.range.start - half, end: silence.range.end)
        silence.read("Open Atlas", from: .secondary, in: lead)
        silence.read("Open Orbit")
        silence.check(silence.choices == ["Open Atlas"], "ignore leading silence")

        let revised = Trial("a superseding partial clears the suggestion", rapid: false)
        try revised.speak()
        revised.read("Open Atlas", from: .secondary, final: false)
        revised.read("Scroll down", from: .secondary, final: false)
        revised.read("...", from: .secondary)
        revised.read("Open Orbit")
        revised.check(revised.choices.isEmpty, "respect a non-app revision")

        let delayed = Trial("out-of-order meter callbacks", rapid: false)
        try delayed.speak()
        delayed.reverseSamples()
        delayed.read("Open Atlas", from: .secondary)
        delayed.read("Open Orbit")
        delayed.expect(["Open Orbit"])
        delayed.check(delayed.choices.isEmpty, "reject an invalid speech interval")

        let reset = Trial("typed steering clears app guesses", rapid: false)
        try reset.speak()
        reset.read("Open Atlas", from: .secondary, final: false)
        reset.voice.discardCurrentSpeech()
        reset.check(!reset.appPending, "cancel the pending suggestion")
        reset.restart()
        try reset.speak()
        reset.read(".", from: .secondary)
        reset.read("Open Orbit")
        reset.check(reset.choices.isEmpty, "fresh capture cannot inherit a suggestion")
    }

    static func provisionalStop(rapid: Bool, muteFirst: Bool) async throws {
        for decoder in rapid ? [Decoder.primary, .secondary] : [.primary] {
            for corrected in [false, true] {
                let t = Trial("unconfirmed Stop then mute, \(decoder), corrected \(corrected)", rapid: rapid)
                try t.speak()
                let old = t.range
                if muteFirst { t.close(); try t.speak() }
                let interruption = t.range
                t.read("stop", from: decoder, final: false)
                let original = t.timer
                if !muteFirst { t.close(); try t.speak() }
                t.read("stop listening", in: muteFirst ? old : t.range)
                t.expect([])
                let pending = t.timers
                t.check(original?.isCancelled == true && pending.count == 1, "expected one accelerated Stop")
                if corrected { t.read("stopwatch", from: decoder, in: interruption) }
                for timer in pending { await timer.value }
                await t.waitForTranscript()
                t.expect(corrected ? ["stop listening"] : ["stop"])
            }
        }
    }

    static func separateInterruptions(rapid: Bool, muteFirst: Bool) async throws {
        for mute in rapid && muteFirst ? ["stop listening"] : ["stop listening", "mute"] {
            for resolution in ["stop", "stop listening", "fallback", "restart"] {
                let t = Trial("separate \(mute), mute first \(muteFirst), \(resolution)", rapid: rapid)
                try t.speak()
                let old = t.range
                t.close()
                if muteFirst { try t.speak() }
                let interruption = t.range
                if !rapid { t.read("stop", final: false) }
                t.read("stop", from: .secondary)
                let pending = t.timer
                t.check(pending != nil, "interruption must be live")
                if !muteFirst { try t.speak() }
                t.read(mute, in: muteFirst ? old : t.range)
                t.expect([])
                if resolution == "restart" { t.restart() }
                else if resolution != "fallback" { t.read(resolution, in: interruption) }
                await pending?.value
                await t.muteTimer?.value
                t.expect(resolution == "restart" ? [] : [resolution == "fallback" ? "stop" : resolution])
            }
        }
    }

    // Use the real primary callback and end both decoders on mute or
    // Stop, as the session does. Both intervals already contain speech.
    static func bufferedMute(rapid: Bool) async throws {
        if rapid {
            for command in ["mute", "hang up"] {
                let t = Trial("delayed Stop after secondary microphone command")
                try t.speak()
                let prior = t.range
                t.close()
                try t.speak()
                t.close()
                t.read(command, from: .secondary)
                t.expect([])
                t.primary("stop", prior)
                t.expect(["stop"])
                t.voice.stop()
            }
        }
        for stopSpokenFirst in [false, true] {
            for mute in ["stop listening", "mute"] {
                for order in ["immediate", "late final", "late partial", "revised", "restart", "same audio", "end mute", "end stop"] {
                    let t = Trial("buffered \(mute), Stop spoken first \(stopSpokenFirst), \(order)", rapid: rapid)
                    var heard = [String]()
                    t.voice.onTranscript = { [weak voice = t.voice] text, final in
                        heard.append(text)
                        if final && (Local.stop(text) || Local.mute(text)) { voice?.stop() }
                    }
                    try t.speak()
                    let first = t.range
                    t.close()
                    try t.speak()
                    let second = t.range
                    t.close()
                    let s = stopSpokenFirst ? first : second, m = stopSpokenFirst ? second : first
                    if order == "immediate" { t.primary("stop", s) }
                    if order == "revised" { t.primary("stop", s, final: false) }
                    t.primary(mute, m)
                    let timer = t.muteTimer
                    if order == "late final" {
                        t.check(t.voice.blocksInput(duringDirections: true), "pending mute allowed another direction")
                        t.check(!t.voice.blocksInput(duringDirections: false), "mute interrupted independent work")
                    }
                    var expected = ["stop"]
                    switch order {
                    case "immediate": t.check(heard == expected, "Stop must stay synchronous")
                    case "late final":
                        t.primary("stop", s)
                        t.check(heard == expected, "Stop must preempt mute immediately")
                    case "late partial":
                        t.primary("stop", s, final: false)
                        t.check(t.voice.possibleStop, "no hold during late Stop")
                    case "restart":
                        t.restart()
                        expected = []
                    case "end mute", "end stop":
                        if order == "end stop" { t.primary("stop", s, final: false) }
                        else { expected = [mute] }
                        t.finishInput()
                        t.check(heard == expected, "input ended before deferred control")
                    case "same audio":
                        t.read("stop", from: .secondary, in: m)
                        expected = [mute]
                    default:
                        t.primary("stopwatch", s)
                        // Queued meter and recognition callbacks can run before
                        // a suspended task resumes after timer cancellation.
                        if t.voice.listening {
                            try t.speak()
                            t.primary("left", t.range)
                            t.close()
                        }
                        expected = [mute]
                    }
                    await timer?.value
                    t.check(heard == expected, "expected \(expected), got \(heard)")
                }
            }
        }
    }

    static func queued(rapid: Bool) throws {
        for old in ["left", "stop"] {
            let t = Trial("queued audio before typed correction, \(old)", rapid: rapid)
            let captured = ContinuousClock.now - .seconds(1)
            t.voice.discardCurrentSpeech()
            try t.speak(captured: captured)
            t.read(old)
            t.close()
            if old == "stop" {
                t.expect(["stop"])
            } else {
                t.expect([])
                try t.speak()
                t.read("up")
                t.close()
                t.expect(["up"])
            }
        }
    }

    static func handoff(rapid: Bool) async throws {
        for playback in ["pause music", "pause the current track", "please pause playback", "pause the video"] {
            for timing in ["old", "queued", "mixed", "fresh", "fallback", "overlap"] {
                let t = Trial("playback \(timing)", rapid: rapid)
                var scope: [Bool] = []
                t.voice.onTranscript = { [weak v = t.voice] text, final in
                    if final && text == playback, let v { scope.append(v.interruptionOnly) }
                }
                let earlier = ContinuousClock.now - .seconds(1)
                if timing == "queued" { t.voice.discardCurrentSpeech() }
                try t.speak(captured: timing == "queued" ? earlier : .now)
                let old = t.range
                if timing == "overlap" { t.read("scroll down") }
                if timing == "fallback" { t.read(playback, final: false) }
                if timing != "queued", timing != "overlap" { t.voice.discardCurrentSpeech() }
                t.close()
                if timing == "mixed" || timing == "fresh" {
                    try t.speak()
                    t.close()
                }
                if timing == "fallback" {
                    await t.timer?.value
                } else {
                    let span = CMTimeRange(start: timing == "mixed" ? old.start : t.range.start, end: t.range.end)
                    t.read(playback, in: span)
                }
                t.check(scope == [rapid || timing != "fresh"], "unexpected desktop authorization")
                t.check(!t.voice.interruptionOnly, "restriction leaked past callback")
            }
        }
    }

    static func dictationIntervals() throws {
        for whereFrom in ["same", "prefix", "adjacent", "earlier", "overlap", "suffix"] {
            let t = Trial("literal correction \(whereFrom)", rapid: false)
            try t.speak()
            let half = CMTime(value: 150, timescale: 1_000)
            let head = CMTimeRange(start: t.range.start, duration: half)
            let tail = CMTimeRange(start: head.end, end: t.range.end)
            let old = "type the title"
            let current = "type a title"
            if whereFrom == "adjacent" {
                t.read(old, from: .secondary, in: head)
                t.read(old, in: head)
            } else {
                t.read(old, from: .secondary, in: whereFrom == "suffix" ? tail : t.range)
            }
            let partial = ["earlier", "prefix"].contains(whereFrom) ? head
                : whereFrom == "adjacent" ? tail : t.range
            t.read("type the", final: false, in: partial)
            let aligned = ["same", "prefix"].contains(whereFrom)
            let final = aligned || whereFrom == "suffix" ? t.range : tail
            t.read(current, in: final)
            let prior = whereFrom == "adjacent" ? [old] : []
            t.expect(prior + ["partial type the", aligned ? old : current])
        }
    }

    static func clippedWithPadding() async throws {
        for (full, word) in [("say cancel", "cancel"), ("type “stop”", "stop"), ("a brief pause", "pause")] {
            for primaryFirst in [false, true] {
                for (shift, trim, sameSpeech) in [(5, 10, true), (5, 0, true), (-90, 0, true),
                                                  (11, 0, false), (5, 70, false), (5, -10, false)] {
                    let t = Trial("clipped final, primary shift \(shift) ms, trim \(trim), first \(primaryFirst)")
                    try t.speak()
                    t.close()
                    let start = t.range.start + CMTime(value: Int64(shift), timescale: 1_000)
                    let primary = CMTimeRange(start: start, end: t.range.end)
                    // The decoders can differ by 90 ms entirely in silence.
                    let wordStart = t.range.start - CMTime(value: shift == 5 ? 85 : 0, timescale: 1_000)
                    let secondary = CMTimeRange(start: wordStart, end: t.range.end)
                    let end = t.range.end - CMTime(value: Int64(trim), timescale: 1_000)
                    let clipped = CMTimeRange(start: wordStart, end: end)
                    t.read(full, from: .secondary, final: false, in: secondary)
                    // A stale exact-bound partial cannot mask the newer final.
                    t.read(full, final: false, in: secondary)
                    if primaryFirst { t.read(full, in: primary) }
                    t.read(". \(word).", from: .secondary, in: clipped)
                    if !primaryFirst { t.read(full, in: primary) }
                    t.read(word, from: .secondary, in: clipped)
                    await t.timer?.value
                    // Voiced samples lie at 10, 120 and 230 ms. Extensions stay actionable.
                    t.expect(sameSpeech ? [] : [word])
                    try t.speak()
                    t.read("stop")
                    t.expect(sameSpeech ? ["stop"] : [word, "stop"])
                }
            }
        }
    }

    static func clippedInterruptions() async throws {
        // One decoder can finalize only the last word of its longer partial.
        // Vary the order of the independent final, including duplicate callbacks.
        for (full, word) in [("the bus stop", "stop"), ("do not cancel", "cancel"), ("a short pause", "pause"),
                             ("the driver's stop", "stop"), ("don’t cancel", "cancel"),
                             ("type “stop”", "stop"), ("the label \"cancel\".", "cancel"),
                             ("write ‘stop listening’", "stop listening"), ("the sign 'pause'", "pause"),
                             ("print “stop.”", "stop"), ("copy-paste \"pause!\"", "pause"),
                             ("a label: “cancel”", "cancel"), ("caption: 'pause.'", "pause"),
                             ("stopwatch", "stop"), ("cancellation", "cancel"), ("pauses", "pause")] {
            for order in 0...3 {
                let t = Trial("same audio, \(full), primary at \(order)")
                try t.speak()
                t.close()
                if order == 0 { t.read(full) }
                t.read(full, from: .secondary, final: false)
                if order == 1 { t.read(full) }
                t.read(". \(word).", from: .secondary)
                let deadline = t.timer
                if order == 2 { t.read(full) }
                t.read(word, from: .secondary)
                if order == 3 { t.read(full) }
                let held = t.voice.possibleStop
                await deadline?.value
                await t.timer?.value
                t.expect([])
                t.check(!held, "a clipped suffix held the keyboard")
                try t.speak()
                t.read(word)
                await t.muteTimer?.value
                t.expect([word])
            }
        }

        for directions in [[], ["left"], ["left", "up"], ["up", "right", "down"]] {
            let t = Trial("clipped partial before final, later directions: \(directions)")
            try t.speak()
            t.close()
            let earlier = t.range
            t.read("the airport stop", from: .secondary, final: false)
            t.read("the airport stop")
            for direction in directions {
                try t.speak()
                t.read(direction)
                t.close()
            }
            t.read("stop", from: .secondary, final: false, in: earlier)
            t.check(!t.voice.possibleStop, "the clipped partial held the keyboard")
            t.read("stop", from: .secondary, in: earlier)
            t.check(!t.voice.possibleStop, "the clipped final held the keyboard")
            t.expect(directions)
            t.read("stop", in: earlier)
            t.expect(directions + ["stop"])
        }

        for ended in [false, true] {
            let t = Trial("separate command under one onset, closed \(ended)")
            try t.speak()
            let split = t.range.start + CMTime(value: 200, timescale: 1000)
            let head = CMTimeRange(start: t.range.start, end: split)
            let tail = CMTimeRange(start: split, end: t.range.end)
            if ended { t.close() }
            t.read("the conductor’s stop", from: .secondary, final: false)
            t.read("the conductor’s stop", from: .secondary, final: false, in: head)
            t.read("the conductor's stop", in: head)
            t.read("the conductor’s stop", from: .secondary, in: head)
            t.read("stop", from: .secondary, in: head)
            t.check(!t.voice.possibleStop, "apostrophe spelling changed the decision")
            t.read("please stop now", in: tail)
            t.expect(["please stop now"])
        }

        for typed in [false, true] {
            for same in [false, true] {
                let t = Trial("late secondary final, same interval: \(same), typed correction: \(typed)")
                try t.speak()
                let split = t.range.start + CMTime(value: 120, timescale: 1000)
                let first = CMTimeRange(start: t.range.start, end: split)
                let second = CMTimeRange(start: split, end: t.range.end)
                t.read("stopping", final: false)
                t.read("stopping", from: .secondary, final: false)
                t.read("stopping", in: first)
                t.read("stopping", from: .secondary, in: first)
                if typed { t.voice.discardCurrentSpeech() }
                t.close()
                try t.speak()
                t.read("other", final: false)
                t.read("stop", from: .secondary, in: same ? first : second)
                for timer in t.timers { await timer.value }
                t.expect(same ? [] : ["stop"])
            }
        }

        for first in [Decoder.primary, .secondary] {
            let t = Trial("late agreement must not shorten the following literal")
            try t.speak()
            let split = t.range.start + CMTime(value: 100, timescale: 1000)
            let head = CMTimeRange(start: t.range.start, end: split)
            let tail = CMTimeRange(start: split, end: t.range.end)
            let suffix = CMTimeRange(start: split + CMTime(value: 90, timescale: 1000), end: t.range.end)
            t.read("we arrive", from: first, in: head)
            t.read("a brief pause", from: first, final: false, in: tail)
            t.read("we arrive", from: first == .primary ? .secondary : .primary, in: head)
            t.read("pause", in: suffix)
            t.expect([])
        }

        for revision in [Decoder.primary, .secondary] {
            for outcome in ["release", "takeover", "newer stop", "uncertain", "different direction", "changed span", "disjoint"] {
                let t = Trial("older interruption withdrawn, \(outcome)")
                try t.speak()
                let old = t.range
                let split = old.start + CMTime(value: 150, timescale: 1_000)
                let head = CMTimeRange(start: old.start, end: split)
                let tail = CMTimeRange(start: split, end: old.end)
                t.read("pause", final: false, in: outcome == "disjoint" ? head : old)
                let timer = t.timer
                t.close()
                try t.speak()
                t.read("left", final: outcome != "uncertain")
                if outcome == "different direction" { t.read("right", from: .secondary) }
                t.close()
                t.expect([])
                if outcome == "takeover" { t.voice.discardCurrentSpeech() }
                if outcome == "newer stop" { try t.speak(); t.read("stop", final: false) }
                let span = outcome == "disjoint" || outcome == "changed span" ? tail : old
                t.read("pauses", from: revision, in: span)
                t.read("pauses", from: revision, in: span)
                await timer?.value
                if outcome == "disjoint" { t.expect(["pause"]); continue }
                t.expect(outcome == "release" ? ["left"] : [])
                if outcome == "newer stop" {
                    t.check(t.voice.possibleStop, "old revision removed a newer interruption")
                    t.read("stop")
                    t.expect(["stop"])
                }
            }
        }

        for punctuation in [false, true] {
            let t = Trial("resolve clipped suffix while a newer direction waits")
            try t.speak()
            let old = t.range
            t.close()
            t.read("a brief pause", from: .secondary, final: false)
            t.read("pause", from: .secondary, final: !punctuation)
            if punctuation { t.read(".", from: .secondary) }
            let timer = t.timer
            try t.speak()
            t.read("right")
            t.close()
            t.read("a brief pause", in: old)
            await timer?.value
            t.expect(["right"])
        }

        // A quote must be complete on both readings. A subsequent command
        // or a new clause is still actionable, even under one acoustic onset.
        for (first, second) in [("type “stop", "type “stop”"), ("type “stop”", "type “stop"),
                                ("type “stop\"", "type “stop\""), ("ready. “stop”", "ready. “stop”"),
                                ("write 'draft “stop”", "write 'draft “stop”"),
                                ("type “go”. stop", "type “go”. stop")] {
            let t = Trial("keep ambiguous quoted interruption")
            try t.speak()
            t.close()
            t.read(first, from: .secondary, final: false)
            t.read(second)
            t.read("stop", from: .secondary)
            await t.timer?.value
            t.expect(["stop"])
        }
        let adjacent = Trial("quoted text followed by a real stop")
        try adjacent.speak()
        let split = adjacent.range.start + CMTime(value: 200, timescale: 1000)
        let literal = CMTimeRange(start: adjacent.range.start, end: split)
        adjacent.read("type “stop”", from: .secondary, final: false, in: literal)
        adjacent.read("type “stop”", in: literal)
        adjacent.read("stop", from: .secondary, in: literal)
        adjacent.check(adjacent.timer == nil, "confirmed quotation must not hold keys")
        adjacent.read("stop", in: CMTimeRange(start: split, end: adjacent.range.end))
        adjacent.expect(["stop"])

        // The first partial can extend over the next command. Agreement on
        // the shorter interval must not depend on a matching closing quote.
        for mode in ["incomplete", "mismatch", "clipped", "late primary"] {
            let t = Trial("quote narrowed before stop: \(mode)")
            try t.speak()
            let head = CMTimeRange(start: t.range.start, duration: CMTime(value: 200, timescale: 1000))
            let tail = CMTimeRange(start: head.end, end: t.range.end)
            let clipped = mode == "clipped" || mode == "late primary"
            t.read("inscribe “stop”", from: .secondary, final: false)
            t.read("inscribe “stop”", from: .secondary, final: !clipped, in: head)
            if mode == "late primary" { t.read("stop", from: .secondary, in: head) }
            let close = clipped ? "”" : mode == "mismatch" ? "\"" : ""
            t.read("inscribe “stop" + close, in: head)
            if mode == "clipped" { t.read("stop", from: .secondary, in: head) }
            t.expect([])
            t.read("takeoff, please stop now", in: tail)
            t.expect(["takeoff, please stop now"])
        }

        // A later expansion from either decoder invalidates the shorter
        // agreement. The apparent command belongs to the expanded reading.
        for decoder in [Decoder.primary, .secondary] {
            for partial in [false, true] {
                let t = Trial("expanded phrase before suffix")
                try t.speak()
                let head = CMTimeRange(start: t.range.start, duration: CMTime(value: 165, timescale: 1000))
                let longer = CMTimeRange(start: head.start + CMTime(value: 4, timescale: 1000), end: t.range.end)
                let tail = CMTimeRange(start: head.end, end: t.range.end)
                t.read("please do", from: .secondary, final: false, in: head)
                t.read("please do", in: head)
                t.read("please do not stop", from: decoder, final: false, in: longer)
                t.read("stop", final: !partial, in: tail)
                t.check(!t.voice.possibleStop, "stale agreement held the keyboard")
                t.expect([])
            }
        }

        for contrary in ["stopwatch", "the next bus stop"] {
            for final in [false, true] {
                let t = Trial("contrary reading followed by shortened Stop")
                try t.speak()
                let head = CMTimeRange(start: t.range.start, duration: CMTime(value: 200, timescale: 1000))
                let tail = CMTimeRange(start: head.end - CMTime(value: 5, timescale: 1000), end: t.range.end)
                t.read("the next", from: .secondary, final: false, in: head)
                t.read("the next", in: head)
                t.read(contrary, in: contrary.contains(" ") ? t.range : tail)
                if contrary.contains(" ") { t.read("the next", in: head) }
                t.read("stop", final: final, in: tail)
                t.check(t.timer == nil, "a shorter callback erased contrary speech")
                t.expect([])
                t.read("the next", in: head)
                t.read("stop", final: final, in: tail)
                t.check(t.timer == nil, "a repeated final revived a rejected suffix")
                t.expect([])
            }
        }

        for partial in [false, true] {
            for offset in [0, 5, 110] {
                let t = Trial("adjacent command with shifted timestamps")
                try t.speak()
                func at(_ ms: Int) -> CMTime { t.range.start + CMTime(value: Int64(ms), timescale: 1000) }
                let head = CMTimeRange(start: at(5), end: at(200))
                let tail = CMTimeRange(start: at(200 - offset), end: t.range.end)
                t.read("embroider “halt”", from: .secondary, final: false)
                t.read("embroider “halt”", from: .secondary, final: false, in: head)
                t.read("embroider “halt”", in: head)
                t.read("halt", from: .secondary, in: head)
                t.read("stop immediately", final: !partial, in: tail)
                // The 120 ms sample is shared only for the largest overlap.
                let distinct = offset < 110
                if partial {
                    t.check(t.voice.possibleStop == distinct, "hold only for distinct voiced input")
                    await t.timer?.value
                }
                t.expect(distinct ? ["stop immediately"] : [])
            }
        }

        // Decoders need not agree on padding around a previous utterance.
        // They do have to agree on all speech before a new interruption.
        for first in [Decoder.primary, .secondary] {
            for (start, end, separate) in [(0, 160, true), (6, 213, true), (15, 200, false),
                                           (5, 119, false), (5, 240, false)] {
                let t = Trial("prior speech with shifted silence: \(first), \(start), \(end)")
                try t.speak()
                func at(_ ms: Int) -> CMTime { t.range.start + CMTime(value: Int64(ms), timescale: 1000) }
                let head = CMTimeRange(start: at(5), end: at(200))
                let other = CMTimeRange(start: at(start), end: at(end))
                let tail = CMTimeRange(start: at(180), end: t.range.end)
                t.read("the word halt", from: .secondary, final: false)
                for decoder in [first, first == .secondary ? .primary : .secondary] {
                    t.read("the word halt", from: decoder, final: decoder == .primary,
                           in: decoder == .primary ? head : other)
                }
                t.read("stop immediately", in: tail)
                t.expect(separate ? ["stop immediately"] : [])
            }
        }

        for mode in ["missing", "partial", "different", "new audio", "new interval", "clause", "primary", "standalone"] {
            let t = Trial("retain interruption: \(mode)")
            try t.speak()
            t.close()
            let full = mode == "clause" ? "ready. stop" : "the next stop"
            if mode != "standalone" { t.read(full, from: .secondary, final: false) }
            if mode != "missing" { t.read(mode == "different" ? "a different word" : full, final: mode != "partial") }
            var span = t.range
            if mode == "new audio" { span.duration = CMTime(value: 400, timescale: 1_000) }
            if mode == "new interval" { try t.speak(); span = t.range }
            t.read("stop", from: .secondary, in: span)
            if mode == "primary" {
                t.read("stop")
                t.expect(["stop"]) // A primary final never waits for a timer.
            }
            await t.timer?.value
            t.expect(["stop"])
        }
    }

    // The meter supplied speech at 10, 120 and 230 ms. Only the 90 ms
    // start shares a voiced sample with the first interval. A time range
    // ending exactly at a voiced sample excludes it.
    static func paddedReadings() async throws {
        // A later multiword direction may arrive while a short Stop is
        // held. Both have speech in one onset, even with overlapping padding.
        for decoder in [Decoder.primary, .secondary] {
            for later in ["press up", "press up down", "go faster"] {
                for start in [160, 180, 200] {
                    let t = Trial("later instruction after a pending Stop")
                    try t.speak()
                    func at(_ ms: Int) -> CMTime { t.range.start + CMTime(value: Int64(ms), timescale: 1000) }
                    t.read("stop", from: decoder, final: decoder == .secondary,
                           in: CMTimeRange(start: at(80), end: at(180)))
                    let timer = t.timer
                    t.read(later, final: false, in: CMTimeRange(start: at(start), end: t.range.end))
                    t.close()
                    t.check(t.voice.possibleStop && timer == t.timer, "later speech dismissed Stop")
                    t.finishInput()
                    t.expect(["stop"])
                }
            }
        }
        for rapid in [false, true] {
            for (end, start, shared) in [(200, 90, true), (200, 180, false), (120, 110, false),
                                         (180, 180, false), (150, 200, false)] {
                for decoder in [Decoder.primary, .secondary] {
                    let t = Trial("overlap in silence, revision at \(start) ms by \(decoder)", rapid: rapid)
                    try t.speak()
                    func at(_ ms: Int) -> CMTime { t.range.start + CMTime(value: Int64(ms), timescale: 1000) }
                    let head = CMTimeRange(start: t.range.start, end: at(end))
                    let tail = CMTimeRange(start: at(start), end: t.range.end)
                    t.read("stop", final: false, in: head)
                    let correction = decoder == .primary ? "left" : "stopped"
                    t.read(correction, from: decoder, in: tail)
                    t.close()
                    t.check(t.voice.possibleStop == !shared, "wrong pending Stop after a separate reading")
                    t.expect(shared && decoder == .primary ? ["left"] : [])
                    if !shared { t.read("stop", in: head); t.expect(["stop"]) }
                    t.voice.stop()
                    if rapid {
                        let punctuation = Trial("punctuation at \(start) ms by \(decoder)")
                        try punctuation.speak()
                        punctuation.close()
                        punctuation.read("stop", from: decoder, final: false, in: head)
                        let original = punctuation.timer
                        punctuation.read(".", from: decoder, in: tail)
                        punctuation.check(original?.isCancelled == shared && punctuation.timer != nil,
                                          "only punctuation on the same speech can accelerate a Stop")
                        punctuation.voice.stop()
                    }
                    if !rapid, decoder == .secondary {
                        let prior = Trial("prior compound, provisional Stop at \(start) ms", rapid: false)
                        try prior.speak()
                        prior.read("stopwatch", from: .secondary, in: head)
                        prior.read("stop", final: false, in: tail)
                        prior.check(prior.voice.possibleStop == !shared, "older speech suppressed a later Stop")
                        prior.read("stop", in: tail)
                        prior.expect(["stop"])
                        prior.voice.stop()
                    }
                }
            }
        }
    }

    static func shiftedInterruptions() throws {
        // A stale partial can disagree with a later final yet cover only
        // the previous words. Spelling of apostrophes may differ as well.
        for (prior, other, overlap) in [("driver’s pass", "driver's pass", false),
                                         ("driver’s pass", "driver’s pass", false),
                                         ("driver’s pass", "driver’s pass", true)] {
            for final in [false, true] {
                let t = Trial("later interruption after a broad estimate")
                try t.speak()
                func at(_ ms: Int) -> CMTime { t.range.start + CMTime(value: Int64(ms), timescale: 1000) }
                let head = CMTimeRange(start: at(5), end: at(190))
                let old = CMTimeRange(start: at(0), end: at(overlap ? 231 : 215))
                let next = CMTimeRange(start: at(175), end: t.range.end)
                t.read(prior == other ? "drive to the next stop" : prior, from: .secondary, final: false, in: old)
                t.read(prior, in: head)
                t.read(other, from: .secondary, in: head)
                t.read("stop", final: final, in: next)
                t.check(t.voice.possibleStop == (!overlap && !final), "wrong scope for a later Stop")
                t.expect(!overlap && final ? ["stop"] : [])
                t.voice.stop()
            }
        }
    }

    // Earlier unrelated speech opens the same mute window as buffered
    // later speech. A primary revision still cannot reuse the muted audio.
    static func muteWithPriorSpeech() async throws {
        for rapid in [false, true] {
            for variant in ["same", "first part", "overlap", "quoted", "literal", "repeated", "second mute",
                            "earlier", "later", "another onset", "pending", "provisional", "full mute"] {
                let t = Trial("Mute with earlier speech " + variant, rapid: rapid)
                try t.speak()
                let old = t.range
                if variant == "pending" { t.primary("stop", old, final: false) }
                else { t.primary("go faster", old) }
                t.close()
                var heard = [String]()
                t.voice.onTranscript = { [weak voice = t.voice] text, final in
                    if final { heard.append(text); voice?.stop() }
                }
                try t.speak()
                let cut = t.range.start + CMTime(value: 150, timescale: 1_000)
                let first = CMTimeRange(start: t.range.start, end: cut)
                let second = CMTimeRange(start: cut, end: t.range.end)
                let mute = variant == "full mute" ? "mute" : "stop listening"
                if variant == "provisional" {
                    t.primary(mute, first, final: false)
                    t.read("stop", from: .secondary, in: first)
                } else { t.primary(mute, variant == "full mute" ? t.range : first) }
                let timer = t.muteTimer
                t.check(timer != nil && heard.isEmpty, "missing arbitration")
                switch variant {
                case "earlier": t.primary("stop", old)
                case "later": t.primary("stop", second)
                case "another onset": t.close(); try t.speak(); t.primary("stop", t.range)
                case "overlap": t.primary("stop", t.range)
                case "quoted": t.primary("“Stop”", second)
                case "literal", "pending": t.primary("stop sign", second)
                case "repeated": t.primary(mute, second); t.primary("stop", second)
                case "second mute":
                    t.close(); try t.speak(); t.primary(mute, t.range); t.primary("stop", first)
                case "first part":
                    t.primary("stop", CMTimeRange(start: first.start, duration: CMTime(value: 80, timescale: 1_000)))
                default: t.primary("stop", first)
                }
                let immediate = ["earlier", "later", "another onset", "provisional"].contains(variant)
                if immediate { t.check(heard == ["stop"], "distinct Stop was not synchronous") }
                else { t.check(heard.isEmpty && t.muteTimer == timer, "mute interval changed") }
                t.finishInput()
                await timer?.value
                t.check(heard == [immediate || variant == "pending" ? "stop" : mute], "unexpected control")
            }
        }
    }

    static func bufferedTail() async throws {
        for rapid in [false, true] {
            for command in ["stop listening", "mute"] where !rapid || command != "mute" {
                for variant in ["later", "partial", "secondary", "same audio", "overlap", "late", "again", "quoted", "literal", "restart", "no tail"] {
                    let t = Trial("Shared onset with a later Stop " + variant, rapid: rapid)
                    var heard = [String]()
                    t.voice.onTranscript = { [weak voice = t.voice] text, final in
                        if final { heard.append(text); voice?.stop() }
                    }
                    try t.speak()
                    let cut = t.range.start + CMTime(value: 150, timescale: 1_000)
                    let first = CMTimeRange(start: t.range.start, end: cut)
                    let second = CMTimeRange(start: cut, end: t.range.end)
                    t.primary(command, variant == "no tail" ? t.range : first)
                    let timer = t.muteTimer
                    if variant == "no tail" {
                        t.check(timer == nil && heard == [command], "a complete mute must remain immediate")
                        continue
                    }
                    t.check(timer != nil && heard.isEmpty, "the next buffered final lost its chance")
                    t.check(t.voice.blocksInput(duringDirections: true), "direction input escaped a pending mute")
                    switch variant {
                    case "later": t.primary("stop", second)
                    case "partial": t.primary("stop", second, final: false)
                    case "secondary": t.read("stop", from: .secondary, in: second)
                    case "same audio": t.primary("stop", first)
                    case "again": t.primary(command, second); t.primary("stop", second)
                    case "literal": t.primary("stop sign", second)
                    case "quoted": t.primary("“Stop”", second)
                    case "overlap": t.primary("stop", t.range)
                    case "restart": t.restart()
                    default: break
                    }
                    await timer?.value
                    if variant == "late" { t.primary("stop", second) }
                    let expected = variant == "restart" ? [] : [variant == "later" ? "stop" : command]
                    t.check(heard == expected, "expected \(expected), heard \(heard)")
                }
            }
        }
    }

    static func rapidCorrections() throws {
        let body = "type Budget: North, left!"
        let instruction = "Friday, actually " + body
        for scenario in ["primary", "agreement", "idle", "ended", "partial", "secondary", "clipped",
                         "quote", "ambient", "conflict", "late conflict", "typed", "stop", "mute"] {
            let trial = Trial("addressed correction \(scenario)")
            var active = scenario != "idle"
            var delivered = [String]()
            var bound = false
            trial.voice.hasActiveWork = { active }
            trial.voice.onCorrection = { text in
                precondition(bound, "The direction onset was discarded before the correction was delivered")
                delivered.append(text)
            }
            trial.voice.onRapidOnset = { onset, _ in bound = onset != nil }
            try trial.speak()
            let late = CMTimeRange(start: trial.range.start + CMTime(value: 15, timescale: 100), end: trial.range.end)
            switch scenario {
            case "agreement": trial.read(instruction, from: .secondary)
            case "conflict": trial.read("Friday, actually type Budget: South, left!", from: .secondary)
            case "typed": trial.voice.discardCurrentSpeech()
            default: break
            }
            let text = scenario == "quote" ? "“" + instruction + "”" :
                scenario == "ambient" ? "I told Friday, actually " + body : instruction
            trial.read(text, from: scenario == "secondary" ? .secondary : .primary,
                       final: scenario != "partial", in: scenario == "clipped" ? late : trial.range)
            precondition(delivered.isEmpty)
            if scenario == "ended" { active = false }
            if scenario == "late conflict" { trial.read("Friday, actually type Budget: South, left!", from: .secondary) }
            if scenario == "stop" { trial.read("Friday, actually Stop") }
            if scenario == "mute" { trial.read("Friday, actually stop listening") }
            trial.close()
            let expected = scenario == "primary" || scenario == "agreement" ? [body] : []
            if !expected.isEmpty { trial.read(text) }
            precondition(delivered == expected, "Incorrect correction delivery: \(scenario)")
            trial.expect(scenario == "stop" ? ["stop"] : scenario == "mute" ? ["stop listening"] : [])
        }
    }

    static func main() async throws {
        try await muteWithPriorSpeech()
        try await bufferedTail()
        try shiftedInterruptions()
        try await paddedReadings()
        try await Voice.checkQueuedReadings()
        try await Voice.checkQueuedWorkControls()
        Voice.checkListenerEnd()
        try await Voice.checkBufferPressure()
        try await Voice.checkCaptureTime()
        try Voice.checkTypedPace()
        try Voice.checkPaddedPacket()
        try await Voice.checkQuotedOrdinaryControls()
        try Voice.checkQuietBoundary()
        try Voice.checkEarlyQuietFinal()
        try Voice.checkQuietInterruptions()
        try await Voice.checkSecondaryLoss()
        try await clippedWithPadding()
        try await clippedInterruptions()
        for rapid in [false, true] {
            try await handoff(rapid: rapid)
            try await emergency(rapid: rapid)
            try await cancellation(rapid: rapid)
            try await revisionWindow(rapid: rapid)
            for muteFirst in [false, true] {
                try await provisionalStop(rapid: rapid, muteFirst: muteFirst)
                try await separateInterruptions(rapid: rapid, muteFirst: muteFirst)
            }
            try await bufferedMute(rapid: rapid)
            try queued(rapid: rapid)
            try interleavings(rapid: rapid)
        }
        try rapidPacing()
        try rapidContinuation()
        try rapidCommandScope()
        try rapidLists()
        try rapidHandoff()
        try rapidCorrections()
        try rapidScreenQuestions()
        try rapidOnsets()
        try directions()
        try latePrimary()
        try clarification()
        try dictationIntervals()
        try ordinaryIntervals()
        try discardedPrefix()
        print("Voice decisions passed \(Trial.scenarios) scenarios and \(Trial.assertions) assertions.")
    }
}
