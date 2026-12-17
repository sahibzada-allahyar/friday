import Foundation

/// Only an explicit follow-up can send a FRIDAY draft to the text editor.
/// A failed edit never falls through to the general desktop planner.
struct DraftRevision {
    let request: String

    init?(_ text: String) {
        let pattern = #"^(?:/revise|(?:please[\s,]+)?(?:revise|rewrite)\s+(?:(?:the|my|this|that)\s+)?draft)\b(.*)$"#
        guard let parts = text.trim.groups(pattern) else { return nil }
        // Keep malformed suffixes such as a filename extension out of both
        // the revision request and the general screen-sharing planner.
        let separator = #"^(?:\s*(?:[.!?;…]+(?=\s|$)|[–—])|[\s,:]+)(.*)$"#
        request = parts[1].groups(separator)?[1].trim ?? ""
    }

    private static func allowed(_ text: String) -> Bool {
        !text.trim.isEmpty && text.utf8.count <= 5000 && !Local.sensitiveInput(text)
            && text.unicodeScalars.allSatisfy {
                $0.value == 10 || ($0.properties.generalCategory != .control && !$0.properties.isBidiControl)
            }
    }

    func prompt(_ original: String) throws -> String {
        guard !Local.requiresLocal(request) else {
            throw Problem("Draft revision uses DeepSeek. Nothing was shared.")
        }
        guard Self.allowed(request), Self.allowed(original), !Local.stop(request), !Local.mute(request) else {
            throw Problem("Specify a plain-text change without sensitive data. Nothing was shared.")
        }
        return String(decoding: try JSONEncoder().encode(["request": request, "draft": original]), as: UTF8.self)
    }

    static func replacement(_ reply: [Step]) throws -> String {
        guard reply.map(\.op) == ["say", "done"],
              let lines = try? JSONDecoder().decode([String].self, from: Data(reply[0].arg.utf8)),
              lines.count == 1, let text = lines.first, allowed(text) else {
            throw Problem("No clear, complete revision. Nothing was changed.")
        }
        return text
    }

    /// One contiguous replacement. Preserve the surrounding complete characters,
    /// including composed emoji. A deletion retains one character in the
    /// replacement so a key event can apply it without a separate Delete.
    struct Edit {
        let header, body, suffix: String
        var text: String { header + body + suffix }

        func range(in visible: String) -> NSRange? {
            guard visible.hasPrefix(header), visible.hasSuffix(suffix),
                  header.count + suffix.count <= visible.count else { return nil }
            // AX offsets refer to the current spelling, even if a receiver
            // normalizes Unicode in the unchanged prefix or suffix.
            let start = visible.index(visible.startIndex, offsetBy: header.count)
            let end = visible.index(visible.endIndex, offsetBy: -suffix.count)
            return NSRange(start..<end, in: visible)
        }
    }

    static func edit(visible: String, replacement: String, preserving heading: String = "") -> Edit {
        var prefix = zip(visible, replacement).prefix { $0 == $1 }.count
        let old = visible.dropFirst(prefix), new = replacement.dropFirst(prefix)
        var suffix = zip(old.reversed(), new.reversed()).prefix { $0 == $1 }.count
        if new.count == suffix {
            // Borrow a separator rather than replacing the first letter of
            // the next word, without selecting any of a protected heading.
            if prefix > heading.count && (suffix == 0 || visible.prefix(prefix).last == " ") {
                prefix -= 1
            } else if suffix > 0 {
                suffix -= 1
            }
        }
        let remaining = replacement.dropFirst(prefix)
        let ending = String(visible.suffix(suffix))
        let body = remaining.dropLast(suffix)
        // Pace can change between any two characters. Check the insertion
        // boundary itself. Adjacent flags can regroup without changing count.
        if let next = ending.first, body.dropLast().contains(where: { (String($0) + String(next)).first != $0 }) {
            return Edit(header: String(visible.prefix(prefix)), body: String(remaining), suffix: "")
        }
        return Edit(header: String(visible.prefix(prefix)), body: String(body), suffix: ending)
    }
}
