import Foundation

#if TAKEOFF_TESTING
/// Only narrows the ordinary routes. Never substitute a desired transcript or directly execute a step.
@MainActor final class SnapshotReplay {
    private let draft: String, question: String, spokenQuestion: Bool
    private var started = false, paced = false
    private var progressCheck: String?
    private(set) var prompt: String?
    var failed = false, authorized = false

    init?(_ spec: [String: Any], _ events: [[String: Any]]) {
        let texts = events.compactMap { $0["text"] as? String }
        guard let audio = events.first?["audio"] as? String, !audio.isEmpty,
              events.filter({ $0["audio"] != nil }).count == 1,
              events.allSatisfy({ e in
                  e.count == 2 && e["at"] is Int && (e["audio"] is String || e["text"] is String ||
                      ["sample", "proof"].contains(e["control"] as? String ?? ""))
              }),
              (2...3).contains(texts.count), let raw = texts.first, raw.hasPrefix("Type "), raw.utf8.count <= 5000,
              raw.utf8.allSatisfy({ (32...126).contains($0) }),
              Local.commands(raw) == [Step("type", String(raw.dropFirst(5)))],
              let query = spec["expectedQuestion"] as? String, !query.isEmpty,
              let spoken = spec["spokenQuestion"] as? Bool else { return nil }
        if texts.count == 3 {
            guard let last = texts.last, TaskQuestion(last) == .status else { return nil }
            progressCheck = last
        }
        draft = raw
        question = query
        spokenQuestion = spoken
    }

    private func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map { $0 == "4" ? "four" : String($0) }
    }

    func permits(_ text: String, source: String, active: Bool) -> Bool {
        guard !failed else { return false }
        if !started {
            guard !active, source == "typed", text == draft else { return false }
            started = true
            return true
        }
        guard active else { return false }
        if source == "typed", prompt != nil, progressCheck == text, TaskQuestion(text) == .status {
            progressCheck = nil
            return true
        }
        if !paced, source == (spokenQuestion ? "typed" : "voice"), text.canonical == "slow down" {
            paced = true
            return true
        }
        guard prompt == nil, source == (spokenQuestion ? "voice" : "typed"),
              case .screen(let query)? = TaskQuestion(text), WatchRequest(query) == nil,
              words(query) == words(question) else { return false }
        prompt = TaskQuestions.prompt(query)
        return true
    }
}
#endif
