import AVFoundation
import CoreImage
import Darwin
import Foundation
import MediaToolbox
import Synchronization

/// One explicit source selection, a half-open interval in seconds and a new local destination.
/// Never accepts planner actions, aliases, external media references or replacement writes.
enum MovieTrim {
    enum Failure: Error {
        case invalidFile, invalidRange, unsupported, missingAudio, audioGain, changed, destinationExists, verification, publish
    }

    struct Adjustments: Sendable, Equatable {
        let saturation: Double?
        let zoom: Double?
        let volume: Double?
        let exposure: Double?

        static let none = Adjustments()!

        init?(saturation: Double? = nil, zoom: Double? = nil, volume: Double? = nil, exposure: Double? = nil) {
            guard saturation.map({ (0...2).contains($0) }) != false,
                  zoom.map({ (1...3).contains($0) }) != false,
                  volume.map({ (0...4).contains($0) }) != false,
                  exposure.map({ (-10...10).contains($0) }) != false else { return nil }
            self.saturation = saturation
            self.zoom = zoom
            self.volume = volume
            self.exposure = exposure
        }

        fileprivate func composition(for source: AVAsset) async throws -> AVVideoComposition {
            let saturation = saturation ?? 1
            let zoom = zoom ?? 1
            let exposure = exposure ?? 0
            guard saturation != 1 || zoom != 1 || exposure != 0 else {
                return AVVideoComposition(configuration: try await AVVideoComposition.Configuration(for: source))
            }
            return try await AVVideoComposition(applyingFiltersTo: source) { frame in
                let extent = frame.sourceImage.extent
                guard !extent.isEmpty, !extent.isInfinite, !extent.isNull else { throw Failure.verification }
                var image = frame.sourceImage
                if exposure != 0 {
                    image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: exposure])
                }
                if saturation != 1 {
                    image = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: saturation])
                }
                if zoom != 1 {
                    let centered = CGAffineTransform(a: zoom, b: 0, c: 0, d: zoom,
                         tx: (1 - zoom) * extent.midX, ty: (1 - zoom) * extent.midY)
                    image = image.transformed(by: centered)
                }
                return AVCIImageFilteringResult(resultImage: image.cropped(to: extent), ciContext: nil)
            }
        }
    }

    // AVMutableAudioMixInputParameters limits its own volume to 100%.
    // Boost decoded audio in the export pipeline and require evidence it ran.
    private final class Gain {
        let factor: Float
        let prepared = Atomic(false)
        let processed = Atomic(false)
        let failed = Atomic(false)

        init(_ factor: Double) { self.factor = Float(factor) }

        func tap() throws -> MTAudioProcessingTap {
            var callbacks = MTAudioProcessingTapCallbacks(version: kMTAudioProcessingTapCallbacksVersion_0,
                clientInfo: Unmanaged.passUnretained(self).toOpaque(), init: { _, info, storage in
                    if let info {
                        _ = Unmanaged<Gain>.fromOpaque(info).retain()
                        storage.pointee = info
                    }
                }, finalize: { tap in
                    Unmanaged<Gain>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
                }, prepare: { tap, _, format in
                    let state = Unmanaged<Gain>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                    let f = format.pointee
                    let flags = f.mFormatFlags
                    let channels = flags & kAudioFormatFlagIsNonInterleaved != 0 ? 1 : UInt64(f.mChannelsPerFrame)
                    let valid = f.mFormatID == kAudioFormatLinearPCM && flags & kAudioFormatFlagIsFloat != 0
                        && flags & kAudioFormatFlagIsBigEndian == 0 && f.mBitsPerChannel == 32
                        && f.mChannelsPerFrame > 0 && UInt64(f.mBytesPerFrame) == channels * 4
                    state.prepared.store(valid, ordering: .relaxed)
                    if !valid { state.failed.store(true, ordering: .relaxed) }
                }, unprepare: nil, process: { tap, frames, _, buffers, written, flags in
                    let state = Unmanaged<Gain>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                    let status = MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flags, nil, written)
                    guard status == noErr, written.pointee >= 0, written.pointee <= frames else {
                        written.pointee = 0
                        state.failed.store(true, ordering: .relaxed)
                        return
                    }
                    if written.pointee > 0 { state.apply(to: buffers, frames: written.pointee) }
                })
            var tap: MTAudioProcessingTap?
            guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks,
                        kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr,
                  let tap else { throw Failure.audioGain }
            return tap
        }

        private func apply(to buffers: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
            guard prepared.load(ordering: .relaxed), buffers.pointee.mNumberBuffers > 0 else {
                failed.store(true, ordering: .relaxed)
                return
            }
            for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
                let (count, overflow) = frames.multipliedReportingOverflow(by: Int(buffer.mNumberChannels))
                guard !overflow, count > 0, count <= Int(buffer.mDataByteSize) / MemoryLayout<Float>.stride,
                      let memory = buffer.mData else {
                    failed.store(true, ordering: .relaxed)
                    return
                }
                let samples = memory.assumingMemoryBound(to: Float.self)
                for index in 0..<count {
                    let sample = samples[index] * factor
                    guard sample.isFinite else { failed.store(true, ordering: .relaxed); return }
                    samples[index] = min(1, max(-1, sample))
                }
            }
            processed.store(true, ordering: .relaxed)
        }

        func verify() throws {
            guard processed.load(ordering: .relaxed), !failed.load(ordering: .relaxed)
            else { throw Failure.audioGain }
        }
    }

    private static func local(_ url: URL, directory: Bool) throws -> stat {
        guard url.isFileURL, url.host?.isEmpty != false else { throw Failure.invalidFile }
        // Foundation can shorten a physical path under a system directory.
        // Accept the longer spelling only if it is already the exact real path.
        if url.path != url.standardizedFileURL.resolvingSymlinksInPath().path {
            guard let path = realpath(url.path, nil) else { throw Failure.invalidFile }
            defer { free(path) }
            guard url.path == String(cString: path) else { throw Failure.invalidFile }
        }
        let r = try url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isAliasFileKey,
                                                   .volumeIsLocalKey, .isUbiquitousItemKey])
        var info = stat()
        guard lstat(url.path, &info) == 0, r.volumeIsLocal == true, r.isUbiquitousItem != true, r.isAliasFile != true,
              (directory ? r.isDirectory : r.isRegularFile) == true else { throw Failure.invalidFile }
        return info
    }

    private static func asset(_ url: URL) -> AVURLAsset {
        AVURLAsset(url: url, options: [
            AVURLAssetPreferPreciseDurationAndTimingKey: true,
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue,
            AVURLAssetOverrideMIMETypeKey: url.pathExtension.lowercased() == "mov" ? "video/quicktime" : "video/mp4"
        ])
    }

    // An audio track can extend beyond the picture. The exporter may fill
    // even an entirely audio-only selection with one synthetic black frame.
    private static func covers(_ range: CMTimeRange, on video: AVAssetTrack) async throws -> Bool {
        let span = try await video.load(.timeRange)
        guard range.start >= span.start, range.end <= span.end else { return false }
        var cursor = range.start
        for segment in try await video.load(.segments) where !segment.isEmpty {
            let interval = segment.timeMapping.target
            guard interval.start.isNumeric, interval.end.isNumeric, interval.start <= cursor else { return false }
            cursor = max(cursor, interval.end)
            if cursor >= range.end { return true }
        }
        return false
    }

    // Bind authorization when the user selects the movie. The Save panel
    // can remain open while another app replaces or edits the source.
    struct Source {
        let url: URL
        private let original: stat

        init(_ url: URL) throws {
            guard ["mov", "mp4", "m4v"].contains(url.pathExtension.lowercased()) else { throw Failure.invalidFile }
            self.url = url
            original = try local(url, directory: false)
        }

        fileprivate func validate() throws {
            guard let current = try? local(url, directory: false),
                  current.st_dev == original.st_dev, current.st_ino == original.st_ino,
                  current.st_size == original.st_size,
                  current.st_mtimespec.tv_sec == original.st_mtimespec.tv_sec,
                  current.st_mtimespec.tv_nsec == original.st_mtimespec.tv_nsec,
                  current.st_ctimespec.tv_sec == original.st_ctimespec.tv_sec,
                  current.st_ctimespec.tv_nsec == original.st_ctimespec.tv_nsec
            else { throw Failure.changed }
        }
    }

    private static func sameItem(_ url: URL, _ original: stat) -> Bool {
        var current = stat()
        return lstat(url.path, &current) == 0 && current.st_dev == original.st_dev && current.st_ino == original.st_ino
    }

    static func export(_ selection: Source, from start: Double, to end: Double, output: URL,
                       adjustments: Adjustments = .none, removing: Bool = false,
                       staged: @Sendable (URL) -> Void = { _ in }) async throws -> Double {
        try Task.checkCancellation()
        let input = selection.url
        let fm = FileManager.default, folder = output.deletingLastPathComponent()
        guard output.pathExtension.lowercased() == "mov", input != output else { throw Failure.invalidFile }
        try selection.validate()
        let parent = try local(folder, directory: true)
        guard !fm.fileExists(atPath: output.path) else { throw Failure.destinationExists }
        let source = asset(input)
        let duration = try await source.load(.duration)
        guard duration.isNumeric, start.isFinite, end.isFinite, start >= 0, start < end, end <= duration.seconds
        else { throw Failure.invalidRange }
        let until = end == duration.seconds ? duration : CMTime(seconds: end, preferredTimescale: 60_000)
        let range = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 60_000),
                                end: min(until, duration))
        let video = try await source.loadTracks(withMediaType: .video)
        let audio = try await source.loadTracks(withMediaType: .audio)
        if adjustments.volume != nil, audio.isEmpty { throw Failure.missingAudio }
        guard !range.isEmpty, range.end <= duration, video.count == 1, audio.count <= 1,
              try await source.load(.isExportable), try await !source.load(.hasProtectedContent)
        else { throw Failure.unsupported }
        let timeline: AVAsset
        let renderRange: CMTimeRange
        var sound = audio.first
        if removing {
            guard range.start > .zero, range.end < duration else { throw Failure.invalidRange }
            let prefix = CMTimeRange(start: .zero, end: range.start)
            let suffix = CMTimeRange(start: range.end, end: duration)
            let joined = AVMutableComposition()
            for track in video + audio {
                try Task.checkCancellation()
                guard try await covers(prefix, on: track), try await covers(suffix, on: track)
                else { throw Failure.invalidRange }
                guard let target = joined.addMutableTrack(withMediaType: track.mediaType,
                                                          preferredTrackID: kCMPersistentTrackID_Invalid)
                else { throw Failure.unsupported }
                try target.insertTimeRange(prefix, of: track, at: .zero)
                try target.insertTimeRange(suffix, of: track, at: prefix.duration)
                if track.mediaType == .video {
                    // A composition otherwise uses the unrotated encoded dimensions.
                    target.preferredTransform = try await track.load(.preferredTransform)
                    let size = try await track.load(.naturalSize)
                    joined.naturalSize = CGRect(origin: .zero, size: size).applying(target.preferredTransform).size
                } else { sound = target }
            }
            timeline = joined
            renderRange = CMTimeRange(start: .zero, duration: prefix.duration + suffix.duration)
        } else {
            guard try await covers(range, on: video[0]) else { throw Failure.invalidRange }
            timeline = source
            renderRange = range
        }
        guard let session = AVAssetExportSession(asset: timeline, presetName: AVAssetExportPresetHighestQuality),
              session.supportedFileTypes.contains(.mov) else { throw Failure.unsupported }
        // AVFoundation can remove its output by name on cancellation.
        // Render outside the selected folder so moving it cannot redirect
        // codec cleanup into an unrelated replacement at the same path.
        try Task.checkCancellation()
        let temporary = fm.temporaryDirectory
        let stage: URL
        if let root = try? local(temporary, directory: true), root.st_dev == parent.st_dev {
            stage = temporary.appendingPathComponent(".trim-" + UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } else {
            stage = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true)
        }
        let area = try local(stage, directory: true)
        let file = stage.appendingPathComponent(UUID().uuidString + ".mov")
        var completed: stat?
        defer {
            if sameItem(stage, area) {
                if let completed, sameItem(file, completed) { unlink(file.path) }
                rmdir(stage.path)
            }
        }
        var relation = FileManager.URLRelationship.other
        try fm.getRelationship(&relation, ofDirectoryAt: folder, toItemAt: stage)
        guard relation == .other, area.st_dev == parent.st_dev, area.st_mode & 0o077 == 0,
              sameItem(folder, parent) else { throw Failure.changed }
        staged(file)
        // A preset alone can leave unselected frames in an edit list.
        // Render the selected interval, including its audio if present.
        session.videoComposition = try await adjustments.composition(for: timeline)
        let gain = adjustments.volume.flatMap { $0 > 1 ? Gain($0) : nil }
        if let track = sound {
            let mix = AVMutableAudioMix()
            let parameters = AVMutableAudioMixInputParameters(track: track)
            if let gain { parameters.audioTapProcessor = try gain.tap() }
            else { parameters.setVolume(Float(adjustments.volume ?? 1), at: .zero) }
            mix.inputParameters = [parameters]
            session.audioMix = mix
        }
        try Task.checkCancellation()
        session.timeRange = renderRange
        session.metadata = []
        session.metadataItemFilter = .forSharing()
        try await session.export(to: file, as: .mov)
        let receipt = try local(file, directory: false)
        completed = receipt
        try Task.checkCancellation()
        try gain?.verify()
        let result = asset(file)
        let actual = try await result.load(.duration)
        let rendered = try await result.loadTracks(withMediaType: .video)
        guard actual.isNumeric, actual.seconds > 0, abs(actual.seconds - renderRange.duration.seconds) <= 0.05,
              rendered.count == video.count,
              try await covers(CMTimeRange(start: .zero, duration: actual), on: rendered[0]),
              try await result.loadTracks(withMediaType: .audio).count == audio.count else {
            throw Failure.verification
        }
        // Publish once, on the same volume, after revalidating both selections.
        try selection.validate()
        guard sameItem(stage, area), sameItem(file, receipt),
              let destination = try? local(folder, directory: true),
              destination.st_dev == parent.st_dev, destination.st_ino == parent.st_ino
        else { throw Failure.changed }
        try Task.checkCancellation()
        guard renamex_np(file.path, output.path, UInt32(RENAME_EXCL)) == 0 else {
            throw errno == EEXIST ? Failure.destinationExists : Failure.publish
        }
        return actual.seconds
    }
}
