import CryptoKit
import Foundation

/// One explicit request, one approved surface and one fresh observation per decision.
/// The host owns capture, focus and dispatch. This loop never issues desktop plans.
extension ArrowLoop {
    enum Observation { case changed, unchanged, redrawn }
    enum PolicyPhase: Equatable { case disabled, proposal, checkpoint(Rule) }
    static let policyCheckpoint = 6

    // A view contains only the approved crop. Each post-input timestamp
    // must date the changed content, never a heartbeat over an old sample.
    struct View<Scope: Equatable, Crop: Equatable> {
        let scope: Scope
        let crop: Crop
        let number: Int
        let evidenceMS: Double
        var observation: Observation = .changed
    }
    enum Outcome: Equatable {
        case limit(Int), requestLimit(Int), blocked(Int), plannerStopped(Int), repeatedWithoutChange(Int)
    }

    struct Refresh: Error { let since: Double }
    struct PolicyCheckpoint: Error {}
    struct RetryDecision: Error {}

    static func checkDeadline(_ deadline: Double?) throws {
        if let deadline, clockMS() >= deadline {
            throw Problem("Steering time limit reached. Give a new instruction to continue.")
        }
    }

    struct Turn {
        let goal: String
        let arrowsSent: [String]
        let movesRemaining: Int
        var unchangedAfterMoves = [Int]()
        var exhaustedDirections = [String]()
        var policyPhase: PolicyPhase = .disabled
        var observedRegion: String?
        var reformatsDecision = false
    }

    // A live readout can detect loss of the approved document while the
    // planner is waiting. Returning to it does not restore this approval.
    @MainActor final class Approval {
        private(set) var valid = true

        // Pair one admitted attempt with one terminal observation, even when the
        // same turn retries. Capture the process request number before any suspension.
        func timedDecision(attempt: Int, turn: Int, bytes: Int, deadline: Double?,
                           log: (String, [String: Any]) -> Void,
                           _ request: @MainActor () async throws -> Reply) async rethrows -> Reply {
            log("model_request", ["phase": "steer", "count": attempt, "turn": turn, "images": 1, "bytes": bytes])
            let start = clockMS()
            var result = "parsed"
            defer {
                // Only fixed status labels and measurements. Never log the reply or error.
                log("steer_timing", ["phase": "model", "source": result, "turn": turn, "count": attempt,
                                     "duration_ms": clockMS() - start])
            }
            do { return try await request() }
            catch {
                let url = (error as? URLError)?.code
                if Task.isCancelled { result = "cancelled" }
                else if !valid || error is Refresh { result = "stale" }
                else if error is CancellationError || url == .cancelled { result = "cancelled" }
                else if url == .timedOut || deadline.map({ clockMS() >= $0 }) == true { result = "timeout" }
                else if error is RetryDecision { result = "retryable" }
                else { result = "failed" }
                throw error
            }
        }

        // An obsolete turn cannot regain approval if the original view
        // returns. Keep receiving usage from this single request. Stop and
        // replacement still cancel its stream and the observer together.
        func reading(_ response: () async throws -> String,
                     checking surface: @escaping @MainActor (Bool) throws -> Void,
                     refreshing: @escaping @MainActor () -> Void = {},
                     obsoleteReadout: (@MainActor (String) -> Void)? = nil,
                     revoked: @escaping @MainActor () -> Void) async throws -> String {
            try Task.checkCancellation()
            guard valid else { throw CancellationError() }
            var obsolete: Refresh?
            func inspect() {
                do { try surface(obsolete == nil) }
                catch let change as Refresh where obsolete == nil {
                    obsolete = change
                    refreshing()
                } catch {
                    valid = false
                    revoked()
                }
            }
            let observer = Task {
                while valid, !Task.isCancelled {
                    do { try await delay(50) } catch { return }
                    guard valid, !Task.isCancelled else { return }
                    inspect()
                }
            }
            defer { observer.cancel() }
            do {
                let text = try await withTaskCancellationHandler {
                    try await response()
                } onCancel: { observer.cancel() }
                guard valid, !Task.isCancelled else { throw CancellationError() }
                inspect()
                guard valid else { throw CancellationError() }
                if let obsolete {
                    // Only the caller's read-only display path may use this
                    // complete response. The action must still observe again.
                    obsoleteReadout?(text)
                    throw obsolete
                }
                return text
            } catch {
                // A late provider failure cannot replace the observed loss.
                guard valid, !Task.isCancelled else { throw CancellationError() }
                if error is RetryDecision || (error as? URLError)?.code == .networkConnectionLost {
                    // A disconnected stream or malformed answer cannot turn
                    // an obsolete view back into a live one. A local timeout
                    // can precede transport cancellation, so it stays terminal.
                    inspect()
                    guard valid else { throw CancellationError() }
                    if let obsolete { throw obsolete }
                }
                throw error
            }
        }

        func monitor(_ focus: @MainActor () async throws -> Void) async throws {
            do { try await focus() }
            catch {
                // A newer question or an expired answer cancels only its own check.
                if !Task.isCancelled { valid = false }
                throw error
            }
        }
    }

    struct Reply {
        let direction: String
        let fallback: String?
        let answer: String?
        let destination: CGPoint?
        let rule: Rule?

        init(_ raw: String, withQuestion: Bool, allowsSelection: Bool = false,
             policyPhase: PolicyPhase = .disabled) throws {
            let invalid = Problem(policyPhase == .disabled ? "Expected one arrow. No key sent." : "Invalid direction rule response. No key sent.")
            let parts: [String]
            if withQuestion, let data = raw.data(using: .utf8),
               let parsed = try? JSONDecoder().decode([String].self, from: data), parsed.count == 2 {
                parts = parsed
            } else {
                guard !withQuestion || policyPhase == .disabled else { throw invalid }
                parts = [raw]
            }
            guard let proposal = parts.first else { throw invalid }
            let choices = proposal.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            if policyPhase != .disabled {
                if ["done", "blocked"].contains(proposal) || proposal == "continue" && policyPhase != .proposal {
                    direction = proposal
                    rule = nil
                } else {
                    guard policyPhase == .proposal, (3...6).contains(choices.count), choices[0] == "rule",
                          let order = Rule.Order(rawValue: choices[1]), order != .prefer,
                          let proposed = Rule(order: order, keys: Array(choices.dropFirst(2))) else { throw invalid }
                    direction = "rule"
                    rule = proposed
                }
                destination = nil
                fallback = nil
            } else if allowsSelection, choices.count == 3, choices[0] == "select",
               let x = Int(choices[1]), let y = Int(choices[2]), String(x) == choices[1], String(y) == choices[2],
               (0...1000).contains(x), (0...1000).contains(y) {
                direction = "select"
                fallback = nil
                destination = CGPoint(x: Double(x) / 1000, y: Double(y) / 1000)
                rule = nil
            } else {
                guard let arrow = choices.first, (1...2).contains(choices.count),
                      choices.count == 1
                        ? Local.directions.contains(arrow) || ["done", "blocked"].contains(arrow)
                        : choices.allSatisfy(Local.directions.contains)
                else { throw invalid }
                direction = arrow
                // A repeated direction has no alternate. One decision can
                // authorize its first key once, then needs fresh evidence.
                fallback = choices.count == 2 && arrow != choices[1] ? choices[1] : nil
                destination = nil
                rule = nil
            }
            // A bad or omitted readout does not change a valid decision.
            let text = parts.count == 2 ? parts[1] : ""
            if text.utf8.count <= 240 && text.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil &&
                !text.unicodeScalars.contains(where: { $0.properties.isBidiControl }), !text.trim.isEmpty {
                answer = text.trim
            } else {
                answer = nil
            }
        }
    }

    // A changing window can return to an earlier appearance. Keep only local
    // fingerprints for model requests, indexed by the move they preceded.
    struct Images {
        private var prior = [(move: Int, digest: SHA256.Digest)]()

        mutating func prompt(_ turn: Turn, image: Data, question: String? = nil, allowsSelection: Bool = false) throws -> String {
            let move = turn.arrowsSent.count + 1
            guard !image.isEmpty, turn.movesRemaining > 0,
                  turn.movesRemaining <= ArrowLoop.maxMoves - turn.arrowsSent.count,
                  prior.last.map({ $0.move <= move }) ?? (move == 1) else { throw CancellationError() }
            let digest = SHA256.hash(data: image)
            let matching = prior.filter { $0.move < move && $0.digest == digest }.map(\.move)
            var fields: [String: Any] = [
                "goal": turn.goal, "arrows_sent": turn.arrowsSent,
                "moves_remaining": turn.movesRemaining, "same_image_before_moves": matching
            ]
            if let region = turn.observedRegion { fields["observed_region"] = region }
            if turn.reformatsDecision { fields["previous_reply_incomplete"] = true }
            if !turn.unchangedAfterMoves.isEmpty {
                fields["no_visible_change_after_moves"] = turn.unchangedAfterMoves
            }
            if !turn.exhaustedDirections.isEmpty {
                fields["unavailable_directions"] = turn.exhaustedDirections
            }
            if allowsSelection { fields["selection_destination_available"] = true }
            switch turn.policyPhase {
            case .disabled: break
            case .proposal: fields["policy_phase"] = "propose"
            case .checkpoint(let rule):
                fields["policy_phase"] = "checkpoint"
                fields["approved_rule"] = rule.command
                fields["next_index"] = turn.arrowsSent.count % rule.keys.count
            }
            if let question {
                guard !question.isEmpty, question.utf8.count <= 512 else { throw CancellationError() }
                fields["screen_question"] = question
            }
            let payload = try JSONSerialization.data(withJSONObject: fields)
            if prior.last?.move == move { prior.removeLast() }
            prior.append((move, digest))
            return String(decoding: payload, as: UTF8.self)
        }
    }

    @MainActor func run<S, C>(
        approved: S,
        deadline: Double? = nil,
        observe: (_ since: Double) async throws -> View<S, C>,
        refresh: ((_ since: Double) async throws -> View<S, C>)? = nil,
        validate: (View<S, C>) async throws -> Void,
        decide: (_ turn: Turn, _ crop: C) async throws -> Reply,
        press: (_ arrow: Step, _ baseline: View<S, C>) async throws -> Double,
        continueSelection: () -> String? = { nil },
        approvePolicy: ((Rule, View<S, C>) async throws -> Void)? = nil,
        canContinuePolicy: () -> Bool = { true },
        canUseFallback: () -> Bool = { true },
        needsPace: (_ sent: Double) -> Bool = { _ in true },
        pace: (_ sent: Double) async throws -> Void
    ) async throws -> Outcome {
        let uncertain = Problem("The selected area or movement could not be verified. Check the result.")
        func check(_ view: View<S, C>) async throws {
            try Task.checkCancellation()
            try Self.checkDeadline(deadline)
            guard view.scope == approved, view.number >= 0, view.evidenceMS.isFinite,
                  view.evidenceMS <= clockMS() else { throw uncertain }
            // Host revalidates the live scope and unchanged content after every wait.
            try await validate(view)
            try Task.checkCancellation()
            try Self.checkDeadline(deadline)
        }
        try Task.checkCancellation()
        try Self.checkDeadline(deadline)
        let start = clockMS()
        var view = try await observe(start)
        guard view.evidenceMS >= start, view.observation == .changed else { throw uncertain }
        var sentArrows = [String]()
        var unchangedAfterMoves = [Int]()
        var exhaustedDirections = [String]()
        var fallback: String?
        var changes = 0
        var requests = 0
        var retryAfter: Int?
        var ruleCursor = 0
        var approvedRule: Rule?
        var segment = 0
        try await check(view)
        while sentArrows.count < limit {
            try Task.checkCancellation()
            try Self.checkDeadline(deadline)
            let count = sentArrows.count
            let direction: String
            var nextFallback: String?
            var continuedPolicy = false
            if let rule {
                guard let key = rule.next(excluding: exhaustedDirections, cursor: &ruleCursor) else { return .blocked(changes) }
                direction = key
            } else if let approvedRule, segment > 0, canContinuePolicy() {
                // The preceding observation (and any pacing wait) ended
                // with check(view). No suspension since then. The host
                // still rechecks the live receiver at key dispatch.
                continuedPolicy = true
                direction = approvedRule.keys[count % approvedRule.keys.count]
            } else if !modelPolicy, let local = continueSelection() {
                direction = local
            } else if !modelPolicy, let fallback, canUseFallback(), !exhaustedDirections.contains(fallback) {
                direction = fallback
            } else {
                segment = 0
                guard requests < limit else { return .requestLimit(changes) }
                requests += 1
                let phase: PolicyPhase = modelPolicy ? (approvedRule.map(PolicyPhase.checkpoint) ?? .proposal) : .disabled
                let turn = Turn(goal: goal, arrowsSent: sentArrows, movesRemaining: limit - count,
                                unchangedAfterMoves: unchangedAfterMoves, exhaustedDirections: exhaustedDirections,
                                policyPhase: phase, observedRegion: observedRegion?.label,
                                reformatsDecision: retryAfter == requests - 1)
                let reply: Reply
                do {
                    reply = try await decide(turn, view.crop)
                } catch is RetryDecision {
                    guard retryAfter == nil, requests < limit else { throw Problem("No complete steering decision. No further keys sent.") }
                    try await check(view)
                    retryAfter = requests
                    fallback = nil
                    continue
                } catch let change as Refresh {
                    try Task.checkCancellation()
                    try Self.checkDeadline(deadline)
                    // A checkpoint before the first key cannot revise the
                    // exact view that the person approved for this rule.
                    guard approvedRule == nil || !sentArrows.isEmpty else { throw uncertain }
                    guard requests < limit else { return .requestLimit(changes) }
                    guard let refresh, change.since.isFinite else { throw uncertain }
                    let latest = try await refresh(change.since)
                    guard latest.observation == .changed, latest.number > view.number,
                          latest.evidenceMS >= change.since, latest.evidenceMS > view.evidenceMS
                    else { throw uncertain }
                    try await check(latest)
                    // A refresh can settle on the same scene after a transient redraw.
                    if latest.crop != view.crop { exhaustedDirections.removeAll() }
                    view = latest
                    fallback = nil
                    continue
                }
                if phase == .disabled || ["done", "blocked"].contains(reply.direction) {
                    direction = reply.direction
                    nextFallback = reply.fallback
                } else {
                    let nextRule: Rule
                    switch phase {
                    case .proposal:
                        guard let proposed = reply.rule, let approvePolicy else { throw uncertain }
                        try await check(view)
                        try await approvePolicy(proposed, view)
                        try Task.checkCancellation()
                        approvedRule = proposed
                        nextRule = proposed
                    case .checkpoint(let approved):
                        guard reply.direction == "continue", reply.rule == nil else { throw uncertain }
                        nextRule = approved
                    case .disabled: throw uncertain
                    }
                    guard canContinuePolicy() else { continue }
                    segment = Self.policyCheckpoint
                    direction = nextRule.keys[count % nextRule.keys.count]
                }
            }
            fallback = nil
            if !continuedPolicy { try await check(view) }
            if direction == "blocked" { return .blocked(changes) }
            if direction == "done" { return .plannerStopped(changes) }
            guard Local.directions.contains(direction) else { throw uncertain }
            guard !exhaustedDirections.contains(direction) else { return .repeatedWithoutChange(changes) }
            if approvedRule != nil, !canContinuePolicy() { segment = 0; continue }
            try Task.checkCancellation()
            try Self.checkDeadline(deadline)
            let before = clockMS()
            let sent: Double
            do { sent = try await press(Step("key", direction), view) }
            catch is PolicyCheckpoint where approvedRule != nil { segment = 0; continue }
            try Task.checkCancellation()
            if approvedRule != nil { segment -= 1 }
            guard sent >= before, sent <= clockMS() else { throw uncertain }
            // A fresh reading must distinguish a settled change from the
            // very same frame staying visible. Never act on missing evidence.
            try Self.checkDeadline(deadline)
            let next = try await observe(sent)
            guard next.evidenceMS > sent else { throw uncertain }
            if next.observation != .changed {
                guard next.crop == view.crop,
                      next.observation == .unchanged ? next.number == view.number : next.number > view.number
                else { throw uncertain }
                exhaustedDirections.append(direction)
                unchangedAfterMoves.append(count + 1)
                // One independently verified, unchanged view can use the
                // same decision's alternate. A different frame always needs
                // its own decision, even if an older view later comes back.
                if next.observation == .unchanged { fallback = nextFallback }
            } else {
                guard next.number > view.number, next.crop != view.crop else { throw uncertain }
                exhaustedDirections.removeAll()
                changes += 1
            }
            try await check(next)
            sentArrows.append(direction)
            if approvedRule != nil, next.observation != .changed { return .blocked(changes) }
            if exhaustedDirections.count == Local.directions.count { return .blocked(changes) }
            // Settling can already cover the full pace interval. With no
            // intervening wait, the verified result is the next decision view.
            if count + 1 < limit, needsPace(sent) {
                try await pace(sent)
                try await check(next)
            }
            view = next
        }
        return .limit(changes)
    }
}
