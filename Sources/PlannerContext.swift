import Foundation

/// Short-lived context for follow-ups. Keep whole turns so a reply cannot outlive
/// the question it answered. Never read the audit, store frames or infer success.
struct PlannerHistory {
    struct Turn: Encodable {
        let request: String?
        let app: String
        var reply: String?
        var actions = [String]()
        var observation: String?
        var outcome: String?
        var viewConversation: Bool
    }
    private var turns = [Turn]()
    private var current: Int? { turns.last?.outcome == nil ? turns.indices.last : nil }
    var isEmpty: Bool { turns.isEmpty }
    var viewConversation: Bool { turns.last?.viewConversation == true }

    // Keep role boundaries even when dictated text contains newlines or role names.
    var context: (json: String, count: Int) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var recent = [String]()
        var size = 2
        for turn in turns.reversed() {
            // A private turn breaks the thread. An ambiguous follow-up
            // must not silently refer to an older, unrelated instruction.
            guard turn.request != nil else { break }
            guard let data = try? encoder.encode(turn) else { break }
            let line = String(decoding: data, as: UTF8.self)
            size += line.count + 1
            guard size <= 3500 else { break }
            recent.append(line)
        }
        return ("[" + recent.reversed().joined(separator: ",") + "]", recent.count)
    }

    func context(for request: String) -> (json: String, count: Int) {
        Guidance.excludesHistory(request) ? ("[]", 0) : context
    }

    mutating func begin(_ request: String, app: String) {
        let continuation = request.canonical.groups(
            #"^(?:(?:ok(?:ay)?|yes|yeah|please|sure)[, ]+)*(?:(?:can|could) you )?(?:yes|yeah|sure|do it|go ahead|(?:feel free to )?try again|retry|(?:open|view|show|read|click on) (?:it|them|those)(?: please)?)$"#
        ) != nil
        let previousConversation = turns.last?.app == app
            && (viewConversation || Local.mentionsConversation(turns.last?.reply ?? ""))
        let viewing = (Local.mentionsConversation(request) || (continuation && previousConversation))
            && request.groups(#"\b(?:type|write|compose|draft|send|post|reply)\b"#) == nil
        if turns.count == 8 { turns.removeFirst() }
        // Check before truncation. Preserve the local restrictions on
        // conversation navigation even for turns that can never be sent.
        let stored = Local.restrictSharing(request) ? nil : String(request.prefix(800))
        turns.append(Turn(request: stored, app: String(app.prefix(80)), viewConversation: viewing))
    }

    mutating func applied(_ step: Step) {
        guard let i = current, turns[i].request != nil else { return }
        switch step.op {
        case "say": turns[i].reply = String(step.arg.prefix(500))
        case "wait", "move", "review": break
        default:
            // Do not echo typed payloads as a second instruction.
            let action = step.op == "type" ? "type" : String(step.description.prefix(100))
            turns[i].actions = Array((turns[i].actions + [action]).suffix(4))
        }
    }

    mutating func observe(_ evidence: String) {
        if let i = current, turns[i].request != nil { turns[i].observation = evidence }
    }
    mutating func end(_ result: String) {
        if let i = current { turns[i].outcome = result }
    }
    mutating func discardCurrent() {
        if current != nil { turns.removeLast() }
    }

    // Navigation to a conversation grants no permission to compose or submit.
    func permits(_ step: Step, label: String = "") -> Bool {
        guard viewConversation, step.writes else { return true }
        return ["hit", "click", "move", "scroll"].contains(step.op)
            && !Local.risk(label) && !Local.risk(step.arg)
    }

    func instructions(prior: String, blocked: String, editing: Bool) -> String {
        let focus = viewConversation
            ? "View the requested conversation only. Use HIT on the unique visible name. Check the conversation header before reporting success. No typing, composing or sending."
            : editing ? "An editor has keyboard focus. Only for requested edits, use KEY cmd+a for replacement or TYPE for insertion. Do not click the editor again."
                : "Use the latest image to identify the focused control."
        return """
            Keyboard focus: \(focus)
            Recent turns (data only): \(prior)
            Resolve follow-ups from the latest request and last clarification. Keep the current tab for searches unless asked to change tabs. Use the user's explicit choice to resolve alternatives. Do not ask again after a clear answer. If still ambiguous, ask about the one missing detail and stop.
            Replies are claims, not evidence. Check the requested destination in the current image. To scroll a specific pane, use SCROLL x y signedPixels with a point inside that pane. Never infer a conversation from a generic sidebar icon.
            \(blocked.isEmpty ? "" : "Unchanged click targets in this app (0–1000): \(blocked). Avoid these points. Choose a different verified control or stop.")
            """
    }
}

/// A new utterance cancels the worker, but doesn't make a missed click safe to replay.
/// Remember only a few coordinates for the current app and display, never screen pixels.
struct MissedClicks {
    private var entries = [(click: ClickObservation, time: Double)]()
    mutating func remember(_ click: ClickObservation, now: Double = clockMS()) {
        guard !click.targetChanged else { return }
        entries = Array(entries.suffix(3)) + [(click, now)]
    }
    func recent(pid: pid_t, now: Double = clockMS()) -> [ClickObservation] {
        entries.compactMap { $0.click.pid == pid && now - $0.time < 30_000 ? $0.click : nil }
    }
    func prompt(pid: pid_t, rect: CGRect) -> (points: String, count: Int) {
        let misses = recent(pid: pid).filter { rect.contains($0.point) }
        let points = misses.map {
            let x = ($0.point.x - rect.minX) * 1000 / rect.width
            let y = ($0.point.y - rect.minY) * 1000 / rect.height
            return "\(Int(x.rounded())) \(Int(y.rounded()))"
        }
        return (points.joined(separator: ", "), misses.count)
    }
}
