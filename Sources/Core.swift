import CoreGraphics
import Foundation

let modelID = "deepseek/deepseek-v4.1-flash-1214"
func clockMS() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
func delay(_ ms: Int) async throws {
    try Task.checkCancellation()
    try await Task.sleep(nanoseconds: UInt64(max(0, ms)) * 1_000_000)
}
struct Problem: LocalizedError {
    enum Setup { case screen, control, openRouter }
    let why: String
    let setup: Setup?
    init(_ why: String, setup: Setup? = nil) {
        self.why = why
        self.setup = setup
    }
    var errorDescription: String? { why }
}
extension String {
    var trim: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var canonical: String {
        lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }
    func groups(_ pattern: String) -> [String]? {
        guard
            let r = try? NSRegularExpression(
                pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]),
            let m = r.firstMatch(in: self, range: NSRange(startIndex..., in: self))
        else { return nil }
        return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: self).map { String(self[$0]) } ?? "" }
    }
}
/// Per-process request attempts and receipts. This is deliberately separate
/// from the provider's per-key cap, which can include other devices and apps.
struct ModelUsage: Equatable {
    static let requestLimit = 120
    static let reportedLimit = 2.0
    private(set) var requests = 0
    private(set) var receipts = 0
    private(set) var reported = 0.0
    private var subtotal = Decimal.zero
    var unconfirmed: Int { requests - receipts }

    // These limits belong to this running app. A late receipt can change
    // which limit needs attention even when the request count is unchanged.
    enum Checkpoint: Hashable {
        case attempts, charges

        var title: String {
            switch self {
            case .attempts: "Continue OpenRouter past \(ModelUsage.requestLimit / 2) attempts"
            case .charges: String(format: "Continue OpenRouter past $%.0f reported", ModelUsage.reportedLimit / 2)
            }
        }
    }
    private var accepted = Set<Checkpoint>()
    var exhausted: Bool { requests >= Self.requestLimit || reported >= Self.reportedLimit }
    var checkpoint: Checkpoint? { pendingCheckpoint() }
    func pendingCheckpoint(approvedThrough: Int? = nil) -> Checkpoint? {
        guard !exhausted else { return nil }
        if chargeShare >= 0.5 && !accepted.contains(.charges) { return .charges }
        if requestShare >= 0.5 && !accepted.contains(.attempts) && requests >= (approvedThrough ?? 0) {
            return .attempts
        }
        return nil
    }

    // The counts and prices might have changed while the menu was open.
    mutating func confirm(_ shown: Self) -> Bool {
        guard shown == self, let checkpoint else { return false }
        return accepted.insert(checkpoint).inserted
    }

    static func check(requests: Int, total: Double) throws {
        guard total.isFinite, total >= 0, total < reportedLimit else {
            throw Problem("The $2 reported usage limit was reached. Check usage before reopening FRIDAY.")
        }
        guard (0..<requestLimit).contains(requests) else {
            throw Problem("120 model requests reached. Local commands still work. Check usage before reopening FRIDAY.")
        }
    }

    func checkRequest(approvedThrough: Int? = nil) throws {
        try Self.check(requests: requests, total: reported)
        if let approvedThrough, requests >= approvedThrough {
            throw Problem("Reviewed request limit reached. Give a new instruction to continue.")
        }
        if let checkpoint = pendingCheckpoint(approvedThrough: approvedThrough) {
            throw Problem("OpenRouter paused at halfway. When idle, choose ••• → \(checkpoint.title), then give a new instruction. Local commands still work.")
        }
    }

    mutating func reserve(approvedThrough: Int? = nil) throws {
        try checkRequest(approvedThrough: approvedThrough)
        requests += 1
    }

    // Each provider stream validates that it emits at most one finite receipt.
    mutating func receive(_ amount: Double) {
        guard amount.isFinite, amount >= 0, receipts < requests else { return }
        receipts += 1
        // Compare decimal prices. Binary addition can report 10 × $0.10
        // as just under $1 and erroneously permit another request.
        if reported < Self.reportedLimit, amount < Self.reportedLimit,
           let price = Decimal(string: String(amount), locale: Locale(identifier: "en_US_POSIX")) {
            subtotal += price
            reported = Double(subtotal.description) ?? (reported + amount)
        } else {
            // Keep accounting for late or out-of-range receipts after a stop.
            reported += amount
        }
    }

    var requestShare: Double { Double(requests) / Double(Self.requestLimit) }
    var chargeShare: Double { min(1, reported / Self.reportedLimit) }
    var tenths: Int { Int(10 * max(requestShare, chargeShare)) }
    var notice: String {
        "\(tenths * 10)% " + (chargeShare > requestShare ? "cost cap" : "of calls")
    }
    var requestSummary: String { "\(requests) of \(Self.requestLimit) attempts" }
    var costSummary: String { String(format: "$%.6f of $%.0f reported", reported, Self.reportedLimit) }
}

enum Pace: Int, CaseIterable {
    case deliberate, balanced, fast
    var label: String { ["Deliberate", "Balanced", "Fast"][rawValue] }
    var motion: Int { [240, 82, 22][rawValue] }
    var interval: Int { [210, 60, 15][rawValue] }
    var burst: Int { [2, 8, 18][rawValue] }

    /// Read the current pace for each dispatch. Keep a grapheme intact and
    /// isolate newlines and tabs so Cocoa never drops the rest of a key event.
    func takeText(_ remaining: inout Substring) -> String {
        var chunk = ""
        while let c = remaining.first {
            let separate = c.isNewline || c == "\t"
            if !chunk.isEmpty && (separate || chunk.utf16.count + c.utf16.count > burst) { break }
            chunk.append(remaining.removeFirst())
            if separate { break }
        }
        return chunk
    }
}
/// Accessibility selections are UTF-16 offsets. Reject ranges that split a character.
func checkedSelection(_ range: NSRange, in original: String) -> Range<String.Index>? {
    guard range.location >= 0, range.length >= 0, range.location <= original.utf16.count,
        range.length <= original.utf16.count - range.location,
        let valid = Range(range, in: original),
        // Check both grapheme boundaries without walking from the start for every receipt.
        valid.lowerBound.samePosition(in: original) != nil,
        valid.upperBound.samePosition(in: original) != nil,
        NSRange(valid, in: original) == range else { return nil }
    return valid
}

func replacingSelection(_ range: NSRange, in original: String, with inserted: String) -> String? {
    EditCursor(original, selection: range)?.replacing(with: inserted)
}

/// One bounded edit, local to the current typing call. Compare strings on
/// each side of the selection, since an editor can normalize Unicode and
/// expose a different UTF-16 offset for the same logical insertion point.
struct EditCursor: Equatable {
    private var before, selected, after: String
    init?(_ text: String, selection: NSRange) {
        guard let r = checkedSelection(selection, in: text) else { return nil }
        before = String(text[..<r.lowerBound])
        selected = String(text[r])
        after = String(text[r.upperBound...])
    }
    // Compare the original AX representation before handing off a verified
    // selection. Later typing receipts still permit editor normalization.
    func matches(bytes: [UInt8], range: NSRange) -> Bool {
        before.utf16.count == range.location && selected.utf16.count == range.length
            && (before + selected + after).utf8.elementsEqual(bytes)
    }
    var content: String { before + selected + after }
    func covers(_ text: String) -> Bool {
        before.isEmpty && after.isEmpty && selected.utf8.elementsEqual(text.utf8)
    }
    // Between two reads of one selection, even a change in encoding
    // invalidates the original AX offsets. Normal typing can still normalize.
    func identical(to other: Self) -> Bool {
        before.utf8.elementsEqual(other.before.utf8) && selected.utf8.elementsEqual(other.selected.utf8)
            && after.utf8.elementsEqual(other.after.utf8)
    }
    var startsEmpty: Bool { before.isEmpty && selected.isEmpty && after.isEmpty }
    func isAtEnd(of text: String) -> Bool { before == text && selected.isEmpty && after.isEmpty }
    func replacing(with text: String) -> String { before + text + after }
    mutating func insert(_ chunk: String) {
        before += chunk
        selected = ""
    }
}

/// Never post a second chunk while the readable editor still shows the
/// first chunk's initial state. A different selection or text stops the edit.
struct EditProgress {
    enum Receipt { case ready, pending, changed }
    private var expected: EditCursor
    private var previous: EditCursor?
    private let exact: Bool
    init(_ start: EditCursor, exact: Bool = false) {
        expected = start
        self.exact = exact
    }
    mutating func posted(_ chunk: String) {
        previous = expected
        expected.insert(chunk)
    }
    func receipt(_ current: EditCursor?) -> Receipt {
        guard let current else { return .changed }
        if exact, previous == nil { return current.identical(to: expected) ? .ready : .changed }
        if current == expected { return .ready }
        return current == previous ? .pending : .changed
    }
    func receipt(_ initial: EditCursor?, recheck: () throws -> EditCursor?) rethrows -> Receipt {
        let result = receipt(initial)
        guard result == .ready else { return result }
        guard let initial else { return .changed }
        return try recheck()?.identical(to: initial) == true ? .ready : .changed
    }
}

/// Compute AX offsets from the editor's *current* UTF-16 encoding. An editor
/// may normalize Unicode, leaving an equal heading with a different length.
func draftBodyRange(in visible: String, original: String, header: String, inFlight: Bool, retained: String = "") -> NSRange? {
    // A second correction may arrive after a middle edit has typed only
    // part of the replacement. The untouched ending must still be present.
    guard visible == original || (inFlight && visible.hasSuffix(retained) && original.hasSuffix(retained)
        && original.dropLast(retained.count).hasPrefix(visible.dropLast(retained.count))),
          visible.hasPrefix(header),
          let start = visible.index(visible.startIndex, offsetBy: header.count, limitedBy: visible.endIndex)
    else { return nil }
    return NSRange(start..<visible.endIndex, in: visible)
}

struct Step: Equatable {
    let op: String
    var arg: String = ""
    var nums: [Int] = []
    init(_ op: String, _ arg: String = "", _ nums: [Int] = []) {
        self.op = op
        self.arg = arg
        self.nums = nums
    }
    var description: String { ([op] + nums.map(String.init) + [arg]).joined(separator: " ").trim }
    // Keep all arguments and labels intact for the user's one-time approval.
    // Quoting makes trailing whitespace and control characters visible.
    func reviewText(app: String, label: String) -> String {
        let name = op == "hit" ? "Click" : op.prefix(1).uppercased() + op.dropFirst()
        var parts = [name] + nums.map(String.init)
        if !arg.isEmpty { parts.append(arg.debugDescription) }
        if !label.isEmpty && label != arg { parts.append("on " + label.debugDescription) }
        let action = parts.joined(separator: " ")
        return app.isEmpty ? action : app + " • " + action
    }
    var keyboard: Bool { ["key", "type", "hold"].contains(op) }
    var positionedPointer: Bool {
        ["click", "double", "right", "move", "drag"].contains(op) || op == "scroll" && nums.count == 3
    }
    var overlayControl: Bool { ["clear", "style", "resize"].contains(op) }
    var navigates: Bool { op == "open" || op == "switch" }
    var writes: Bool {
        navigates || ["tab", "menu", "click", "double", "right", "move", "drag", "stroke", "scroll", "type", "key", "hit", "track", "hold"]
            .contains(op)
    }
    static func parse(_ raw: String) throws -> Step {
        var words = raw.trim.split(maxSplits: 1, whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { throw Problem("Empty action") }
        let op = words.removeFirst().lowercased()
        let counts = [
            "click": 2, "double": 2, "right": 2, "move": 2, "drag": 4, "stroke": 4, "scroll": 1, "wait": 1, "circle": 2,
            "arrow": 4, "box": 4, "note": 2, "track": 1, "watch": 1, "hold": 1,
        ]
        guard
            counts[op] != nil
                || ["key", "type", "open", "menu", "hit", "show", "say", "clear", "look", "done", "style", "review"]
                    .contains(op)
        else { throw Problem("Unknown action. Stopped.") }
        var tail = words.first?.trim ?? ""
        var numbers = [Int]()
        let arity = op == "scroll" && tail.split(whereSeparator: \.isWhitespace).count == 3 ? 3 : counts[op] ?? 0
        for index in 0..<arity {
            let a = tail.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            guard let first = a.first, let n = Int(first) else { throw Problem("Invalid action coordinates") }
            let bounds: ClosedRange<Int>
            switch op {
            case "wait", "hold": bounds = 0...5000
            case "scroll" where index == arity - 1: bounds = -1500...1500
            case "track", "watch": bounds = 1...120
            default: bounds = 0...1000
            }
            guard bounds.contains(n) else { throw Problem("Action outside allowed range") }
            numbers.append(n)
            tail = a.count > 1 ? String(a[1]).trim : ""
        }
        if ["key", "type", "open", "menu", "hit", "show", "say", "note", "style", "track", "hold", "review"].contains(
            op)
        {
            guard !tail.isEmpty && tail.utf8.count <= 5000 else {
                throw Problem("Missing or oversized action text")
            }
        } else if !tail.isEmpty {
            throw Problem("Unexpected action parameters")
        }
        if op == "type" && tail.hasPrefix("\"") {
            guard let value = try? JSONDecoder().decode(String.self, from: Data(tail.utf8)) else {
                throw Problem("Bad text quoting")
            }
            tail = value
        }
        if op == "type" {
            guard !tail.isEmpty, !tail.unicodeScalars.contains(where: { $0.value == 0 }) else {
                throw Problem("Empty or invalid text payload.")
            }
        }
        if op == "menu", !Local.validMenuTitle(tail) { throw Problem("Expected one top-level menu name.") }
        return Step(op, tail, numbers)
    }
}
/// A clean provider stop after a lone read-only reply contains no pending action.
/// Never infer completion for writes, missing transport trailers or partial output.
struct PlanBoundary {
    private(set) var count = 0
    private(set) var terminal = false
    private var answerOnly = false
    mutating func accept(_ step: Step) throws {
        guard !terminal, count < 30 else { throw Problem("Plan exceeded its boundary.") }
        count += 1
        answerOnly = count == 1 && step.op == "say"
        terminal = ["done", "look", "watch"].contains(step.op)
    }
    func finish(cleanStop: Bool) throws -> Step? {
        if terminal { return nil }
        guard cleanStop && answerOnly else {
            throw Problem("Incomplete plan. Check the last action before continuing.")
        }
        return Step("done")
    }
}

/// A named portion of a single window. Reserved but incomplete requests
/// cannot fall back to the full-display planner.
struct WindowRegion {
    static let edgePattern = #"(?:top|bottom|left|right) +(?:half|third)"#
    static let observationPattern = #"(?:\#(edgePattern)|cent(?:er|re))"#
    let label: String
    private let edge: CGRectEdge?
    private let divisions: CGFloat

    init?(_ name: String) {
        let parts = name.lowercased().split(separator: " ")
        if parts == ["center"] || parts == ["centre"] {
            edge = nil
            divisions = 8
            label = "center"
            return
        }
        guard parts.count == 2 else { return nil }
        let side = parts[0], size = parts[1]
        switch side {
        case "left": edge = .minXEdge
        case "right": edge = .maxXEdge
        case "top": edge = .minYEdge
        case "bottom": edge = .maxYEdge
        default: return nil
        }
        guard size == "half" || size == "third" else { return nil }
        divisions = size == "half" ? 2 : 3
        label = "\(side) \(size)"
    }

    static func valid(_ box: CGRect) -> Bool {
        !box.isInfinite && box.size.width >= 1 && box.size.height >= 1 &&
            box.minX.isFinite && box.minY.isFinite && box.maxX.isFinite && box.maxY.isFinite &&
            box.minX < box.maxX && box.minY < box.maxY
    }

    func area(in bounds: CGRect) -> CGRect? {
        guard Self.valid(bounds) else { return nil }
        // Keep each outer edge anchored when rounding the fractional slice inward.
        var left = bounds.minX, right = bounds.maxX, top = bounds.minY, bottom = bounds.maxY
        switch edge {
        case .minXEdge: right = left + bounds.width / divisions
        case .maxXEdge: left = right - bounds.width / divisions
        case .minYEdge: bottom = top + bounds.height / divisions
        case .maxYEdge: top = bottom - bounds.height / divisions
        case nil:
            left += bounds.width / divisions
            right -= bounds.width / divisions
            top += bounds.height / divisions
            bottom -= bounds.height / divisions
        }
        let x = ceil(left), y = ceil(top)
        let box = CGRect(x: x, y: y, width: floor(right) - x, height: floor(bottom) - y)
        return Self.valid(box) && bounds.contains(box) ? box : nil
    }
}

struct WorkArea {
    let goal: String
    private let region: WindowRegion
    var label: String { region.label }
    private static let address = #"(?:(?:hey +)?friday[, ]+)?(?:please +)?"#

    static func claims(_ raw: String) -> Bool {
        let text = raw.trim
        // Reserve region cues even when a malformed prefix makes them unparseable.
        // A typo in the scope must never send a whole-screen image instead.
        return text.groups(#"(?:^|[\s,])\/work(?:\b|[_-])"#) != nil ||
            text.groups(#"\bwork\s+in\b[^\n]*\b(?:top|bottom|left|right|half|third|this window)\b"#) != nil
    }

    init?(_ raw: String) throws {
        guard Self.claims(raw) else { return nil }
        let invalid = Problem("Use /work-in followed by top, bottom, left or right, then half or third and a goal.")
        let region = WindowRegion.edgePattern
        guard raw.utf8.count <= 1500, Self.singleLine(raw),
              let parts = raw.trim.groups(#"^/work-in +(\#(region)) +(.+)$"#) ??
                raw.trim.groups(#"^\#(Self.address)work +in +the +(\#(region)) +of +this +window(?:[,:.] *| +)(.+)$"#),
              let area = WindowRegion(parts[1])
        else { throw invalid }
        let goal = parts[2].trim
        try Local.checkSharing(goal)
        guard goal.contains(where: { $0.isLetter || $0.isNumber }), !goal.contains("/"),
              !Self.claims(goal), !ArrowLoop.claims(goal), WatchRequest(goal) == nil,
              !Local.risk(goal), !Local.mentionsConversation(goal), !Local.stop(goal), !Local.mute(goal),
              !Local.containsControl(goal, microphone: true), !Local.containsControl(goal, microphone: false),
              goal.groups(#"[,. ]+(?:and|then)\s+(?:stop (?:listening|working)|mute(?: yourself| the microphone)?|stop|cancel|halt)(?=[.!?]?$)"#) == nil
        else { throw invalid }
        self.region = area
        self.goal = goal
    }

    var readOnly: Bool { Guidance.readOnly(goal) }

    private static func singleLine(_ text: String) -> Bool {
        text.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil &&
            !text.unicodeScalars.contains(where: { $0.properties.isBidiControl })
    }

    static func valid(_ box: CGRect) -> Bool {
        WindowRegion.valid(box)
    }

    func area(in bounds: CGRect) -> CGRect? {
        region.area(in: bounds)
    }

    static func acceptsReply(_ step: Step, at index: Int) -> Bool {
        permits(step) && (index == 0 && ["click", "say"].contains(step.op) || index == 1 && step.op == "done")
    }

    static func permits(_ step: Step) -> Bool {
        if step.positionedPointer {
            return step.arg.isEmpty && step.nums.count == (step.op == "drag" ? 4 : 2) &&
                step.nums.allSatisfy { (0...1000).contains($0) }
        }
        guard step.nums.isEmpty else { return false }
        switch step.op {
        case "look", "done": return step.arg.isEmpty
        case "say": return !step.arg.trim.isEmpty && step.arg.utf8.count <= 5000 && singleLine(step.arg)
        default: return false
        }
    }
}

/// Typed or final spoken steering has one grammar in both voice modes.
struct ArrowLoop {
    static let shortLimit = 12
    static let maxMoves = 90
    static let extendedSeconds = 30
    let goal: String
    let limit: Int
    let rule: Rule?
    let modelPolicy: Bool
    let observedRegion: WindowRegion?
    var extended: Bool { limit > Self.shortLimit }

    struct Rule: Equatable {
        enum Order: String { case repeatKey = "repeat", cycle, prefer }
        let order: Order
        let keys: [String]
        var command: String { order.rawValue + " " + keys.joined(separator: " ") }

        init?(order: Order, keys: [String]) {
            guard keys.count <= ArrowLoop.maxMoves, keys.allSatisfy(Local.directions.contains),
                  order == .repeatKey ? keys.count == 1 : keys.count > 1,
                  order != .prefer || Set(keys).count == keys.count else { return nil }
            self.order = order
            self.keys = keys
        }

        init?(_ goal: String) throws {
            let invalid = Problem("After locally, say repeat and one arrow, or cycle or prefer and an ordered list of arrows.")
            let words = goal.lowercased()
            let ruleWord = #"(?:repeat|cycle|prefer)\b"#
            if words.groups(#"^local(?:ly)?\#(ruleWord)"#) != nil { throw invalid }
            let marker = #"(?:locally\b|local(?=[\s\p{P}]+\#(ruleWord)))"#
            guard let phrase = words.groups(#"^\#(marker)[ ,:]*(.*)$"#)?[1].trim else { return nil }
            let parts = phrase.split(separator: " ", maxSplits: 1).map(String.init)
            guard let verb = parts.first, let order = Order(rawValue: verb) else { throw invalid }
            let arrow = "(?:" + Local.directions.joined(separator: "|") + ")"
            let separator = #"(?: *, *(?:and +|then +)?| +(?:(?:and then|and|then) +)?)"#
            guard parts.count == 2,
                  let list = parts[1].groups("^(\(arrow)(?:\(separator)\(arrow))*)[.!]?$")?[1]
            else { throw invalid }
            let keys = list.split { $0 == " " || $0 == "," }.map(String.init).filter(Local.directions.contains)
            guard let rule = Self(order: order, keys: keys) else { throw invalid }
            self = rule
        }

        func next(excluding exhausted: [String], cursor: inout Int) -> String? {
            if order != .cycle { return keys.first { !exhausted.contains($0) } }
            for _ in keys {
                let key = keys[cursor]
                cursor = (cursor + 1) % keys.count
                if !exhausted.contains(key) { return key }
            }
            return nil
        }
    }

    // A spoken handoff has to state both the action and its maximum size.
    // Keep malformed requests away from the general desktop planner.
    // Speech recognition can lose the leading verb. A move budget still
    // cannot authorize sending the full desktop to the ordinary planner.
    private static let cue = #"\b(?:steer\b|take[\s\p{P}\p{Cf}]*over\b|(?:for|up\s+to)\s+(?:up\s+to\s+)?[\p{L}\p{N}]+(?:[- ][\p{L}]+)?\s+moves?\b)"#
    private static let address = #"^(?:(?:hey +)?friday[, ]+)?(?:please +)?"#
    private static let lead = #"(?:steer(?: +with +a +rule)? +(?:for(?: +up +to)?|up +to)|take +over +for)\b"#
    private static let quantity = #"(?:[1-9][0-9]?|[a-z]+(?:[- ][a-z]+)?)"#
    private static let words: [String] = {
        let format = NumberFormatter()
        format.locale = Locale(identifier: "en_US")
        format.numberStyle = .spellOut
        return (1...maxMoves).map {
            (format.string(from: NSNumber(value: $0)) ?? String($0)).replacingOccurrences(of: "-", with: " ")
        }
    }()

    // Readers can spell the same move budget as digits or words.
    // Compare only that slot. Never rewrite the goal or authorize a command here.
    static func speechWords(_ text: String) -> String {
        let plain = Local.steeringWords(text)
        guard plain.contains("steer") || plain.contains("take over"),
              let match = plain.groups(#"(\#(address)\#(lead) )([1-9][0-9]?\b|[a-z]+(?:[- ][a-z]+)?(?=$| +m(?:o(?:v(?:e(?:s)?)?)?)?\b))(.*)$"#),
              let n = Int(match[2]) ?? words.firstIndex(of: match[2].replacingOccurrences(of: "-", with: " ")).map({ $0 + 1 }),
              (1...maxMoves).contains(n) else { return plain }
        return match[1] + words[n - 1] + match[3]
    }

    static func claims(_ raw: String) -> Bool {
        if raw.trim.lowercased().hasPrefix("/steer") { return true }
        guard raw.groups(cue) != nil else { return false }
        return Local.commands(raw) == nil
    }

    init(_ raw: String, source: String) throws {
        let invalid = Problem("Say “Steer for three moves” followed by a goal, or type /steer or /steer-policy with a limit of 1–\(Self.maxMoves) and a goal.")
        guard raw.utf8.count <= 1500,
              raw.unicodeScalars.allSatisfy({ $0.properties.generalCategory != .control && !$0.properties.isBidiControl })
        else { throw invalid }
        let count: Int
        let instruction: String
        let modelPolicy: Bool
        let requiresDestination: Bool
        if source == "typed", let fields = raw.trim.groups(#"^/(steer(?:-policy)?) +([1-9][0-9]?) +(.+)$"#),
           let n = Int(fields[2]) {
            count = n
            instruction = fields[3].trim
            modelPolicy = fields[1].lowercased() == "steer-policy"
            requiresDestination = false
        } else {
            let spoken = #"\#(Self.address)(\#(Self.lead)) +(\#(Self.quantity)) +moves?[,.: ]+(.+)$"#
            guard source == "typed" || source == "voice", let fields = raw.trim.groups(spoken),
                  let n = Int(fields[2]) ?? Self.words.firstIndex(of: fields[2].lowercased().replacingOccurrences(of: "-", with: " ")).map({ $0 + 1 })
            else { throw invalid }
            count = n
            instruction = fields[3].trim
            modelPolicy = fields[1].groups(#"^steer +with +a +rule\b"#) != nil
            requiresDestination = fields[1].lowercased().hasPrefix("take ")
        }
        let goal: String
        if instruction.groups(#"^observe\b"#) != nil {
            let name = WindowRegion.observationPattern
            let separator = #"(?:(?: +of +this +window)?[,.:] *| +of +this +window +)"#
            guard let parts = instruction.groups(#"^observe +(?:the +)?(\#(name))\#(separator)(.+)$"#),
                  let region = WindowRegion(parts[1]) else {
                throw Problem("After ‘observe’, name the center, a half or a third of the window, then give a goal.")
            }
            observedRegion = region
            goal = parts[2].trim
        } else {
            observedRegion = nil
            goal = instruction
        }
        if requiresDestination {
            guard let destination = goal.groups(#"^towards? +(.+)$"#)?[1],
                  destination.contains(where: { $0.isLetter || $0.isNumber }) else { throw invalid }
        }
        let rule = try Rule(goal)
        if rule == nil { try Local.checkSharing(goal) }
        guard (1...Self.maxMoves).contains(count), goal.contains(where: { $0.isLetter || $0.isNumber }), goal.groups(Self.cue) == nil,
              !modelPolicy || rule == nil,
              !Local.containsControl(goal, microphone: true), !Local.containsControl(goal, microphone: false),
              !Local.stop(goal), !Local.mute(goal), !Local.risk(goal),
              !Local.mentionsConversation(goal), !Guidance.readOnly(goal), WatchRequest(goal) == nil,
              goal.groups(#"\b(?:observe\b|only +(?:the +)?\#(WindowRegion.edgePattern)\b|only +(?:the +)?cent(?:er|re) +of +(?:the|this) +window\b)"#) == nil,
              !Guidance.oneImage(goal) || count == 1,
              goal.canonical.groups(#"^(?:(?:to|towards?|at|for) +)?(?:it|this|that|there|here)$"#) == nil,
              goal.groups(#"/|\b(?:not|no|don['’]?t|never|without|stop|cancel|pause|press|type|click|open|launch)\b"#) == nil
        else { throw invalid }
        self.goal = goal
        limit = count
        self.rule = rule
        self.modelPolicy = modelPolicy
    }
}

enum Local {
    static func spokenNumber(_ raw: String) -> Double? {
        if let numeric = Double(raw), (0...9_999_999.999999).contains(numeric) { return numeric }
        let words = raw.lowercased()
            .replacingOccurrences(of: #"\b(hundred|thousand|million) and "#, with: "$1 ", options: .regularExpression)
            .replacingOccurrences(of: #"\b(twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety) (one|two|three|four|five|six|seven|eight|nine)\b"#,
                                  with: "$1-$2", options: .regularExpression)
        let format = NumberFormatter()
        format.locale = Locale(identifier: "en_US")
        format.numberStyle = .spellOut
        guard let number = format.number(from: words), (0...9_999_999).contains(number.doubleValue),
              format.string(from: number) == words else { return nil }
        return number.doubleValue
    }
    static let directions = ["left", "right", "up", "down"]
    private static let punctuationKeys = [
        "slash": "/", "forward slash": "/", "backslash": "\\", "comma": ",",
        "period": ".", "semicolon": ";", "equals": "=", "minus": "-",
        "apostrophe": "'", "grave accent": "`", "backtick": "`", "tilde": "~",
        "left bracket": "[", "right bracket": "]",
    ]
    private static let punctuationPattern = Set(punctuationKeys.keys).union(punctuationKeys.values)
        .sorted().map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
    private static let keyModifier = #"(?:command|cmd|control|ctrl|shift|alt|option|opt|⌘)"#
    private static let keySeparator = #"(?:\s*\+\s*|\s+plus\s+|\s+and\s+| +|-)"#
    private static let functionKey = #"(?:f ?|function key )[0-9]{1,2}"#
    private static let spaceKey = #"(?:the )?space(?: ?bar)?"#
    private static let punctuationGlyphs = Set(punctuationKeys.values)
        .sorted().map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
    static func keyName(_ name: String) -> String {
        if let punctuation = punctuationKeys[name] { return punctuation }
        if ["spacebar", "space bar", "the spacebar", "the space bar", "the space"].contains(name) { return "space" }
        if ["page up", "page down", "forward delete"].contains(name) {
            return name.replacingOccurrences(of: " ", with: "")
        }
        if let number = name.groups(#"^(?:f |function key )([0-9]{1,2})$"#)?[1] { return "f" + number }
        return name
    }
    private static let address = #"(?:(?:hey|please) (?=(?:friday|takeoff) ))?"# + Guidance.prefix
    private static let disconnect = #"(mute(?: yourself| the microphone)?|stop listening|hang up|disconnect voice)(?: \#(urgency))?(?: please)?"#
    private static let halt = #"(?:stop|cancel|halt|abort|pause|never ?mind|that['’]s enough)\b"#
    private static let urgency = #"(?:(?:right )?now|immediately)"#
    private static let target = #" (?:(?:it|that|working|(?:the|this) (?:task|action)|all work|everything)(?: \#(urgency))?|\#(urgency)|please)(?: please)?"#

    // Within a question require a complete control phrase. Dictation can use
    // a comma or dash instead of a period. Keep periods inside names intact.
    static func containsControl(_ request: String, microphone: Bool) -> Bool {
        let separator = #"(?:[!?;,—–]|\.(?=\s|$))"#
        let begin = #"(?:^|\#(separator)|\bthen\s+|\s+(?=please\b))\s*"#
        let command = microphone ? disconnect : halt + "(?:" + target + ")?"
        return request.groups(begin + address + command + #"\s*(?=$|\#(separator))"#) != nil
    }
    private static func request(_ s: String) -> String {
        s.canonical.replacingOccurrences(of: #"[.,!?\s]+"#, with: " ", options: .regularExpression)
    }
    static func mute(_ s: String, final: Bool = true) -> Bool {
        guard let match = request(s).groups("^" + address + disconnect + "$")
        else { return false }
        // A bare partial can still name a video or another application.
        return final || match[1] != "mute"
    }
    static func stop(_ s: String, exact: Bool = false) -> Bool {
        let phrase = request(s)
        guard let match = phrase.groups("^(" + address + ")" + halt + "(.*)$") else { return false }
        if match[2].isEmpty { return true }
        guard !exact else { return false }
        // Keep a direct interruption immediate. Do not turn a longer,
        // indirect request like “Could you pause the video?” into a Stop.
        return match[1].groups(#"^(?:(?:hey |please )?(?:friday|takeoff) )?(?:please )?$"#) != nil
            || match[2].groups("^" + target + "$") != nil
            || mute(phrase)
    }
    // Only complete control requests can steer in place. Do not consume
    // literal text, media controls, new goals or a trailing instruction.
    enum Steering: Equatable { case proceed, pace(Pace) }
    static let continuation = #"(?:keep (?:going|working)|while you(?: work|(?: are|['’]re) (?:working|doing that)))"#
    static func steeringWords(_ text: String) -> String {
        text.lowercased().replacingOccurrences(
            of: #"[\s,.!?;:—–]+"#, with: " ", options: .regularExpression).trim
    }
    static func steering(_ text: String, active: Bool) -> Steering? {
        guard text.utf8.count <= 256 else { return nil }
        let phrase = steeringWords(text)
        let lead = "^" + address
        let noStop = #"(?:do not|don['’]t|never) stop(?: (?:working|now|yet))?"#
        let keepWorking = #"(?:keep (?:going|working)|continue)"#
        let continueWithoutStopping = #"(?:\#(continuation)|continue) (?:(?:and|but) )?\#(noStop)"#
        if active, phrase.groups(lead + #"(?:\#(keepWorking)|\#(noStop)|\#(continueWithoutStopping))(?: please)?$"#) != nil {
            return .proceed
        }
        // A continuation can precede a complete request (including its
        // address) or follow it. Only a pace change may fill the other clause.
        let before = active ? #"(?:\#(continuation) (?:(?:and|but) )?\#(address))?"# : ""
        let after = active ? #"(?: (?:and )?\#(continuation)(?: please)?)?"# : ""
        // "Normal mode" exits directions mode. Only an explicit speed
        // request restores Balanced without replacing the current work.
        let prefix = active ? #"(?:(?:use|(?:go )?back to) |at )?"# : #"(?:(?:use|(?:go )?back to) )?"#
        let balanced = prefix + #"(?:normal|balanced) (?:action )?speed"#
        let speed = #"((?:go )?(?:faster|slower)|speed up|slow down|\#(balanced))(?: please)?"#
        guard let match = phrase.groups(lead + before + speed + after + "$")
        else { return nil }
        if match[1].hasSuffix(" speed") { return .pace(.balanced) }
        return .pace(match[1].contains("slow") ? .deliberate : .fast)
    }

    // References and browser UI belong to the current context, never to app lookup.
    static func mentionsConversation(_ text: String) -> Bool {
        text.groups(#"\b(?:dm|direct[ -]message|conversation|message thread)(?:['’]?s)?\b|\bmessages? (?:from|with)\b"#) != nil
    }
    static func inAppTarget(_ name: String) -> Bool {
        mentionsConversation(name) || name.canonical.groups(#"^(?:it|this|that|there|that one|this one|(?:the )?(?:current|next|previous) (?:page|window))$|\b(?:tab|link|button|sidebar|channel|conversation|thread|menu item)(?: (?:on|in|at|to|above|below|inside|called|named) .*)?$"#) != nil
    }
    static func menuTarget(_ name: String) -> Bool {
        !name.canonical.hasSuffix(".app") &&
            name.canonical.groups(#"\bmenus?(?:$|[, ]+(?:in|on|and|then|to|of|for|before|after|called|named) )"#) != nil
    }
    static func startsWithMenuRequest(_ goal: String) -> Bool {
        let text = navigationText(goal).canonical
        let first = text.groups(#"^(.+?)[, ]+(?:and then |then |and (?=(?:open|show|click|press|search|type|select)\b)).+$"#)?[1] ?? text
        return first.groups(#"^(?:open|show|click|launch) "#) != nil && menuTarget(first)
    }
    static func validMenuTitle(_ name: String) -> Bool {
        name.utf8.count <= 96 && name.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) &&
            !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }
    static func menuTitle(_ text: String) -> String? {
        guard let name = text.groups(#"^(?:open|show|click) (?:the )?(.{1,80}?) menu(?: in the menu bar)?$"#)?[1],
              validMenuTitle(name), !["the", "a", "an"].contains(name), !menuTarget(name),
              !name.hasPrefix("me "), name.groups(#"\b(?:how to|and then|then|and (?:open|show|click|press|type|select|search))\b"#) == nil
        else { return nil }
        return name
    }

    // Only strip lead-ins for standalone navigation. Preserve literal text in edits.
    static func navigationText(_ raw: String) -> String {
        raw.trim.replacingOccurrences(
            of: #"^(?:(?:ok(?:ay)?|yeah|right|please|just|(?:friday|takeoff)|can we|could we|can you|could you|let['’]s)[, .!]+)+(?=(?:open|launch|switch to|scroll|go back|go to|get back|use spotlight)\b)"#,
            with: "", options: [.regularExpression, .caseInsensitive])
    }
    static func scrollSide(_ goal: String) -> String {
        let s = goal.canonical
        guard s.groups(#"\bscroll\b"#) != nil,
              s.groups(#"\b(?:then|not|don't|don’t|except|instead)\b"#) == nil else { return "" }
        let sides = ["left", "right"].filter { s.groups(#"\b"# + $0 + #"\b"#) != nil }
        guard sides.count == 1, s.groups(#"\bon (?:the )?(?:far )?(left|right)\b"#) != nil else { return "" }
        return sides[0]
    }
    static func explicitScroll(_ goal: String) -> (pixels: Int, needsPoint: Bool)? {
        let request = navigationText(goal).requestClauses
        let action = #"(?:scroll|move|open|click|press|select|type)"#
        guard request.groups(#"\b(?:then|instead|unless|until|roughly|about)\b|[.!?;]\s*\#(action)\b|\band \#(action)\b"#) == nil,
              let first = request.groups(#"^[^.!?;]+"#)?[0],
              let fields = first.trim.groups(
                #"^scroll (up|down) (?:by )?([a-z0-9-]+(?: [a-z0-9-]+){0,5}) pixels?(?: (?:in|inside|within|on) (.{1,160}))?$"#),
              let number = spokenNumber(fields[2]), let count = Int(exactly: number), (1...1500).contains(count)
        else { return nil }
        return (fields[1].canonical == "up" ? count : -count, !fields[3].isEmpty)
    }
    static func applyExplicitScroll(_ step: Step, request: (pixels: Int, needsPoint: Bool)?) throws -> Step {
        guard let request, step.writes else { return step }
        guard step.op == "scroll", step.nums.count == 1 || step.positionedPointer else {
            throw Problem("Only the requested scroll is authorized. No input sent.")
        }
        guard !request.needsPoint || step.positionedPointer else {
            throw Problem("Couldn’t verify which scroll pane to use. No scroll sent.")
        }
        var result = step
        result.nums[result.nums.count - 1] = request.pixels
        return result
    }
    static func commands(_ raw: String) -> [Step]? { try? checkedCommands(raw) }

    // A list supplied as one complete instruction is sequential, never a
    // modifier chord. Don't expand a prefix of a mixed request or a literal.
    static func checkedCommands(_ raw: String) throws -> [Step]? {
        let limit = 20
        guard raw.utf8.count <= 5000 else { return nil }
        if let keys = arrowList(raw) {
            guard keys.count <= limit else { throw Problem("Ask for up to \(limit) arrow keys at once.") }
            return keys
        }
        let steps = commands(raw, remaining: limit)
        if let steps, steps.count > 1, steps.contains(where: { $0.op == "menu" }) { return nil }
        return steps
    }

    // The live speech queue has room for one active press and three more.
    static let rapidLimit = 4
    static func rapidList(_ raw: String) -> [Step]? {
        guard raw.utf8.count <= 256, let keys = arrowList(raw), keys.count <= rapidLimit else { return nil }
        return keys
    }

    private static func arrowList(_ raw: String) -> [Step]? {
        let direction = "(?:" + directions.joined(separator: "|") + ")"
        // Commit the optional alias here. Repeated "left arrow right"
        // would otherwise branch over which key the word belongs to.
        let arrow = #"(?>arrow\h+\#(direction)|\#(direction)(?:\h+arrow)?)"#
        let join = #"(?:\h*,\h*|\h+)(?:(?:and(?:\h+then)?|then)\h+)?(?:(?:press|hit)\h+)?"#
        if let list = raw.trim.groups(
            #"^\#(Guidance.prefix)(?:press|hit)\h+(\#(arrow)(?:\#(join)\#(arrow))+)(?:\h+please)?[.!?]?$"#
        )?[1] {
            let words = list.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == "," })
                .filter { directions.contains(String($0)) }
            return words.map { Step("key", String($0)) }
        }
        return nil
    }

    private static func commands(_ raw: String, remaining: Int) -> [Step]? {
        let text = raw.trim.replacingOccurrences(
            of: #"^(?:please |actually[, ]+|instead[, ]+|(?:friday|takeoff)[, ]+|can you |could you |you (?=open |launch ))+"#, with: "",
            options: [.regularExpression, .caseInsensitive])
        guard text.utf8.count <= 5000, remaining > 0 else { return nil }
        // A literal or note owns the rest of its clause, including any words
        // that look like another command. Limit actual steps, not connectors.
        if let m = text.groups(
            #"^(?:add (?:a )?note|display (?:a )?note|put (?:a )?note|show (?:a )?note|write on (?:the )?screen)(?: (?:saying|that says|reading))?[: ]+(.+)$"#
        ) {
            return [Step("say", m[1])]
        }
        if let m = text.groups(#"^(?:type|enter text|insert text|write literally)\s+(.+)$"#) {
            var value = m[1]
            if value.hasPrefix("\"") && value.hasSuffix("\"") { value = String(value.dropFirst().dropLast()) }
            return [Step("type", value)]
        }
        if let parts = text.groups(
            #"^(.+?)\s*(?:,?\s+(?:and )?then |,?\s+and (?=(?:press|click|type|open|show|scroll) ))(.+)$"#),
            let first = commands(parts[1], remaining: remaining)
        {
            guard let rest = commands(parts[2], remaining: remaining - first.count) else { return nil }
            return first + rest
        }
        let s = navigationText(text).canonical
        if s == "select all" { return [Step("key", "cmd+a")] }
        if let title = menuTitle(s) { return [Step("menu", title)] }
        if ["click it", "press it", "click that", "do it", "click there", "click on it"].contains(s) {
            return [Step("hit", "it")]
        }
        if [
            "clear", "clear that", "clear overlays", "clear drawings", "clear annotations", "remove that",
            "clear the drawings", "clear the screen", "clear the overlay",
        ].contains(s) {
            return [Step("clear")]
        }
        let color = #"(red|green|blue|yellow|black|white|purple|orange|pink|teal|#[0-9a-f]{6})"#
        if let m = s.groups(#"^(?:make|change|set) (it|that|this|the note|the overlay|(?:your |the )?(?:overlay )?(?:text|background)(?: of the text)?(?: color)?) (?:to )?\#(color)$"#) {
            return [Step("style", m[1].contains("background") ? "keep \(m[2])" : "\(m[2]) keep")]
        }
        if let m = s.groups(
            #"^(?:make|change|set) (?:it|that|this|the note|the text|your text) (?:a little )?(bigger|larger|smaller|huge|tiny)$"#
        ) {
            return [Step("resize", m[1])]
        }
        if let spoken = text.trim.groups(#"^([A-Z]{2,8}),? open up[.!?]*$"#), spoken[1] == spoken[1].uppercased() {
            return [Step("open", spoken[1].lowercased())]
        }
        if let m = s.groups(#"^(open|launch|switch to)\s+(.+)$"#) ?? s.groups(#"^(bring)\s+(.+)\s+up$"#) {
            let op = m[1] == "switch to" ? "switch" : "open"
            var name = m[2].trim
            if name == "up" { return [Step("say", "Which app should I open?")] }
            if m[1] == "open", let up = name.groups(#"^up[, ]+(.+)$"#) { name = up[1] }
            if let correction = name.groups(#"^.+\bactually[, ]+(.+)$"#) {
                name = correction[1]
                if stop(name) { return [Step("stop")] }
                if name.groups(#"^(open|launch|switch to|bring) "#) != nil { return commands(name, remaining: remaining) }
            }
            if fileTarget(name) { return [Step("document", name)] }
            if let tab = name.groups(#"^(?:the )?(.{1,80}?) (?:browser )?tab(?: on (?:the )?(left|right))?$"#),
               !["a new", "new", "another", "next", "previous", "this", "that"].contains(tab[1]) {
                return [Step("tab", tab[1], tab[2].isEmpty ? [] : [tab[2] == "left" ? -1 : 1])]
            }
            if inAppTarget(name) || menuTarget(name) { return nil }
            if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
            return [Step(op, name)]
        }
        if directions.contains(s) { return [Step("key", s)] }
        if let m = s.groups(#"^hold (?:down )?([a-z0-9]+)(?: for (\d+) seconds?)?$"#) {
            return [Step("hold", m[1], [min(5, Int(m[2]) ?? 1) * 1000])]
        }
        // Keep the original punctuation here. Canonical text would trim
        // the final slash or bracket and leave a different shortcut.
        let symbol = text.groups(#"^(?:(?:press|hit|use) )?((?:\#(keyModifier)\#(keySeparator))+)(\#(punctuationPattern))(?: please)?[.!?]?$"#)
            ?? text.groups(#"^(?:(?:press|hit|use) )?(\#(keyModifier))(\#(punctuationGlyphs))(?: please)?[.!?]?$"#)
        if let symbol {
            let modifiers = symbol[1].lowercased().split(whereSeparator: {
                $0.isWhitespace || $0 == "+" || $0 == "-"
            }).filter { $0 != "and" && $0 != "plus" }
            let glyph = symbol[2].lowercased()
            let names = modifiers.map { ["command", "⌘"].contains($0) ? "cmd" : String($0) }
            return [Step("key", (names + [keyName(glyph)]).joined(separator: "+"))]
        }
        if let m = text.groups(#"^(?:press|hit|use) (?:the )?(\#(punctuationPattern)|\#(functionKey)|\#(spaceKey))(?: key)?(?: please)?[.!?]?$"#) {
            return [Step("key", keyName(m[1].lowercased()))]
        }
        if let m = text.groups(#"^(?:(?:press|hit|use) )?((?:\#(keyModifier)\#(keySeparator))+)([a-z0-9]|tab|\#(spaceKey)|return|enter|escape|left|right|up|down|delete|backspace|forward ?delete|home|end|page ?(?:up|down)|\#(functionKey))(?: please)?[.!?]?$"#) {
            let names = m[1].lowercased().split(whereSeparator: {
                $0.isWhitespace || $0 == "+" || $0 == "-"
            }).filter { $0 != "and" && $0 != "plus" }.map(String.init)
            return [Step("key", (names + [keyName(m[2].lowercased())]).joined(separator: "+"))]
        }
        // Keep a malformed explicit chord in local key validation. Do not
        // let a model reinterpret it or silently remove part of the chord.
        if let m = text.groups(#"^(?:(?:press|hit|use) )?(\#(keyModifier)\s*\+.{0,64})$"#) {
            return [Step("key", m[1].lowercased())]
        }
        if let m = text.groups(#"^(?:press|hit) ([a-z0-9 +\-]{1,32})[.!?]?$"#) { return [Step("key", m[1].lowercased())] }
        if let m = s.groups(#"^scroll (up|down)(?: (?:the )?page)?(?: on (?:the )?(?:far )?(left|right))?(?: at all| please)?$"#) {
            return [Step("scroll", m[2], [m[1] == "up" ? 470 : -470])]
        }
        if let m = s.groups(#"^scroll (?:on (?:the )?(?:locations|channels|list|sidebar) )?on (?:the )?(?:far )?(left|right)(?: please)?$"#) {
            return [Step("scroll", m[1], [-470])]
        }
        if let m = s.groups(#"^scroll (up|down)(?: (\d{1,4})(?: pixels)?)?$"#) {
            return [Step("scroll", "", [min(1500, Int(m[2]) ?? 470) * (m[1] == "up" ? 1 : -1)])]
        }
        if let m = s.groups(
            #"^(?:keep clicking|follow|track|click|repeatedly click) (?:on )?(?:the )?(?:moving )?(blue|red|green|yellow|purple|orange) (?:square|target|dot|circle|box)(?: as fast as (?:possible|you can))?(?: for (\d+) seconds?)?$"#
        ) {
            return [Step("track", m[1], [max(1, min(120, Int(m[2]) ?? (s.hasPrefix("click ") ? 1 : 60)))])]
        }
        if let m = text.groups(
            #"^(?:draw|add|put|place|show) (?:an? )?arrow (?:pointing )?(?:at|to|toward|on) (?:the )?(.{1,80}?)(?: button| control)?[?.!]*$"#
        ), !s.contains(" and ") {
            return [Step("indicate", m[1])]
        }
        if let m = text.groups(
            #"^(click on|click|show me where|show me|point to|circle|highlight|where is|show)\s+(?:on )?(?:the )?(.{1,80}?)(?: button| control)?[?.!]*$"#
        ), !s.contains(" and ") {
            return [Step(m[1].canonical.contains("click") ? "hit" : "show", m[2])]
        }
        if let m = s.groups(#"^wait (\d+) (?:ms|milliseconds?)$"#) {
            return [Step("wait", "", [min(5000, Int(m[1]) ?? 100)])]
        }
        return nil
    }
    // This is an additional check on the user's instruction. The sharing
    // preference remains the authoritative way to disable remote requests.
    static func requiresLocal(_ request: String) -> Bool {
        let privacy = #"\b(?:offline|on[ -]device|locally|local[ -](?:only|processing)|keep\b[^.!?]{0,48}\b(?:local|private|confidential|on (?:my|this) (?:mac|computer|device)))\b"#
        let restrict = #"\b(?:do not|don['’]t|never|no|without)\s+(?:send(?:ing)?|shar(?:e|ing)|upload(?:ing|s)?|screen(?:[ -]?shots?|[ -]shar(?:e|ing)|[ -]captures?)|(?:(?:use|using|over|to|via|contact|contacting|call|calling)\s+(?:the )?)?(?:cloud|external|network|online|internet|openrouter|deepseek))\b"#
        return request.groups(privacy) != nil || request.groups(restrict) != nil
    }
    static func restrictSharing(_ request: String) -> Bool {
        requiresLocal(request) || sensitiveInput(request)
    }
    static func checkSharing(_ request: String) throws {
        if restrictSharing(request) {
            throw Problem("This request may be private. FRIDAY kept the instruction on this Mac.")
        }
    }
    // Use the same data categories for literal text, draft revisions and
    // destination labels. A button named Pin is also an ordinary action.
    static func sensitiveInput(_ text: String, field: Bool = false) -> Bool {
        let phrase = text.replacingOccurrences(of: #"[-_\s]+"#, with: " ", options: .regularExpression)
        if field, phrase.groups(#"\bpin\b"#) != nil { return true }
        return phrase.groups(
            #"\b(?:password|passcode|passphrase|secret|token|(?:private|api|access|recovery) key|(?:credit|debit) card|card number|(?:security|verification|one time|recovery) code|otp|cv[cv])\b"#
        ) != nil
    }
    static func risk(_ s: String) -> Bool {
        sensitiveInput(s) || s.groups(
            #"\b(send|submit|post|publish|share|upload|transfer|pay|purchase|order now|buy|checkout|delete|erase|remove|trash|unsubscribe|install|download|authorize|approve|confirm|allow|grant|sign in|log in|invite|reply|forward|empty bin|format disk|execute|run script)\b"#
        ) != nil
    }
    static func fileTarget(_ name: String) -> Bool {
        name.groups(#"[/\\:]|\.(?!app$)[^\s.]+$"#) != nil
    }
    // Older builds have no lease. Include previously shipped identifiers.
    static func controller(_ id: String) -> Bool {
        ["org.takeoff.desktop", "org.takeoff.desktop.local", "org.takeoff.desktop.friday", "org.takeoff.desktop.friday.local",
         "org.takeoff.desktop.preview", "org.takeoff.desktop.candidate",
         "org.takeoff.desktop.development", "org.takeoff.desktop.tests"].contains(id) ||
        id.range(of: #"^org\.takeoff\.desktop\.friday\.build\.[0-9a-f]{12}\z"#, options: .regularExpression) != nil
    }

    static func forbiddenApp(_ s: String) -> Bool {
        s.groups(
            #"terminal|iterm|warp$|kitty$|script[ ._-]*editor|automator|keychain|passwords|1password|bitwarden|system[ ._-]*settings|system[ ._-]*preferences|alacritty|console$|ghostty|securityagent"#
        ) != nil
    }
    static func guardStep(_ a: Step, goal: String, label: String, app: String, remote: Bool,
                          textEntry: Bool = false) -> Bool {
        guard a.writes else { return a.op == "review" }
        // A literal draft can mention an invitation or message without submitting it.
        // Return, submit buttons and sensitive data remain separately gated.
        if (a.op == "type" || textEntry) && sensitiveInput(label, field: true) { return true }
        if a.op == "type" && sensitiveInput(a.arg) { return true }
        if a.op == "type" && a.arg.unicodeScalars.contains(where: {
            CharacterSet.controlCharacters.contains($0) && $0.value != 10
        }) { return true }
        if a.op == "type" && !remote && goal.canonical.hasPrefix("type ") {
            return false
        }
        if risk(goal) || risk(label) || risk(a.arg) { return true }
        if a.op == "key" || a.op == "hold" {
            // Spoken and typed spellings of a local shortcut use the same
            // review policy. Leave provider requests and held keys unchanged.
            var k = a.arg.lowercased()
            if !remote, a.op == "key", k.hasPrefix("command+") {
                k = "cmd+" + k.dropFirst("command+".count)
            }
            if remote, k.groups(#"^(?:(?:\#(keyModifier))[ +]+)*\#(functionKey) *$"#) != nil {
                return true
            }
            if k.groups(#"return|enter|delete|backspace|space|cmd|command|⌘|control|ctrl"#) != nil
                && ![
                    "cmd+a", "cmd+c", "cmd+f", "cmd+b", "cmd+i", "cmd+z", "cmd+n", "cmd+l", "command a",
                    "command f", "command n",
                ].contains(k)
            {
                return true
            }
        }
        if a.op == "stroke" { return true }
        if remote && ["click", "double", "hit", "drag", "right"].contains(a.op) && label.trim.isEmpty {
            return true
        }
        return false
    }
}
/// A stable partial may execute one reversible prefix. Never run it a second time on finalization.
struct Utterance {
    var prefix = ""
    var committed = ""
    mutating func accept(_ phrase: String, final: Bool, stable: Bool) -> String? {
        let raw = phrase.trim
        defer {
            if final {
                prefix = ""
                committed = ""
            }
        }
        if Local.stop(raw) {
            committed = raw.canonical
            return "stop"
        }
        if committed == raw.canonical { return nil }
        if !prefix.isEmpty {
            // An early action consumed one complete clause. A renamed
            // target or a prefix of a different word cannot authorize a tail.
            guard final else { return nil }
            let first = NSRegularExpression.escapedPattern(for: prefix)
            let join = #"[,\s]+(?:and(?: then)?|then)\b[,\s]+(.+)$"#
            return raw.groups("^" + first + join)?[1].trim
        }
        // A following explicit connective and verb disambiguate a complete reversible click.
        if let m = raw.groups(
            #"^((?:please )?click (?:on )?(?:the )?[a-z0-9 ._-]{1,38}?)[, ]+(?:and(?: then)?|then) (?:type|show|circle|highlight|scroll|click|press)\b"#
        ),
            !final, !Local.risk(m[1]), let steps = Local.commands(m[1]),
            steps.count == 1, steps[0].op == "hit"
        {
            prefix = m[1].trim.lowercased()
            return m[1]
        }
        if let m = raw.groups(
            #"^((?:please )?(?:show me|circle|highlight|point to) (?:the )?[a-z0-9 ._-]{1,38}?)[, ]+(?:and|then)\b"#
        ), !final, let steps = Local.commands(m[1]), steps.count == 1, steps[0].op == "show" {
            prefix = m[1].trim.lowercased()
            return m[1]
        }
        // Never consume an app prefix. The final clause may correct the app or add a write.
        if !final, let first = Local.commands(raw)?.first, first.navigates || first.op == "document" {
            return nil
        }
        if final || stable {
            guard !raw.isEmpty else { return nil }
            if !final && !committed.isEmpty && raw.canonical.hasPrefix(committed) { return nil }
            if !final && raw.canonical.groups(#"^(?:type|write|insert|enter)\b"#) != nil { return nil }
            if !final
                && (Local.risk(raw)
                    || raw.canonical.groups(#"\b(and|the|to|in|on|with|then|a|it to|of|for)$"#) != nil)
            {
                return nil
            }
            committed = raw.canonical
            return raw
        }
        return nil
    }
}

/// Applies only to a draft begun by FRIDAY in an empty multiline editor.
/// A literal bought item is content. This action can only rewrite the list body.
struct ListChange {
    let header: String
    let body: String
    var text: String { header + body }

    /// Only a direct literal write may establish a draft. Treat every spelling
    /// of that command alike, including spoken requests with a polite lead-in.
    static func startsDraft(_ goal: String, step: Step, expected: String?, remote: Bool) -> Bool {
        !remote && step.op == "type" && step.arg.contains("\n") && expected == step.arg
            && Local.commands(goal) == [step]
    }

    static func parse(_ request: String, original: String) -> ListChange? {
        guard request.utf8.count <= 5000, let split = original.firstIndex(of: "\n") else { return nil }
        let header = String(original[...split])
        let rest = String(original[original.index(after: split)...])
        let s = request.trim
        // Match pairs before reading intent. Words inside an item cannot choose the
        // output format, and an apostrophe inside a word cannot close a quotation.
        let regex = try! NSRegularExpression(
            pattern: #""[^"\n]+"|“[^”\n]+”|(?<!\w)'(?:[^'\n]|'(?=\w))+'(?!\w)|‘(?:[^’\n]|’(?=\w))+’(?!\w)"#)
        let span = NSRange(s.startIndex..., in: s)
        let matches = regex.matches(in: s, range: span)
        let outside = regex.stringByReplacingMatches(in: s, range: span, withTemplate: " … ")
        guard matches.count <= 50, outside.groups(#"["“”‘]|(?<!\w)['’]|['’](?!\w)"#) == nil else { return nil }
        let goal = outside.canonical
        guard !header.trim.isEmpty, !rest.trim.isEmpty,
            goal.groups(
                #"^(?:please |actually[, ]+)?(?:(?:keep|preserve|leave) (?:the |my |that )?(?:existing |current )?(?:heading|header|title|first line)|(?:change|turn|convert|make|number|use|switch) (?:the |those |these |my |all |it |to )?(?:remaining )?(?:list|bullets|items|numbers|bullet points|lines|(?:numbered|bulleted) list))\b"#
            ) != nil,
            goal.groups(#"\b(?:don't|don’t|do not|never|except|instead of changing|not|unchanged list|then|and (?:click|type|press|open|switch apps))\b"#) == nil
        else { return nil }
        var numbered = goal.groups(#"\b(?:numbered|number|numbers|numbering)\b"#) != nil
        let bullet = goal.groups(#"\b(?:bulleted|bullets|bullet points)\b"#) != nil
        guard numbered || bullet else { return nil }
        // The source style and destination can both be named. Require direction
        // in that case, preserving imperative requests to number existing bullets.
        if numbered && bullet {
            let style = #"\b(numbered|numbers|numbering|bulleted|bullets|bullet points)\b"#
            guard goal.groups(#"\bor\b"#) == nil else { return nil }
            if let target = goal.groups(
                #"\b(?:to|into|as|with|use|using)\s+(?:(?:a|the)\s+)?"# + style + "(.*)$"
            ) {
                guard target[2].groups(#"\band\b.*"# + style) == nil else { return nil }
                numbered = target[1].hasPrefix("number")
            } else if goal.groups(#"\bnumber (?:the |those |these |my |all )?(?:remaining )?(?:bullets|bullet points)\b"#) == nil {
                return nil
            }
        }

        var items: [String]
        if !matches.isEmpty {
            guard goal.groups(#"\b(?:replace|exactly|only|instead)\b"#) != nil, !Local.risk(outside) else {
                return nil
            }
            items = []
            for match in matches {
                guard let range = Range(match.range, in: s) else { return nil }
                // An opening quote can share a grapheme with a joiner or accent.
                let item = String(s[range].unicodeScalars.dropFirst().dropLast())
                guard !item.contains(where: \.isNewline),
                      !item.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
                items.append(item.trim)
            }
        } else {
            guard !Local.risk(goal),
                goal.groups(
                    #"\b(?:add|replace|below it with|sort|reverse|omit|insert|only|exactly|first [0-9]|last|include|exclude|also|except|reorder|rename|new|without)\b"#
                ) == nil
            else { return nil }
            items = rest.components(separatedBy: .newlines).map { $0.trim }.filter { !$0.isEmpty }
        }
        guard items.count >= 2, items.count <= 50 else { return nil }
        let stripped = items.map {
            $0.replacingOccurrences(of: #"^(?:[-*•‣]|\d{1,3}[.)])\s+"#, with: "", options: .regularExpression)
        }
        // A draft rewrite does not have a separate key-command review.
        guard stripped.allSatisfy({ item in
            !item.isEmpty && !item.unicodeScalars.contains { $0.properties.generalCategory == .control }
        }) else {
            return nil
        }
        let body = stripped.enumerated().map { (numbered ? "\($0.offset+1). " : "• ") + $0.element }.joined(
            separator: "\n")
        guard body.utf8.count + header.utf8.count <= 5000,
            !Local.sensitiveInput(body)
        else { return nil }
        return ListChange(header: header, body: body)
    }
}

/// Quoted examples and UI labels are data, even if they contain imperative
/// sentences. Keep a placeholder so adjacent words never form a new command.
extension String {
    var requestClauses: String {
        maskingQuotes(includingUnfinished: true)
    }
    func maskingQuotes(includingUnfinished: Bool) -> String {
        let end = includingUnfinished ? "|$" : ""
        return trim.replacingOccurrences(
            of: #""[^"]*(?:"\#(end))|“[^”]*(?:”\#(end))|(?<!\w)'[^']*'(?!\w)|(?<!\w)‘[^’]*’"#,
            with: "…", options: .regularExpression
        ).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }
}

/// Only explicit observation requests opt into counting screen transitions.
/// A request to suggest changes, or a quoted number, is not a capture trigger.
struct WatchRequest {
    private let subject: String
    let count: Int
    let seconds: Int
    // Timed samples carry no claim about the number of changes.
    var timed: Bool { count == 0 }
    var views: Int { timed ? 4 : min(count + 1, 4) }
    private static let numbers = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]

    init?(_ text: String) {
        let words = Self.numbers
        let request = text.requestClauses
        let duration = #"^"# + Guidance.prefix +
            #"(?:watch|monitor|observe)(?: (?:changes|(?:this |the )?(?:clip|video|animation|window)))? for (?:the next )?"# +
            #"([0-9]+|one|two|three|four|five|six|seven|eight|nine|ten) seconds?\b"#
        if let match = request.groups(duration) {
            let value = match[1].lowercased()
            let seconds = Int(value) ?? (words + ["ten"]).firstIndex(of: value).map { $0 + 1 } ?? 0
            self.seconds = (1...30).contains(seconds) ? seconds : 0
            count = 0
            subject = ""
            return
        }
        let cue = #"(?:^|[.!?] )(?:then )?"# + Guidance.prefix + #"(?:watch for|wait for|observe|monitor|after) "#
        let n = #"(?:the\s+)?(?:next\s+)?([1-9]|"# + words.joined(separator: "|") + #")\s+(?:changes?|updates?|transitions?)\b"#
        guard let match = request.groups(cue + n) else { return nil }
        let number = match[1].lowercased()
        guard let parsed = Int(number) ?? words.firstIndex(of: number).map({ $0 + 1 }) else { return nil }
        count = parsed
        // Quoted labels have already been removed. Ignore locations in a later question or action.
        guard let cueEnd = request.range(of: match[0])?.upperBound else { return nil }
        subject = String(request[cueEnd...]).lowercased()
            .replacingOccurrences(of: #"(?:[.!?,;]|\b(?:then|and (?:tell|show|report|read|answer))\b).*"#,
                                  with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[-‐‑–—]+"#, with: " ", options: .regularExpression).trim
        seconds = min(60, Int(request.groups(#"\bfor (\d+) seconds?\b"#)?[1] ?? "") ?? 20)
    }

    // Follow repeated changes to a named subject. A location alone, an
    // explicit group, or movement across the screen has no single anchor.
    var anchored: Bool { count > 1 && valueName != nil }
    var valueName: String? {
        let noun = #"^(?:to|of) (?:the|a|an|one|this|that|my) (.+?)(?: (?:at|in|on|near|for|and|or) |$)"#
        let detail = subject.replacingOccurrences(of: #" and$"#, with: "", options: .regularExpression)
        guard let phrase = detail.groups(noun)?[1], phrase != "…",
            detail.groups(#"\b(?:or|and|both|each|moving|across|between|multiple|several)\b"#) == nil,
            phrase.groups(#"\b(?:half|side|corner|third|edge|quadrant)\b"#) == nil
        else { return nil }
        guard phrase.groups(#"^(?:\d+|two|three|four|five|six|seven|eight|nine) .+s$"#) == nil else { return nil }
        return phrase
    }

    // A format can identify an otherwise unnamed static value. Only infer a
    // type the person actually specified. The matching text never enters a prompt.
    enum Format: Equatable {
        case digits(Int), number, percentage, unsupported

        private static let widths: [String: Int] = {
            let format = NumberFormatter()
            format.numberStyle = .spellOut
            format.locale = Locale(identifier: "en_US")
            var widths: [String: Int] = [:]
            for n in 1...32 {
                if let words = format.string(from: NSNumber(value: n)) {
                    widths[words.replacingOccurrences(of: "-", with: " ")] = n
                }
            }
            return widths
        }()

        init?(_ description: String) {
            if let amount = description.groups(#"^(.+?) digit(?:s| .+)?$"#)?[1] {
                guard let count = Int(amount) ?? Self.widths[amount], (1...32).contains(count)
                else { self = .unsupported; return }
                self = .digits(count)
            } else if description == "percentage" {
                self = .percentage
            } else if description == "number" {
                self = .number
            } else { return nil }
        }

        func accepts(_ value: String) -> Bool {
            let s = value.trim
            guard !s.isEmpty, s.utf8.count <= 128 else { return false }
            switch self {
            case .unsupported: return false
            case .digits(let n): return s.count == n && s.unicodeScalars.allSatisfy(CharacterSet.decimalDigits.contains)
            case .number: return s.groups(#"^[-+−]?\d+(?:[.,]\d+)?$"#) != nil
            case .percentage: return s.groups(#"^[-+−]?\d+(?:[.,]\d+)?\s*%$"#) != nil
            }
        }
    }

    // Compare only the requested part of the original window, in Quartz points.
    // Clip after locating it. A window straddling displays keeps the same corners.
    func area(in window: CGRect, visibleIn frame: CGRect) -> CGRect? {
        guard !window.isEmpty, !window.isInfinite, !frame.isEmpty, !frame.isInfinite else { return nil }
        let vertical = #"(?:top|upper|bottom|lower)"#
        let horizontal = #"(?:left|right)"#
        let axis = #"(?:top|upper|bottom|lower|left|right)"#
        let corner = "(?:" + vertical + " " + horizontal + "|" + horizontal + " " + vertical + ")"
        let edge = axis + #" (?:half|third|side|edge)|(?:at|on|in) the (?:left|right|top|bottom)(?=$| of the window\b)"#
        let pattern = #"\b(?:"# + corner + "(?: quadrant)?|" + edge + #")\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let matches = regex.matches(in: subject, range: NSRange(subject.startIndex..., in: subject))
        guard matches.count <= 1 else { return nil }
        var area = window
        if let only = matches.first, let range = Range(only.range, in: subject) {
            let words = subject[range].split(separator: " ")
            let units: CGFloat = words.contains("half") || words.contains("side") || words.contains("quadrant") ? 2 : 3
            if words.contains("left") || words.contains("right") {
                area.size.width /= units
                if words.contains("right") { area.origin.x = window.maxX - area.width }
            }
            if words.contains("top") || words.contains("upper") || words.contains("bottom") || words.contains("lower") {
                area.size.height /= units
                if words.contains("bottom") || words.contains("lower") { area.origin.y = window.maxY - area.height }
            }
        }
        let visible = area.intersection(frame)
        return visible.width >= 8 && visible.height >= 8 ? visible : nil
    }
}

/// Delay commitment to one of two locations until it changes again. Keep
/// only rectangles. An action-bearing request cannot choose between them.
struct WatchAnchor {
    enum Choice { case count, deferOther, reselect, ambiguous }
    private var first: CGRect?
    private var other: CGRect?
    private var confirmed = false

    mutating func choose(_ box: CGRect?, readOnly: Bool) -> Choice {
        guard let box, !box.isEmpty else { return .ambiguous }
        guard let first else { first = box; return .count }
        func matches(_ a: CGRect) -> Bool {
            let x = min(a.maxX, box.maxX) - max(a.minX, box.minX)
            let y = min(a.maxY, box.maxY) - max(a.minY, box.minY)
            let w = min(a.width, box.width), h = min(a.height, box.height)
            if !readOnly {
                return x >= max(a.width, box.width) / 2 && y >= max(a.height, box.height) / 2
            }
            if x >= w * 0.8, y >= h * 0.8 { return true }
            guard max(a.width, box.width) <= 6 * w, max(a.height, box.height) <= 3 * h else { return false }
            return (x >= w * 0.4 && y >= h * 0.5) || (y >= h * 0.75 && x >= -min(8, h / 2))
        }
        let primary = matches(first), secondary = other.map(matches) == true
        if primary && !secondary {
            self.first = box
            confirmed = true
            return .count
        }
        guard readOnly else { return .ambiguous }
        if secondary && !primary && !confirmed {
            self.first = box
            other = first
            confirmed = true
            return .reselect
        }
        guard other == nil else { return .ambiguous }
        other = box
        return .deferOther
    }
}

/// Earlier views belong only to an explicit, ongoing request to observe changes.
/// Retain compressed bytes, never stream surfaces. A new request starts empty.
struct WatchedImages {
    static let sequencePrompt = """
        Images from the same window are chronological. The first is the initial state. Each following image is a later change. The last image is current. Use earlier images only as evidence. Only the current request authorizes action. Follow the requested response format exactly. Omit any extra explanation in SAY if the user asks for just a value.
        """
    static let usualPrompt = "The last image is current. Any first image is the preceding observation."
    private(set) var earlier: [Data] = []
    private(set) var omitted = 0
    private(set) var sampleTimes = [Int]()
    let limit: Int

    // Record when WindowServer confirmed each view. Refuse a missed
    // interval rather than labeling a later image as the missing sample.
    mutating func sampled(at elapsed: Double, seconds: Int) throws {
        let target = Double(sampleTimes.count) * Double(seconds) * 1000 / 3
        guard (1...30).contains(seconds), sampleTimes.count < 4,
              (-0.001...160).contains(elapsed - target) else {
            throw Problem("Missed a timed view. No sequence shared.")
        }
        sampleTimes.append(Int(elapsed.rounded()))
    }

    init(latestOnly: Bool, sequence: Bool) {
        limit = latestOnly ? 0 : sequence ? 3 : 1
    }

    mutating func discardProvisional() {
        if !earlier.isEmpty { earlier.removeLast() }
    }

    mutating func add(_ jpeg: Data) {
        guard limit > 0 else { return }
        if earlier.count == limit {
            // For a long interval keep the starting state and most recent changes.
            earlier.remove(at: limit == 1 ? 0 : 1)
            omitted += 1
        }
        earlier.append(jpeg)
    }

    /// Tie each image to an actual transition. The retained sequence can
    /// have a gap after the initial state, or contain just the final pair.
    func captions(changes: Int) -> [String] {
        if sampleTimes.count == 4, earlier.count == 3 {
            return sampleTimes.map { "View at +\($0) ms from the start of observation." }
        }
        guard !earlier.isEmpty, changes >= earlier.count else { return [] }
        var indices = Array((changes - earlier.count)...changes)
        if earlier.count > 1 { indices[0] = 0 }
        return indices.map { i in
            i == 0 ? "Initial view before any changes." :
                "View immediately after change \(i)." + (i == changes ? " This is the current view." : "")
        }
    }

    var prompt: String {
        if !sampleTimes.isEmpty {
            if earlier.isEmpty { return "The requested interval has elapsed. Only its final view is available." }
            return "The requested interval has elapsed. These four timestamped views are chronological. They may be identical. A sample is not a change. Do not infer unseen events or audio. Use the last image for the current state and for any authorized action."
        }
        guard earlier.count > 1 else { return Self.usualPrompt }
        guard omitted > 0 else { return Self.sequencePrompt }
        return Self.sequencePrompt + " The next \(omitted) observations after the initial state are omitted. Do not guess missing values."
    }
}

/// Resolve a narrow class of read-only "which control" questions locally.
/// The caller only supplies named buttons from the active window. Never infer
/// a write, relax a review, or choose arbitrarily among competing labels.
enum Guidance {
    static let action = #"(?:click|type|insert|enter|press|open|put|change|replace|move|toggle|scroll|drag|select|switch)\b"#
    static let addressOrCorrection = #"(?:(?:(?:friday|takeoff)|actually|instead)[, ]+){0,3}"#
    fileprivate static let prefix = addressOrCorrection + #"(?:please )?(?:(?:can|could|would|will) you (?:please )?)?"#

    /// Distinguish a question about visible state from a polite command
    /// such as “would you open…”. Keep the same distinction in both planners.
    static func asksQuestion(_ request: String) -> Bool {
        let wh = #"(?:who|what|which|when|where|why|how)\b"#
        let state = #"(?:(?:am|is|are|was|were|did|does|has|have|had)\s+|do\s+(?:you|i|we|they)\s+|(?:can|will|would|could|should)\s+(?!you\b))\S"#
        return request.groups("^" + prefix + "(?:" + wh + "|" + state + ")") != nil
    }

    /// An observation or question needs a separate, affirmative instruction
    /// to permit input. Lists, quoted examples and bare conjunctions can be
    /// part of the question. Treat an ambiguous request as guidance.
    static func readOnly(_ request: String) -> Bool {
        // Strip modifiers only for the input veto. Preserve the original
        // command, quoted text and the routing of parallel questions.
        let modifiers = #"(?:(?:please|only|just)\b[, ]+)+"#
        let s = request.requestClauses.replacingOccurrences(
            of: "^" + prefix + modifiers, with: "", options: [.regularExpression, .caseInsensitive])
        let lead = "^" + prefix
        let watching = WatchRequest(s) != nil || s.groups(lead + #"(?:watch|observe|monitor|wait for)\b"#) != nil
        let asking = asksQuestion(s) ||
            s.groups(lead + #"(?:explain|summarize|point to|describe|show me|read|tell me|report|identify)\b"#) != nil
        let prohibited = #"(?:do not|don['’]t|never|without|no) "#
        guard watching || asking else { return s.groups(lead + prohibited) != nil }
        let sentence = #"(?:^|[.!?] )"#
        let directive = #"(?:then |otherwise |(?:if|when) [^.!?,]+, (?:then )?)?"# + prefix
        if s.groups(sentence + directive + action) != nil { return false }
        guard watching, !asking, s.groups(#"\b"# + prohibited) == nil else { return true }
        // A continuation has to be part of the observation clause itself,
        // before any question. A list of control names grants no authority.
        let continuation = #"(?:, (?:and )?(?:then )?| (?:and )?then )(?:please )?"#
        return s.groups(lead + #"(?:watch|observe|monitor|wait for|after) [^.!?,]*"# + continuation + action) == nil
    }

    /// An explicit one-image limit also caps later observations and retries.
    /// This differs from asking what is currently on screen.
    static func oneImage(_ request: String) -> Bool {
        let verb = #"(?:send(?:ing)?|shar(?:e|ing)|includ(?:e|ing)|us(?:e|ing)|upload(?:ing)?)"#
        let when = #"(?:the )?(?:latest|final|last|current|newest|most recent)"#
        let noun = #"(?:image|screen ?(?:shot|capture)|snapshot|view|frame|picture|still(?: frame| image)?)\b"#
        let unit = #"(?:(?:a |the )?single|(?:one|1)(?: single)?) "#
        let single = unit + "(?:" + when + " )?" + noun
        let frame = #"(?:"# + when + #" (?:"# + noun + #"|one\b)|"# + single + ")"
        let limit = #"(?:limited|limit|cap)(?: [^.!?;,]{1,36})? (?:to|at)"#
        let cap = #"(?:only|just|exactly|at most|no more than|up to|(?:maximum|max|limit) of|"# + limit + ")"
        let clauses = request.requestClauses.replacingOccurrences(of: #"\p{Pd}+"#, with: " ", options: .regularExpression)
        let capped = cap + " (?:" + verb + " )?(?:" + frame + "|a " + noun + ")"
        return clauses.groups(#"\b(?:"# + capped + "|" + frame + #" (?:only|at most|max(?:imum)?|limit)\b|"#
            + verb + " " + single + ")") != nil
    }

    // A limit on prior context also covers past turns in the planner
    // prompt. A request for a single image can still be a follow-up.
    static func excludesHistory(_ request: String) -> Bool {
        let omit = #"(?:without|no|exclude|ignore|skip|(?:do not|don['’]t|never) (?:use|include|share))"#
        let earlier = #"(?:history|past|older|prior|previous|earlier|(?:conversation|chat|request) history)"#
        return request.requestClauses.groups(#"\b"# + omit + #" (?:(?:the|any|all|my|our) )?"# + earlier + #"\b"#) != nil
    }

    static func latestOnly(_ request: String) -> Bool {
        if oneImage(request) || excludesHistory(request) { return true }
        // An elapsed second is a duration. A second value is an ordinal.
        let s = request.requestClauses.replacingOccurrences(
            of: #"\bfor (?:the next )?(?:1|one) second\b"#, with: "…",
            options: [.regularExpression, .caseInsensitive])
        let earlier = #"\b(?:compare|difference|previous|earlier|prior|both|increased|decreased|before|delta|first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|[1-9](?:st|nd|rd|th)|initial|start|earliest|highest|lowest|history|trend|sum|total|ago|since|versus)\b"#
        return s.groups(#"\b(?:current|currently|newest|most recent|latest|final|now)\b"#) != nil
            && s.groups(earlier) == nil && s.groups(#"\bfrom .+? (?:to|through|until)\b"#) == nil
    }

    static func question(_ request: String) -> String? {
        guard request.utf8.count <= 1000,
            let parts = request.canonical.groups(
                #"^(?:please )?(?:which (?:button|control)|where (?:do|can|would|should) i|how (?:do|can) i) ([^?.!\n]{2,100})(.*)$"#)
        else { return nil }
        let head = parts[1]
        guard head.groups(#"\b(?:not|don't|never|then|but|or|and|instead|without|except|before|after)\b"#) == nil else {
            return nil
        }
        for bit in parts[2].split(whereSeparator: { "?.!\n".contains($0) }) {
            let sentence = String(bit).canonical
            if sentence.isEmpty { continue }
            guard sentence.groups(#"^(?:(?:do not|don't) (?:click|press|edit|touch|change)|(?:please )?(?:show|point|mark|highlight|draw|circle|label|name) )"#) != nil,
                sentence.groups(#"(?:then|and) (?:press|choose|click|edit|save|type|open|write|toggle)\b"#) == nil
            else { return nil }
        }
        return head
    }

    static func label(for question: String, candidates: [String]) -> String? {
        // Require the exact same content words after grouping common UI synonyms.
        // A broad verb alone must not select a more specific control.
        let classes = [
            ["new","create","creates","begin","begins","fresh","blank","start","starts","make","makes"],
            ["note","draft","memo"], ["search","find","locate","finds","searches"],
            ["settings","preferences","options"], ["close","dismiss","closes"],
            ["duplicate","copy","copies","duplicates"], ["reload","refresh","refreshes"],
            ["preview","previewing","previews"], ["save","saves"], ["export","exports"],
            ["open","opens"], ["print","prints"], ["pin","pins"], ["undo","undoes"],
            ["document","doc"], ["picture","photo","image"], ["folder","directory"],
        ]
        let ignore: Set<String> = ["a","an","the","this","here","in","window","app","my","current","to","me","lets","button","control"]
        func terms(_ phrase: String) -> Set<String> {
            let tokens = phrase.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            return Set(tokens.filter { !ignore.contains($0) }.map { word in
                classes.first(where: { $0.contains(word) })?.first ?? word
            })
        }
        let query = terms(question)
        guard !query.isEmpty else { return nil }
        let titles = candidates.filter { $0.utf8.count <= 65 }
        let matches = titles.filter { terms($0) == query }
        if !matches.isEmpty { return matches.count == 1 ? matches[0] : nil }
        // The currently selected object is often implicit in a toolbar title.
        // Restrict the shorter form to an explicit demonstrative and one verb.
        guard let m = question.groups(
            #"^(pin|save|print|export|duplicate|copy|preview|close|reload|refresh|open) (?:this|the current) (?:note|draft|document|file|image|picture|page|tab|window|item|message)$"#
        ) else { return nil }
        let verbs = titles.filter { terms($0) == terms(m[1]) }
        return verbs.count == 1 ? verbs[0] : nil
    }
}

/// The removal affordance must never intercept a click on an arrow's target.
/// Keep the button on the shaft's far end, even for a reverse or short arrow.
func removalAnchor(tail: CGPoint, tip: CGPoint, within screen: CGRect) -> CGPoint {
    func bounded(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(screen.maxX - 14, max(screen.minX + 14, p.x)),
                y: min(screen.maxY - 14, max(screen.minY + 14, p.y)))
    }
    let anchor = bounded(tail)
    if abs(anchor.x - tip.x) >= 82 || abs(anchor.y - tip.y) >= 44 { return anchor }
    let dy: CGFloat = tip.y + 62 <= screen.maxY ? 48 : -48
    return bounded(CGPoint(x: anchor.x, y: tip.y + dy))
}
