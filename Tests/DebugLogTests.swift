import Foundation

@main struct DebugLogTests {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let log = DebugLog(directory: root, limit: 250)
        for i in 0..<10 {
            log.write("transcript", ["value": "private", "reason": "private", "action": "private",
                                     "final": true, "count": i, "source": "voice"])
        }
        log.flush()
        for name in ["debug.jsonl", "debug.jsonl.1"] {
            let url = root.appendingPathComponent(name)
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            precondition(attrs[.posixPermissions] as? Int == 0o600)
            let contents = try String(contentsOf: url, encoding: .utf8)
            precondition(!contents.contains("private"))
            let rows = try contents.split(separator: "\n").map {
                try JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any]
            }
            precondition(rows.last?["source"] as? String == "voice")
            if name == "debug.jsonl" { precondition(rows.last?["count"] as? Int == 9) }
        }
        print("Debug logging checks passed")
    }
}
