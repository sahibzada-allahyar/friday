import Foundation

/// Synthetic observations only. Pipe --emit to board_score.py /dev/stdin
/// to test the same receipt with the independent transition scorer.
@main struct BoardReceiptsTests {
    typealias Row = [String: Any]
    typealias Sample = BoardReceipts.Sample

    static func main() throws {
        let a: [Int?] = [2, 2, 2, 2] + Array(repeating: 0, count: 12)
        let b: [Int?] = [4, 4, 0, 0, 2] + Array(repeating: 0, count: 11)
        let c: [Int?] = [0, 0, 0, 8, 0, 0, 0, 2, 4] + Array(repeating: 0, count: 7)
        func sample(_ ms: Double, _ cells: [Int?], until: Double? = nil, playing: Bool = true) -> Sample {
            Sample(requested: ms, completed: until ?? ms + 1, cells: cells, playing: playing)
        }
        func rows(_ data: Data) throws -> [Row] {
            try data.split(separator: 10).map { try JSONSerialization.jsonObject(with: Data($0)) as! Row }
        }
        let initial = [sample(1, a), sample(8, a)]
        let observed = initial + [
            sample(110, a), sample(130, a), sample(150, b), sample(180, b), sample(230, b),
            sample(310, b), sample(345, b), sample(549, b, until: 555), sample(620, b),
            sample(850, c), sample(895, c), sample(1100, c)
        ]
        let keys: [(UInt16, Double)] = [(123, 100), (126, 300), (124, 820)]
        let receipt = try BoardReceipts.jsonl(start: 0, keys: keys, samples: observed, stop: 1000,
                                             end: 6000, keydownCount: 3, intact: true, source: .synthetic)
        let good = try rows(receipt)
        precondition(good.map { $0["event"] as! String } == ["start", "move", "move", "move", "stop", "end"])
        precondition(good[0]["source"] as? String == "synthetic" && good[5]["keydown_count"] as? Int == 3)
        precondition(good.compactMap { $0["key"] as? String } == ["left", "up", "right"])
        for (i, times) in [(9, 181), (181, 621), (621, 896)].enumerated() {
            let before = good[i + 1]["before"] as! Row, after = good[i + 1]["after"] as! Row
            precondition(before["ms"] as? Int == times.0 && after["ms"] as? Int == times.1)
            precondition(before["stable"] as? Bool == true && after["stable"] as? Bool == true)
        }
        if CommandLine.arguments.contains("--emit") {
            FileHandle.standardOutput.write(receipt)
            return
        }
        let passive = try rows(BoardReceipts.jsonl(start: 0, keys: keys, samples: observed, stop: 1000,
                               end: 6000, keydownCount: 3, intact: true, source: .synthetic, verifiesUnchangedInput: false))
        let unchanged = passive[2]["after"] as! Row
        precondition(unchanged["playing"] == nil && unchanged["stable"] as? Bool == true)
        precondition((passive[3]["after"] as! Row)["playing"] as? Bool == true)

        func trace(_ samples: [Sample], keys: [(UInt16, Double)] = [(125, 100)], stop: Double? = 500,
                   count: Int = 1, intact: Bool = true) throws -> [Row] {
            try rows(BoardReceipts.jsonl(start: 0, keys: keys, samples: samples, stop: stop,
                end: 5500, keydownCount: count, intact: intact, source: .synthetic))
        }
        var unknown = b
        unknown[1] = nil
        let single = sample(140, b)
        for unresolved in [
            [], [single], [sample(99, b, until: 105), single], [sample(100, b), single],
            [single, sample(170, unknown), sample(190, b)], [single, sample(180, b, playing: false)],
            [single, sample(180, b), sample(230, c)], [single, sample(160, Array(b.dropLast()))],
            [sample(120, a), sample(349, a, until: 352)]
        ] {
            let result = try trace(initial + unresolved)
            precondition((result[1]["after"] as? Row)?["stable"] as? Bool != true)
            precondition(result[1]["key"] as? String == "down")
        }
        let partial = try trace(initial + [single, sample(170, unknown)])
        let unreadable = partial[1]["after"] as! Row
        precondition((unreadable["board"] as! [[Any]])[0][1] is NSNull)
        let crossing = try trace(initial + [single, sample(150, b, until: 200), sample(201, c)],
                                 keys: [(125, 100), (126, 200)], count: 2)
        precondition((crossing[1]["after"] as! Row)["stable"] as? Bool == false)
        precondition((crossing[2]["before"] as! Row)["stable"] as? Bool == false)
        let burst = try trace([], keys: [(123, 100), (123, 100), (126, 500), (124, 501)], count: 4)
        precondition(burst.compactMap { $0["key"] as? String } == ["left", "left", "up", "right"])
        precondition(burst[3]["event"] as? String == "stop" && burst[4]["ms"] as? Int == 500)
        precondition(burst[2]["before"] is NSNull && burst[2]["after"] is NSNull)
        let mismatch = try trace([], stop: nil, count: 3)
        precondition(mismatch.count == 3 && mismatch.last?["keydown_count"] as? Int == 3)
        for compromised in [
            try trace(initial, intact: false), try trace([single, single]),
            try trace([sample(110, a, until: 200), single])
        ] {
            precondition(compromised.last?["keydown_count"] is NSNull)
            precondition(compromised.last?["observed_keydown_count"] as? Int == 1)
        }
        precondition((try? trace([], keys: [(125, 200), (123, 150)])) == nil)
        precondition((try? trace([], stop: .nan)) == nil)
        print("Synthetic board timelines passed stable intervals, missing evidence, key boundaries and Stop checks.")
    }
}
