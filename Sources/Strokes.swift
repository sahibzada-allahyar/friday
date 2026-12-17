import Foundation
import CoreGraphics

/// Direct ink is a separate, opt-in request. Ordinary desktop plans cannot
/// schedule these gestures, and a vector preview never enters this path.
struct StrokeRequest {
    static let limit = 8
    private let literal: Bool
    let subject: String
    init?(_ input: String) {
        let s = input.trim
        // A slash command with malformed arguments still stays on the local route.
        if let m = s.groups(#"^(?:/stroke\b|stroke(?=\s|$))(.*)$"#) {
            literal = true
            subject = m[1].trim
            return
        }
        let lead = #"^(?:(?:can|could|would) you )?(?:please )?(?:draw|paint|sketch) "#
        let scope = #"(?:on|in) (?:this|the current) (?:canvas|drawing surface)"#
        guard s.groups(lead + #".*"# + scope + #"\b"#) != nil else { return nil }
        literal = false
        guard let m = s.groups(lead + scope + #"[,: ]+(.+)$"#)
                ?? s.groups(lead + #"(.+?) "# + scope + #"[.!?]*$"#)
        else { subject = ""; return }
        subject = m[1].trim
    }
    /// A malformed coordinate request must never fall through to a model.
    func offline() throws -> StrokeBatch? {
        guard !subject.trim.isEmpty, subject.utf8.count <= 1500, !Local.risk(subject),
              subject.groups(#"\b(?:do not|don['’]t|never|without drawing|no marks)\b"#) == nil
        else { throw Problem("Describe only the marks to add to the current canvas.") }
        if literal {
            let rows = subject.components(separatedBy: ";")
            guard rows.count <= Self.limit else { throw StrokeBatch.invalid }
            return try StrokeBatch(rows.map { try Step.parse("stroke " + $0.trim) })
        }
        let line = #"^(?:a\s+)?(?:straight\s+)?line\s+from\s+"#
        let point = #"(\d+)(?:\s*,\s*|\s+)(\d+)"#
        if let m = subject.groups(line + point + #"\s+to\s+"# + point + #"[.!?]*$"#) {
            return try StrokeBatch([Step.parse("stroke " + m.dropFirst().joined(separator: " "))])
        }
        // Explicit numeric endpoints belong exclusively to the local
        // grammar. An invalid line must not become an image request.
        if subject.groups(#"\b(?:from|to)\b[^\p{L}\d]*\d"#) != nil {
            throw StrokeBatch.invalid
        }
        try Local.checkSharing(subject)
        return nil
    }
}

/// An immutable proposal. Validate everything, including the terminal action,
/// before asking for a one-time review. No partial plans or follow-up turns.
struct StrokeBatch {
    static let invalid = Problem("Use 1 to 8 distinct lines with four coordinates each, from 0 to 1000.")
    let steps: [Step]
    init(_ steps: [Step]) throws {
        guard (1...StrokeRequest.limit).contains(steps.count) else { throw Self.invalid }
        var paths = Set<[Int]>()
        for step in steps {
            let p = step.nums
            guard step.op == "stroke", step.arg.isEmpty, p.count == 4, p.allSatisfy({ (0...1000).contains($0) }),
                  p[0] != p[2] || p[1] != p[3],
                  !paths.contains([p[2],p[3],p[0],p[1]]), paths.insert(p).inserted else { throw Self.invalid }
        }
        self.steps = steps
    }
    static func collect(_ updates: AsyncThrowingStream<Router.Update, Error>, charge: (Double) -> Void) async throws -> StrokeBatch {
        var marks = [Step](), done = false
        for try await update in updates {
            try Task.checkCancellation()
            if let cost = update.cost { charge(cost) }
            guard let step = update.step else { continue }
            guard !done else { throw invalid }
            if step == Step("done") { done = true }
            else if step.op == "stroke", marks.count < StrokeRequest.limit { marks.append(step) }
            else { throw invalid }
        }
        try Task.checkCancellation()
        guard done else { throw invalid }
        return try StrokeBatch(marks)
    }
    func points(in window: CGRect) -> [(CGPoint, CGPoint)] {
        func point(_ x: Int, _ y: Int) -> CGPoint {
            CGPoint(x: window.minX + CGFloat(x)*window.width/1000, y: window.minY + CGFloat(y)*window.height/1000)
        }
        return steps.map { s in (point(s.nums[0], s.nums[1]), point(s.nums[2], s.nums[3])) }
    }
    func review(app: String, label: String) -> String {
        let target = label.trim.isEmpty ? app.debugDescription : app.debugDescription + " • " + label.debugDescription
        return """
        Add marks to \(target) with the current tool?
        Purple previews the paths. Check the active drawing tool and ink color. This allows only the \(steps.count) line(s) below. Stopping can leave partial marks.
        Coordinates run from 0 to 1000 across the focused window, starting at its top left.
        \(steps.map(\.description).joined(separator: "\n"))
        """
    }
}
