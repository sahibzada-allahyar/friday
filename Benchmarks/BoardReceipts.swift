import Foundation

/// Turns passive receiver observations on one millisecond clock into board_score.py input.
/// The scorer alone decides whether a transition is legal.
enum BoardReceipts {
    enum Source: String { case receiver, synthetic }
    enum Failure: Error { case invalidTimeline }

    struct Sample {
        let requested: Double
        let completed: Double
        let cells: [Int?]  // Row-major. Zero is empty, nil is unreadable.
        let playing: Bool

        func reading(stable: Bool, playingKnown: Bool) -> [String: Any] {
            var row: [String: Any] = ["ms": completed, "stable": stable]
            if playingKnown { row["playing"] = playing }
            if cells.count == 16 {
                row["board"] = stride(from: 0, to: 16, by: 4).map { Array(cells[$0..<$0 + 4]) }
            } else {
                row["board"] = NSNull()
            }
            return row
        }
    }

    // Confirm only the final uninterrupted run of matching reads. Date the
    // result at the first confirmation in that run, never at its first pixel.
    private struct Interval {
        var last: Sample?
        var confirmed: Sample?

        mutating func add(_ sample: Sample, since key: Double, prior: Sample?) {
            defer { last = sample }
            guard let last, sample.cells.count == 16, !sample.cells.contains(nil),
                  sample.cells == last.cells, sample.playing == last.playing else {
                confirmed = nil
                return
            }
            // A snapshot begun too early cannot prove an unchanged board
            // merely because delivery was delayed past the no-op threshold.
            if confirmed == nil, prior?.cells != sample.cells || sample.requested >= key + 250 {
                confirmed = sample
            }
        }

        func reading(playingKnown: Bool = true) -> Any {
            guard let sample = confirmed ?? last else { return NSNull() }
            return sample.reading(stable: confirmed != nil, playingKnown: playingKnown)
        }
    }

    /// Supply a receiver counter that keeps advancing even when the event
    /// buffer fills. Set intact to false on focus loss or collector overflow.
    static func jsonl(start: Double, keys: [(UInt16, Double)], samples: [Sample], stop: Double?,
                      end: Double, keydownCount: Int, intact: Bool, source: Source = .receiver,
                      verifiesUnchangedInput: Bool = true) throws -> Data {
        let names: [UInt16: String] = [123: "left", 124: "right", 125: "down", 126: "up"]
        guard 0 <= start, start < end, end < 9_007_199_254_740_992, keydownCount >= 0,
              stop.map({ start < $0 && $0 <= end }) != false,
              keys.allSatisfy({ start <= $0.1 && $0.1 <= end }),
              zip(keys, keys.dropFirst()).allSatisfy({ $0.1 <= $1.1 }) else { throw Failure.invalidTimeline }

        // A serial collector must await each snapshot before starting the
        // next. Replayed, overlapping or reversed reads cannot prove stability.
        let serial = samples.allSatisfy { $0.requested.isFinite && $0.completed.isFinite && $0.requested < $0.completed }
            && zip(samples, samples.dropFirst()).allSatisfy { $0.completed <= $1.requested }
        var intervals = [Interval](repeating: Interval(), count: keys.count + 1)
        var i = 0
        if serial {
            for sample in samples {
                while i < keys.count && keys[i].1 <= sample.requested { i += 1 }
                guard sample.requested >= start, sample.completed <= end,
                      i == 0 || sample.requested > keys[i - 1].1,
                      i == keys.count || sample.completed < keys[i].1 else { continue }
                let prior = i > 0 ? intervals[i - 1].confirmed : nil
                intervals[i].add(sample, since: i > 0 ? keys[i - 1].1 : start, prior: prior)
            }
        }

        var data = Data()
        func emit(_ record: [String: Any]) throws {
            data.append(try JSONSerialization.data(withJSONObject: record, options: .sortedKeys))
            data.append(10)
        }
        try emit(["event": "start", "source": source.rawValue, "ms": start])
        var pending = stop
        for (index, key) in keys.enumerated() {
            if let stop = pending, stop <= key.1 {
                try emit(["event": "stop", "ms": stop])
                pending = nil
            }
            let before = intervals[index], after = intervals[index + 1]
            // An unchanged canvas can also mean an arrow was ignored.
            let knowsPlayState = verifiesUnchangedInput || before.confirmed?.cells != after.confirmed?.cells
            try emit(["event": "move", "ms": key.1, "key": names[key.0] ?? "invalid",
                      "before": before.reading(), "after": after.reading(playingKnown: knowsPlayState)])
        }
        if let stop = pending { try emit(["event": "stop", "ms": stop]) }
        // Never certify continued observation after a gap. Keep both the raw
        // counter and the actual key rows available for diagnosis.
        var final: [String: Any] = ["event": "end", "ms": end, "keydown_count": keydownCount]
        if !intact || !serial {
            final["observed_keydown_count"] = keydownCount
            final["keydown_count"] = NSNull()
        }
        try emit(final)
        return data
    }
}
