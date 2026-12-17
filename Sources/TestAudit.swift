import AppKit

/// A bounded, explicitly started run. Never feed this file into command history or the planner.
@MainActor final class TestAudit {
    enum Intent: Equatable {
        case note(String), feedback(String), status, end, stopExperiment

        // Consult the command parser only on ambiguous trailing QA cues.
        // A literal may be the final step of a compound instruction.
        private static func endsInText(_ raw: String) -> Bool {
            guard let last = Local.commands(raw)?.last else { return false }
            return last.op == "type" || last.op == "say"
        }

        static func parse(_ raw: String, recording: Bool = true) -> Self? {
            let text = raw.trim.replacingOccurrences(
                of: #"^(?:(?:ok(?:ay)?|hey|(?:friday|takeoff)|please|just|right|yeah)[, .!]+)+"#, with: "",
                options: [.caseInsensitive, .regularExpression])
            if let m = text.groups(#"^test (?:note|logs?)\b[\s,.:–-]*(.*)$"#) { return .note(m[1]) }
            let phrase = text.canonical
            // Stop wrong clicks even outside a test. Never restart because a
            // complaint was split into separate utterances by dictation.
            if phrase.groups(#"^(?:you['’]re|you are) clicking (?:in )?(?:all )?the wrong (?:place|places|thing|button|row|link)\b"#) != nil {
                return .feedback(raw)
            }
            if recording {
                // Spoken QA commentary can include the cue mid-sentence. Keep it out of planning.
                if let m = text.groups(#"^(?:but |a |the |but the )?test (?:note|logs?)\b[\s,.:–-]*(.*)$"#) {
                    return .note(m[1])
                }
                if text.groups(#"^(?:i |it |that ).+?[, .!]+(?:so )?test (?:note|logs?)\b[\s,.:–-]+\S"#) != nil {
                    return .note(text)
                }
                // Dictation often hears “right, test note” as “write test note”.
                if let m = text.groups(#"^(?:write|add|make|log|in) (?:a |the )?test note\b[\s,.:–-]*(.*)$"#) {
                    return .note(m[1])
                }
                if let m = text.groups(#"^(.+?)[, .!?]+(?:so )?test (?:note|logs?)(?: here)?[.!?]*$"#),
                   !endsInText(raw) {
                    return .note(m[1])
                }
                if phrase.groups(#"^stop (?:the |this |my )?test(?: now| please)?$"#) != nil {
                    return .stopExperiment
                }
                if phrase.groups(#"^(?:it|that|this)(?:(?:['’]s| is) not working(?: at all)?| (?:didn['’]t|did not) work)$"#) != nil {
                    return .feedback(raw)
                }
                if phrase == "recorded" || phrase.groups(#"^i (?:just )?hope this is being (?:logged|recorded)$"#) != nil {
                    return .status
                }
            }
            if phrase == "end test session" { return .end }
            if recording, let note = text.groups(#"^(.+?)[.!?]\s+make sure (?:this|everything) is (?:all )?being logged[.!?]*$"#),
               !endsInText(raw) { return .note(note[1]) }
            if phrase.groups(#"^(?:we(?:’|')re (?:gonna|going to) )?stop (?:the |this )?(?:test session|experiment)$"#) != nil {
                return .stopExperiment
            }
            if phrase.groups(#"^(?:are you logging (?:this|everything)|is (?:this|everything) (?:all )?being logged|is (?:the )?test session (?:running|active))$"#) != nil {
                return .status
            }
            if recording, phrase.groups(#"^(?:make sure (?:you log (?:this|everything)|(?:this|everything) is (?:all )?being logged)|log this)$"#) != nil {
                return .note("")
            }
            return nil
        }
    }

    private let folder: URL
    private let timestamp = ISO8601DateFormatter()
    private var handle: FileHandle?
    private var deadline = Date.distantPast
    private var timer: Timer?
    private var bytes = 0
    private var sequence = 0
    private var command = 0
    private var input = 0
    private var started = 0.0
    var changed: (Bool, String) -> Void = { _, _ in }
    var recording: Bool { handle != nil }
    var latest: URL? {
        let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        return files?.filter { $0.pathExtension == "jsonl" }.max { $0.lastPathComponent < $1.lastPathComponent }
    }

    init(folder: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/FRIDAY/Tests")) {
        self.folder = folder
        timestamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    func start(duration: TimeInterval = 1800) throws {
        guard !recording else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let name = timestamp.string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let url = folder.appendingPathComponent("\(name)-\(UUID().uuidString.prefix(8)).jsonl")
        let fd = open(url.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        bytes = 0
        sequence = 0
        command = 0
        input = 0
        started = clockMS()
        deadline = Date().addingTimeInterval(duration)
        timer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.end("timeout") }
        }
        changed(true, "Test session started • Say “test note” to flag a problem")
        write("session_started", ["build": BuildIdentity.label, "pid": getpid()])
    }

    func end(_ reason: String = "user") {
        guard recording else { return }
        write("session_ended", ["source": reason])
        if recording {
            close(reason == "timeout" || reason == "limit" ? "Test limit reached • Log saved" : "Test session saved")
        }
    }

    private func close(_ message: String) {
        timer?.invalidate()
        timer = nil
        let file = handle
        handle = nil
        do {
            try file?.close()
            changed(false, message)
        } catch { changed(false, "Couldn’t finish saving the test log") }
    }

    // The event stream also carries screenshots' labels, provider data and text chunks.
    // Only allow specific user-facing text and numeric measurements into the audit.
    func record(_ event: String, _ fields: [String: Any], revision: Int, display: UInt32,
                target: pid_t, front: NSRunningApplication?) {
        guard recording else { return }
        if Date() >= deadline { end("timeout"); return }
        if event == "input" { input += 1 }
        if event == "accepted" { command += 1 }
        var row: [String: Any] = ["revision": revision, "display": display,
                                  "front_pid": front?.processIdentifier ?? 0, "target_pid": target]
        row["front_app"] = front?.bundleIdentifier
        if target > 0 { row["target_app"] = NSRunningApplication(processIdentifier: target)?.bundleIdentifier }
        for key in ["code", "frame", "turn", "images", "age_ms", "duration_ms", "ttft_ms", "cancel_ms",
                    "count", "final", "rapid", "listening", "cloud", "remote", "steering", "screen",
                    "control", "mic", "observed", "new", "input", "accessibility",
                    "history_turns", "blocked_points", "prompt_bytes", "window", "reply_only"] {
            if let number = fields[key] as? NSNumber { row[key] = number }
        }
        if ["click", "click_observed", "click_blocked", "scroll_target", "scroll_observed"].contains(event) {
            for key in ["x", "y", "target_changed", "screen_changed"] {
                if let number = fields[key] as? NSNumber { row[key] = number }
            }
        }
        for key in ["op", "source", "phase"] {
            if let value = fields[key] as? String, value.groups("^[a-z_]{1,32}$") != nil { row[key] = value }
        }
        switch event {
        case "cost":
            if let amount = fields["usd"] as? Double, amount.isFinite && amount >= 0 { row["usd"] = amount }
        case "transcript" where fields["final"] as? Bool == true, "input", "accepted", "reply", "test_note":
            row["text"] = Self.filtered(fields["value"])
        case "error": row["reason"] = Self.filtered(fields["reason"])
        case "action" where ["open", "switch"].contains(fields["op"] as? String ?? ""):
            row["requested_app"] = Self.filtered(fields["app"])
        default: break
        }
        write(event, row)
    }

    private static func filtered(_ value: Any?) -> String? {
        guard let s = value as? String else { return nil }
        // Drop the whole field for common credential labels. Keep an ordinary “Pin this note”.
        let credentials = #"sk-[\w-]+|(?:api|private|secret)[ _-]?key|bearer\s|password|passcode|passphrase|(?:access|refresh|session|auth|id)[ _-]?token|client[ _-]?secret|gh[pousr]_|github_pat_|xox[baprs]-|[A-Za-z0-9_-]{36,}"#
        let codes = #"\b(?:otp|totp|(?:verification|security|one[ _-]?time|authentication|recovery|2fa|mfa)[ _-]?codes?)\b|\b(?:pin|2fa|mfa)\b(?:\s+(?:is|number|code))?[\s:=,-]*\d"#
        if s.groups(credentials) != nil || s.groups(codes) != nil {
            return "[redacted]"
        }
        return String(s.prefix(6000))
    }

    private func write(_ event: String, _ fields: [String: Any]) {
        guard let handle else { return }
        sequence += 1
        var row = fields
        row["event"] = event
        row["seq"] = sequence
        if event != "transcript" && event != "input" { row["command"] = command }
        if event == "input" || event == "accepted" { row["input_id"] = input }
        row["time"] = timestamp.string(from: Date())
        row["ms"] = Int(clockMS() - started)
        do {
            let data = try JSONSerialization.data(withJSONObject: row, options: .sortedKeys) + Data([10])
            try handle.write(contentsOf: data)
            bytes += data.count
            if bytes > 10_000_000 && event != "session_ended" { end("limit") }
        } catch { close("Test logging stopped • Couldn’t write the file") }
    }
}
