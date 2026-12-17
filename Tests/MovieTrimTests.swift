import AVFoundation
import CryptoKit
import Darwin
import Foundation

@main struct MovieTrimTests {
    static func make(_ url: URL, seconds: Int = 4, width: Int = 320, height: Int = 180,
                     container: AVFileType = .mov, orientation: CGAffineTransform? = nil,
                     colored: Bool = false, numbered: Bool = false) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: container)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        if let orientation { input.transform = orientation }
        let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: nil)
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        for n in 0..<(seconds * 30) {
            var frame: CVPixelBuffer?
            precondition(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &frame) == kCVReturnSuccess)
            let image = frame!
            CVPixelBufferLockBaseAddress(image, [])
            let p = CVPixelBufferGetBaseAddress(image)!
            let gray = UInt8(32 + (n / 30 % 4) * 56)
            for y in 0..<height {
                let row = p + y * CVPixelBufferGetBytesPerRow(image)
                memset(row, Int32(gray), width * 4)
                // Encode an exact seven-bit source frame number in broad stripes.
                if numbered {
                    for bit in 0..<7 {
                        memset(row + bit * (width / 8) * 4, n & (1 << bit) == 0 ? 20 : 230, (width / 8) * 4)
                    }
                }
                // Mark one quadrant so a flipped or rotated frame cannot pass on dimensions alone.
                if orientation != nil && y < height / 2 { memset(row, 240, width * 2) }
                if colored && (3 * height / 8..<5 * height / 8).contains(y) {
                    let pixels = row.assumingMemoryBound(to: UInt8.self)
                    for x in 3 * width / 8..<5 * width / 8 {
                        pixels[4 * x] = 36
                        pixels[4 * x + 1] = 78
                        pixels[4 * x + 2] = 218
                        pixels[4 * x + 3] = 255
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(image, [])
            // The async writer can stall indefinitely under backpressure.
            // Retry only a refused frame and keep its original timestamp.
            let sample = CVReadOnlyPixelBuffer(unsafeBuffer: image)
            let time = CMTime(value: Int64(n), timescale: 30)
            let deadline = ContinuousClock.now + .seconds(2)
            while try !receiver.appendImmediately(sample, with: time) {
                guard ContinuousClock.now < deadline else {
                    writer.cancelWriting()
                    throw Problem.assertion("fixture writer stalled at frame \(n)")
                }
                try await Task.sleep(for: .milliseconds(1))
            }
        }
        writer.endSession(atSourceTime: CMTime(value: Int64(seconds), timescale: 1))
        receiver.finish()
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }

    // A synthetic, silent-to-the-room 440 Hz track. No microphone or player.
    static func withAudio(_ input: URL, _ output: URL, picture: [Range<Double>] = [0..<4],
                          levels: [Float] = [0.1]) async throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: UInt32(levels.count))!
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4 * 44_100)!
        b.frameLength = b.frameCapacity
        for (channel, level) in levels.enumerated() {
            for n in 0..<Int(b.frameLength) {
                b.floatChannelData![channel][n] = level * sin(Float(n) * (440 + 220 * Float(channel)) * 2 * .pi / 44_100)
            }
        }
        let url = input.deletingLastPathComponent().appendingPathComponent("signal.caf")
        let writer = try AVAudioFile(forWriting: url, settings: format.settings)
        try writer.write(from: b)
        writer.close()
        let composition = AVMutableComposition()
        for (file, kind) in [(input, AVMediaType.video), (url, AVMediaType.audio)] {
            let item = AVURLAsset(url: file)
            defer { withExtendedLifetime(item) {} }
            let track = try await item.loadTracks(withMediaType: kind).first!
            let dst = composition.addMutableTrack(withMediaType: kind, preferredTrackID: kCMPersistentTrackID_Invalid)!
            for part in kind == .video ? picture : [0..<4] {
                let range = CMTimeRange(start: CMTime(seconds: part.lowerBound, preferredTimescale: 600),
                                        end: CMTime(seconds: part.upperBound, preferredTimescale: 600))
                try dst.insertTimeRange(range, of: track, at: range.start)
            }
        }
        let preset = picture == [0..<4] ? AVAssetExportPresetHighestQuality : AVAssetExportPresetPassthrough
        let export = AVAssetExportSession(asset: composition, presetName: preset)!
        try await export.export(to: output, as: .mov)
    }

    static func verify(_ url: URL, audio: Bool) async throws {
        let asset = AVURLAsset(url: url)
        let audios = try await asset.loadTracks(withMediaType: .audio)
        precondition(audios.count == (audio ? 1 : 0))
        if let sound = audios.first {
            let duration = try await sound.load(.timeRange).duration.seconds
            precondition(abs(duration - 1.5) <= 0.05)
        }
        // This synthetic source changes brightness once per second. Check
        // compressed timestamps as well as the decoded frames. An edit
        // list with unselected preroll can look correct during playback.
        let video = try await asset.loadTracks(withMediaType: .video).first!
        let reader = try AVAssetReader(asset: asset)
        let frames = reader.outputProvider(for: AVAssetReaderTrackOutput(track: video, outputSettings: nil))
        try reader.start()
        var timestamps = [Double]()
        while let sample = try await frames.next() {
            if sample.sampleCount > 0 { timestamps.append(sample.presentationTimeStamp.seconds) }
        }
        try ensure(!timestamps.isEmpty && timestamps.allSatisfy { (0...1.5).contains($0) }, "unselected video samples")
        if let sound = audios.first {
            try ensure(try await audioPeak(asset, track: sound) > 800, "decoded audio missing")
        }
        print("Compressed video timestamps", timestamps.min()!, timestamps.max()!)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
        for (millis, level) in [(50, 88), (650, 88), (850, 144), (1450, 144)] {
            let (image, time) = try await generator.image(at: CMTime(value: Int64(millis), timescale: 1000))
            precondition(abs(time.seconds - Double(millis)/1000) <= 0.04)
            var gray: UInt8 = 0
            withUnsafeMutableBytes(of: &gray) { b in
                let context = CGContext(data: b.baseAddress!, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
                                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
                context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            guard abs(Int(gray) - level) < 22 else { throw Problem.badFrame(Int(gray), level) }
        }
    }

    static func audioPeak(_ asset: AVURLAsset, track: AVAssetTrack) async throws -> Int {
        try await audioPeaks(asset, track: track).max() ?? 0
    }

    static func audioPeaks(_ asset: AVURLAsset, track: AVAssetTrack) async throws -> [Int] {
        let decoder = try AVAssetReader(asset: asset)
        let pcm = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: true
        ])
        let samples = decoder.outputProvider(for: pcm)
        try decoder.start()
        var peaks = [Int]()
        while let sample = try await samples.next() {
            if sample.sampleCount == 0 { continue }
            let next = try sample.withUnsafeSampleBuffer { buffer in
                try buffer.withAudioBufferList { list, _ in
                    list.map { part in
                        guard let data = part.mData else { return 0 }
                        let values = UnsafeRawBufferPointer(start: data, count: Int(part.mDataByteSize))
                        return values.bindMemory(to: Int16.self).reduce(0) { max($0, abs(Int($1))) }
                    }
                }
            }
            if peaks.isEmpty { peaks = next }
            else {
                try ensure(peaks.count == next.count, "channel layout changed during decode")
                peaks = zip(peaks, next).map { max($0, $1) }
            }
        }
        return peaks
    }

    static func editedClip(_ folder: URL, silent: URL, sound: URL, volumeReference: URL) async throws {
        let colored = folder.appendingPathComponent("colored.mov")
        let zoomed = folder.appendingPathComponent("zoomed.mov")
        let adjusted = folder.appendingPathComponent("adjusted.mov")
        let quieter = folder.appendingPathComponent("quieter.mov")
        let brighter = folder.appendingPathComponent("brighter.mov")
        let darker = folder.appendingPathComponent("darker.mov")
        let sideways = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 180, ty: 0)
        try await make(colored, orientation: sideways, colored: true)
        let original = try digest(colored)
        let start = ProcessInfo.processInfo.systemUptime
        _ = try await MovieTrim.export(.init(colored), from: 1.25, to: 2.75, output: zoomed,
                                       adjustments: .init(zoom: 2)!)
        let zoomMS = ms(start)
        _ = try await MovieTrim.export(.init(colored), from: 1.25, to: 2.75, output: adjusted,
                                       adjustments: .init(saturation: 0, zoom: 2)!)
        let bothMS = ms(start) - zoomMS
        _ = try await MovieTrim.export(.init(colored), from: 1.25, to: 2.75, output: brighter,
                                       adjustments: .init(saturation: 0, zoom: 2, exposure: 1)!)
        _ = try await MovieTrim.export(.init(colored), from: 1.25, to: 2.75, output: darker,
                                       adjustments: .init(saturation: 0, zoom: 2, exposure: -1)!)
        _ = try await MovieTrim.export(.init(sound), from: 1.25, to: 2.75, output: quieter,
                                       adjustments: .init(volume: 0.5)!)
        func frame(_ file: URL, _ second: Double) async throws -> CGImage {
            let reader = AVAssetImageGenerator(asset: AVURLAsset(url: file))
            reader.appliesPreferredTrackTransform = true
            reader.requestedTimeToleranceBefore = .zero
            reader.requestedTimeToleranceAfter = .zero
            let image = try await reader.image(at: CMTime(seconds: second, preferredTimescale: 600)).image
            try ensure(image.width == 180 && image.height == 320, "edited orientation")
            return image
        }
        func rgb(_ image: CGImage, x: Double, y: Double) -> [Int] {
            let pixel = image.cropping(to: CGRect(x: Int(x * Double(image.width)), y: Int(y * Double(image.height)),
                                                   width: 1, height: 1))!
            var samples = [UInt8](repeating: 0, count: 4)
            samples.withUnsafeMutableBytes { data in
                let context = CGContext(data: data.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                        bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            return samples.prefix(3).map(Int.init)
        }
        func chroma(_ image: CGImage, x: Double, y: Double) -> Int {
            let levels = rgb(image, x: x, y: y)
            return levels.max()! - levels.min()!
        }
        let sourceFrame = try await frame(colored, 1.75)
        let largerFrame = try await frame(zoomed, 0.5)
        let grayFrame = try await frame(adjusted, 0.5)
        try ensure(chroma(sourceFrame, x: 0.5, y: 0.5) > 80 && chroma(sourceFrame, x: 0.7, y: 0.5) < 10,
                   "colored source patch")
        try ensure(chroma(largerFrame, x: 0.7, y: 0.5) > 80 && chroma(largerFrame, x: 0.85, y: 0.5) < 10,
                   "centered zoom")
        try ensure(chroma(grayFrame, x: 0.5, y: 0.5) < 10 && chroma(grayFrame, x: 0.7, y: 0.5) < 10,
                   "desaturation after zoom")
        let brightFrame = try await frame(brighter, 0.5), darkFrame = try await frame(darker, 0.5)
        let exposureSamples = [darkFrame, grayFrame, brightFrame].map {
            rgb($0, x: 0.5, y: 0.5).reduce(0, +) / 3
        }
        try ensure(exposureSamples[0] + 15 < exposureSamples[1] && exposureSamples[1] + 20 < exposureSamples[2],
                   "positive and negative exposure: \(exposureSamples)")
        func peak(_ url: URL) async throws -> Int {
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            try ensure(tracks.count == 1, "edited audio attached")
            return try await audioPeak(asset, track: tracks[0])
        }
        let expectedPeak = try await peak(volumeReference)
        let editedPeak = try await peak(quieter)
        let ratio = Double(editedPeak) / Double(expectedPeak)
        try ensure((0.43...0.57).contains(ratio), "attenuated output")
        let missing = folder.appendingPathComponent("missing-audio.mov")
        do {
            _ = try await MovieTrim.export(.init(silent), from: 1.25, to: 2.75, output: missing,
                                           adjustments: .init(volume: 0)!)
            throw Problem.assertion("volume on a silent clip")
        } catch MovieTrim.Failure.missingAudio {}
        try ensure(!FileManager.default.fileExists(atPath: missing.path) && digest(colored) == original,
                   "no silent export and original picture preserved")
        print("Edited a portrait clip: zoom \(zoomMS) ms, saturation and zoom \(bothMS) ms, volume peak ratio \(ratio)")
        print("Edited frame lightness at -1, 0 and +1 EV: \(exposureSamples)")
    }

    static func audioGain(_ folder: URL, silent: URL, mono: URL) async throws {
        let stereo = folder.appendingPathComponent("stereo.mov")
        try await withAudio(silent, stereo, levels: [0.18, 0.08])
        for (name, input, adjustment, expected) in [("mono", mono, "volume 200%", 2.0),
                                                    ("stereo", stereo, "gain +3 dB", pow(10.0, 0.15))] {
            let initial = try digest(input)
            let plain = folder.appendingPathComponent("\(name)-standard.mov")
            let adjusted = folder.appendingPathComponent("\(name)-amplified.mov")
            guard let command = TrimCommand("/trim 0:01.25 0:02.75 with " + adjustment)
            else { throw Problem.assertion("gain command") }
            _ = try await MovieTrim.export(.init(input), from: command.start, to: command.end, output: plain)
            _ = try await MovieTrim.export(.init(input), from: command.start, to: command.end, output: adjusted,
                                           adjustments: command.adjustments)
            func read(_ url: URL) async throws -> [Int] {
                let asset = AVURLAsset(url: url)
                let track = try await asset.loadTracks(withMediaType: .audio)[0]
                return try await audioPeaks(asset, track: track)
            }
            let standard = try await read(plain), amplified = try await read(adjusted)
            try ensure(standard.count == (name == "mono" ? 1 : 2) && standard.count == amplified.count &&
                       standard.allSatisfy { $0 > 800 }, "decoded gain channels")
            let ratios = zip(standard, amplified).map { Double($1) / Double($0) }
            try ensure(ratios.allSatisfy { abs($0 - expected) < 0.14 }, "amplified samples \(ratios)")
            try ensure(try digest(input) == initial, "gain source changed")
            try await verify(adjusted, audio: true)
            print("Decoded \(name) audio gain ratios \(ratios)")
        }
    }

    static func orientedFrame(_ file: URL, at seconds: Double, size: CGSize) async throws -> [Int] {
        let reader = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        reader.appliesPreferredTrackTransform = true
        reader.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
        reader.requestedTimeToleranceAfter = reader.requestedTimeToleranceBefore
        let (image, _) = try await reader.image(at: CMTime(seconds: seconds, preferredTimescale: 600))
        try ensure(CGSize(width: image.width, height: image.height) == size, "frame orientation")
        var samples = [UInt8](repeating: 0, count: 16)
        samples.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: 4, height: 4, bitsPerComponent: 8,
                                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        try ensure(Int(samples.max()!) - Int(samples.min()!) > 55, "missing quadrant")
        return samples.map(Int.init)
    }

    static func orientations(in folder: URL) async throws {
        let transforms = [CGAffineTransform.identity,
                          CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 180, ty: 0),
                          CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 320),
                          CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 320, ty: 180)]
        for (ext, format) in [("mov", AVFileType.mov), ("mp4", .mp4), ("m4v", .m4v)] {
            for (i, transform) in transforms.enumerated() {
                let input = folder.appendingPathComponent("source-\(i).\(ext)")
                let output = folder.appendingPathComponent("result-\(i)-\(ext).mov")
                try await make(input, container: format, orientation: transform)
                let initial = try digest(input)
                let size = CGRect(x: 0, y: 0, width: 320, height: 180).applying(transform).size
                let duration = try await MovieTrim.export(.init(input), from: 1.25, to: 2.75, output: output)
                try ensure(abs(duration - 1.5) <= 0.05, "rotated duration")
                for t in [0.05, 0.65, 0.85, 1.45] {
                    let source = try await orientedFrame(input, at: 1.25 + t, size: size)
                    let clip = try await orientedFrame(output, at: t, size: size)
                    try ensure(zip(source, clip).allSatisfy { abs($0 - $1) <= 14 }, "rotated pixels")
                }
                if ext == "mov", i == 1 {
                    let joined = folder.appendingPathComponent("portrait-joined.mov")
                    _ = try await MovieTrim.export(.init(input), from: 0.8, to: 2.2, output: joined, removing: true)
                    for t in [0.3, 1.2] {
                        let source = try await orientedFrame(input, at: t < 0.8 ? t : 1.4 + t, size: size)
                        let clip = try await orientedFrame(joined, at: t, size: size)
                        try ensure(zip(source, clip).allSatisfy { abs($0 - $1) <= 14 }, "portrait join")
                    }
                    print("Portrait join matched both source sections")
                }
                try ensure(try digest(input) == initial, "rotated source changed")
            }
            print(ext, "four orientations and 16 decoded frame pairs matched")
        }
    }

    enum Problem: Error { case badFrame(Int,Int), assertion(String) }
    static func ensure(_ ok: Bool, _ name: String) throws { if !ok { throw Problem.assertion(name) } }
    static func ms(_ start: TimeInterval) -> Int { Int((ProcessInfo.processInfo.systemUptime - start)*1000) }
    static func digest(_ file: URL) throws -> SHA256.Digest { SHA256.hash(data: try Data(contentsOf: file)) }

    static func interiorCut(in folder: URL) async throws {
        guard let cut = TrimCommand("/trim remove 0.8 0:02.2"), cut.removing,
              cut.start == 0.8, cut.end == 2.2, TrimCommand("/trim 1 3")?.removing == false,
              TrimCommand("Keep from one to three seconds of this clip")?.removing == false
        else { throw Problem.assertion("interior cut parsing") }
        for bad in ["/trim remove 0 2", "/trim remove 1 1", "/trim remove 1 3 filename.mov"] {
            try ensure(TrimCommand.claims(bad) && TrimCommand(bad) == nil, "invalid cut must stay local")
        }
        let silent = folder.appendingPathComponent("numbered.mov")
        let sound = folder.appendingPathComponent("numbered-audio.mov")
        try await make(silent, numbered: true)
        try await withAudio(silent, sound)
        for input in [silent, sound] {
            let output = folder.appendingPathComponent("joined-" + input.lastPathComponent)
            let before = try digest(input)
            let selection = try MovieTrim.Source(input)
            for (start, end) in [(0.0, 1.0), (1.0, 4.0)] {
                do {
                    _ = try await MovieTrim.export(selection, from: start, to: end, output: output, removing: true)
                    throw Problem.assertion("empty retained section")
                } catch MovieTrim.Failure.invalidRange {}
            }
            let duration = try await MovieTrim.export(selection, from: cut.start, to: cut.end, output: output,
                                                      adjustments: cut.adjustments, removing: cut.removing)
            try ensure(abs(duration - 2.6) < 0.001, "wrong joined duration")
            let asset = AVURLAsset(url: output)
            if input == sound {
                let audio = try await asset.loadTracks(withMediaType: .audio).first!
                try ensure(try await audioPeak(asset, track: audio) > 800, "missing joined audio")
            }
            let video = try await asset.loadTracks(withMediaType: .video).first!
            let reader = try AVAssetReader(asset: asset)
            let frames = reader.outputProvider(for: AVAssetReaderTrackOutput(track: video, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]))
            try reader.start()
            var n = 0
            while let frame = try await frames.next() {
                if frame.sampleCount == 0 { continue }
                let expected = n < 24 ? n : n + 42
                let actual = try frame.withUnsafeSampleBuffer { sample -> Int in
                    guard let image = CMSampleBufferGetImageBuffer(sample) else { throw Problem.assertion("missing frame") }
                    CVPixelBufferLockBaseAddress(image, .readOnly)
                    defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
                    let row = CVPixelBufferGetBaseAddress(image)! + CVPixelBufferGetHeight(image) / 2 * CVPixelBufferGetBytesPerRow(image)
                    let pixels = row.assumingMemoryBound(to: UInt8.self)
                    var id = 0
                    for bit in 0..<7 where pixels[(bit * 2 + 1) * CVPixelBufferGetWidth(image) / 16 * 4] > 128 {
                        id |= 1 << bit
                    }
                    return id
                }
                try ensure(frame.presentationTimeStamp == CMTime(value: Int64(n), timescale: 30),
                           "frame \(n) presented at \(frame.presentationTimeStamp.seconds)")
                try ensure(actual == expected, "frame \(n) expected \(expected) got \(actual)")
                n += 1
            }
            try ensure(n == 78, "missing or extra frames")
            try ensure(try digest(input) == before, "interior cut modified original")
            print("Interior cut, audio", input == sound, "78 exact frames 0...23 then 66...119 with 30 Hz timestamps")
        }
    }

    static func run() async throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: folder) }
        func at(_ name: String) -> URL { folder.appendingPathComponent(name) }
        let input = at("input.mov"), sound = at("sound.mov"), output = at("clip.mov")
        print("Generating H.264 fixture")
        try await make(input)
        print("Generating audio fixture")
        try await withAudio(input, sound)
        let before = try digest(input), soundBefore = try digest(sound)
        guard let range = TrimCommand("/trim 0:01.25 0:02.75") else { throw Problem.assertion("elapsed time range") }
        try ensure(range.start == 1.25 && range.end == 2.75, "elapsed times")
        for audio in [false, true] {
            let start = ProcessInfo.processInfo.systemUptime
            let to = audio ? at("with-sound.mov") : output
            let d = try await MovieTrim.export(.init(audio ? sound : input), from: range.start, to: range.end, output: to)
            let elapsed = ms(start)
            try ensure(abs(d - 1.5) < 0.05, "export duration")
            try await verify(to, audio: audio)
            print("Trim from 0:01.25 to 0:02.75, audio", audio, "duration", d, "export_ms", elapsed, "4 decoded frames correct")
        }
        try await interiorCut(in: folder)
        try await editedClip(folder, silent: input, sound: sound, volumeReference: at("with-sound.mov"))
        try await audioGain(folder, silent: input, mono: sound)
        // Sound continues through a delayed picture, an empty edit and the
        // audio-only tail. Reject gaps before export can synthesize a frame.
        let gaps = at("gaps.mov")
        try await withAudio(input, gaps, picture: [0.5..<1.5, 2.5..<3.5])
        let untouched = try digest(gaps)
        let gapFile = at("gap-output.mov")
        for (start, end) in [(0.1, 0.4), (0.2, 1.0), (1.25, 2.75), (1.8, 2.3), (3.0, 3.9), (3.6, 3.9)] {
            do {
                _ = try await MovieTrim.export(.init(gaps), from: start, to: end, output: gapFile)
                throw Problem.assertion("audio-only interval saved")
            } catch MovieTrim.Failure.invalidRange {}
            try ensure(!fm.fileExists(atPath: gapFile.path), "unexpected video output")
        }
        for start in [0.5, 2.5] {
            let target = at("valid-\(start).mov")
            let valid = try await MovieTrim.export(.init(gaps), from: start, to: start + 1, output: target)
            try ensure(abs(valid - 1) <= 0.05, "exact media boundaries")
        }
        try ensure(try digest(gaps) == untouched, "gapped source changed")
        print("Six uncovered intervals rejected and both exact picture intervals exported")
        try await orientations(in: folder)
        let prior = try digest(output)
        let alias = at("alias.mov")
        try fm.createSymbolicLink(at: alias, withDestinationURL: input)
        let other = at("other.mov")
        // A replacement while the destination panel is open must fail
        // even if it has the same content, size and modification time.
        let selected = at("selected.mov")
        try fm.copyItem(at: input, to: selected)
        let selection = try MovieTrim.Source(selected)
        try fm.moveItem(at: selected, to: at("original.mov"))
        try fm.copyItem(at: input, to: selected)
        do {
            _ = try await MovieTrim.export(selection, from: 1, to: 3, output: other)
            throw Problem.assertion("source replaced between selections")
        } catch MovieTrim.Failure.changed {}
        try ensure(!fm.fileExists(atPath: other.path), "unexpected clip from replacement")
        // A file panel can report the physical name of a temporary folder.
        // Check both paths before exporting, including a symlinked parent.
        guard let resolved = realpath(input.path, nil) else { throw Problem.assertion("physical input") }
        defer { free(resolved) }
        let physical = URL(fileURLWithPath: String(cString: resolved))
        let linked = at("linked")
        try fm.createSymbolicLink(at: linked, withDestinationURL: folder)
        let target = physical.deletingLastPathComponent().appendingPathComponent("physical.mov")
        _ = try await MovieTrim.export(.init(physical), from: 1, to: 3, output: target)
        try ensure(fm.fileExists(atPath: target.path), "physical output missing")
        for (src, dst) in [(linked.appendingPathComponent("input.mov"), other),
                           (input, linked.appendingPathComponent("other.mov"))] {
            do {
                _ = try await MovieTrim.export(.init(src), from: 1, to: 3, output: dst)
                throw Problem.assertion("symlinked parent accepted")
            } catch MovieTrim.Failure.invalidFile {}
        }
        for (src, dest, start, end) in [(input, input, 0.0, 1.0), (input, output, 0, 1), (input, other, -1, 2),
            (input, other, 0, 5), (input, other, .nan, 2), (input, other, 0, .infinity),
            (input, other, 1, 1), (input, other, 2, 1), (alias, other, 0, 1), (input, at("test.mp4"), 0, 1)] {
            do {
                _ = try await MovieTrim.export(.init(src), from: start, to: end, output: dest)
                throw Problem.assertion("invalid selection accepted")
            } catch is MovieTrim.Failure {}
        }
        try ensure(try digest(output) == prior && !fm.fileExists(atPath: other.path), "collision")
        print("10 invalid selections refused")
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await MovieTrim.export(.init(input), from: 0, to: 1, output: other)
        }
        do { _ = try await cancelled.value; throw Problem.assertion("cancelled start") }
        catch is CancellationError {}
        let long = at("long.mov")
        print("Generating longer fixture for cancellation")
        try await make(long, seconds: 10, width: 960, height: 540)
        let pristine = try digest(long)
        for op in ["cancel", "collision", "replace", "move", "move-cancel"] {
            print("Checking", op)
            let destination = at("destination-" + op)
            try fm.createDirectory(at: destination, withIntermediateDirectories: false)
            let race = destination.appendingPathComponent("clip.mov")
            let (stages, sink) = AsyncStream<URL>.makeStream()
            let running = Task {
                defer { sink.finish() }
                return try await MovieTrim.export(.init(long), from: 0.25, to: 9.75, output: race) { sink.yield($0) }
            }
            var iterator = stages.makeAsyncIterator()
            guard let file = await iterator.next() else { throw Problem.assertion("no stage") }
            let stage = file.deletingLastPathComponent()
            let began = ProcessInfo.processInfo.systemUptime
            var observed = false
            repeat {
                if ms(began) >= 60, fm.fileExists(atPath: file.path) {
                    observed = true
                    break
                }
                try await Task.sleep(for: .milliseconds(2))
            } while ms(began) < 3000 && !fm.fileExists(atPath: race.path)
            if !observed { running.cancel(); _ = try? await running.value; throw Problem.assertion("no stage") }
            let action = ProcessInfo.processInfo.systemUptime
            let moved = at("moved-" + op)
            let marker = destination.appendingPathComponent(stage.lastPathComponent).appendingPathComponent(file.lastPathComponent)
            switch op {
            case "move", "move-cancel":
                try fm.moveItem(at: destination, to: moved)
                try fm.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data([1,2,3]).write(to: marker, options: .withoutOverwriting)
                if op == "move-cancel" { running.cancel() }
            case "cancel": running.cancel()
            case "collision": try Data([7,4,1]).write(to: race, options: .withoutOverwriting)
            default:
                try fm.moveItem(at: long, to: at("moved.mov"))
                try fm.copyItem(at: at("moved.mov"), to: long)
            }
            do { _ = try await running.value; throw Problem.assertion("unexpected publication") }
            catch is CancellationError where op == "cancel" || op == "move-cancel" {}
            catch MovieTrim.Failure.destinationExists where op == "collision" {}
            catch MovieTrim.Failure.changed where op == "replace" || op == "move" {}
            try ensure(!fm.fileExists(atPath: stage.path), "removed stage")
            if op.hasPrefix("move") {
                try ensure(try fm.contentsOfDirectory(atPath: moved.path).isEmpty, "residue in moved destination")
                try ensure(try Data(contentsOf: marker) == Data([1,2,3]), "replacement changed")
            }
            if op == "collision" { try ensure(try Data(contentsOf: race) == Data([7,4,1]), "collision file") }
            else { try ensure(!fm.fileExists(atPath: race.path), "unexpected output") }
            print(op, "after real stage", ms(action), "ms, no leaked stage or replacement")
        }
        try ensure(try digest(input) == before && digest(sound) == soundBefore && digest(long) == pristine, "source hashes")
        print("All source hashes preserved")
    }
    static func main() async {
        setbuf(stdout, nil)
        alarm(30) // Bound test time even if the local codec service stalls.
        do { try await run() }
        catch { print("Movie trim failed", (error as NSError).domain, (error as NSError).code); exit(1) }
    }
}
