import Foundation

/// Only fixed event metadata crosses this boundary. Never serialize a trace payload directly.
final class DebugLog: @unchecked Sendable {
    private let queue = DispatchQueue(label: "org.takeoff.desktop.debug", qos: .utility)
    private let file: URL
    private let limit: Int
    private let timestamp = ISO8601DateFormatter()

    init(directory: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/FRIDAY"), limit: Int = 2_000_000) {
        file = directory.appendingPathComponent("debug.jsonl")
        self.limit = limit
        timestamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    func write(_ event: String, _ fields: [String: Any]) {
        var row: [String: Any] = ["event": event, "pid": ProcessInfo.processInfo.processIdentifier]
        for key in ["frame", "age_ms", "turn", "images", "bytes", "duration_ms", "ttft_ms", "usd",
                    "final", "listening", "rapid", "code", "utf16", "cancel_ms", "cloud", "count"] {
            if let value = fields[key] as? NSNumber { row[key] = value }
        }
        for key in ["op", "source", "phase"] {
            if let value = fields[key] as? String,
               value.range(of: "^[a-z_]{1,24}$", options: .regularExpression) != nil { row[key] = value }
        }
        let date = Date()
        let metadata = row
        queue.async {
            do {
                var entry = metadata
                entry["time"] = self.timestamp.string(from: date)
                try self.append(JSONSerialization.data(withJSONObject: entry, options: .sortedKeys) + Data([10]))
            } catch { NSLog("FRIDAY debug log write failed (%ld)", (error as NSError).code) }
        }
    }

    func flush() { queue.sync {} }

    private func append(_ data: Data) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        if let size = (try? fm.attributesOfItem(atPath: file.path))?[.size] as? Int, size + data.count > limit {
            let old = file.appendingPathExtension("1")
            if fm.fileExists(atPath: old.path) { try fm.removeItem(at: old) }
            try fm.moveItem(at: file, to: old)
        }
        let fd = open(file.path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_nlink == 1, fchmod(fd, 0o600) == 0 else { throw CocoaError(.fileWriteNoPermission) }
        try handle.write(contentsOf: data)
    }
}
