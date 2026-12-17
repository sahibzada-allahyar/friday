import CoreMedia
import Foundation

/// No model or hardware needed. Both tasks share the main actor, so cancellation
/// is guaranteed before the queued start can run.
@main @MainActor struct VoiceCancellation {
    static func main() async {
        let points: [(sample: TimeInterval, phrase: Int)] = [(0.2, 1), (1.0, 2)]
        func range(_ start: Int64, _ end: Int64) -> CMTimeRange {
            CMTimeRange(start: CMTime(value: start, timescale: 16_000), end: CMTime(value: end, timescale: 16_000))
        }
        precondition(Voice.activity(in: range(800, 16_000), samples: points)?.phrase == 1)
        precondition(Voice.activity(in: range(16_000, 19_500), samples: points)?.phrase == 2)
        precondition(Voice.activity(in: range(4_000, 16_000), samples: points) == nil)
        precondition(Voice.activity(in: range(3_200, 3_200), samples: points) == nil)
        let voice = Voice()
        var callbacks = 0
        voice.onStatus = { _ in callbacks += 1 }
        voice.onLevel = { _ in callbacks += 1 }
        voice.onTranscript = { _, _ in callbacks += 1 }
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let stale = Task { @MainActor in try await voice.start(file: missing) }
        stale.cancel()
        do {
            try await stale.value
        } catch is CancellationError {
            if callbacks == 0 && !voice.listening {
                print("Canceled before start. Zero callbacks.")
                return
            }
        } catch {}
        print("Canceled start unexpectedly reached setup or file handling with \(callbacks) callbacks.")
        exit(1)
    }
}
