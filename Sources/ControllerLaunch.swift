import AppKit
import CryptoKit
import Security

/// A newly launched process has no controller until its predecessor is gone.
/// The private per-user lock also covers races between two fresh launches.
final class ControllerLease {
    private let fd: Int32

    init?(directory: URL) {
        let path = directory.appendingPathComponent("friday-controller-\(getuid()).lock")
        let handle = open(path.path, O_RDWR | O_CREAT | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard handle >= 0 else { return nil }
        var info = stat()
        guard fstat(handle, &info) == 0, info.st_uid == getuid(), info.st_nlink == 1,
              info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o077 == 0,
              flock(handle, LOCK_EX | LOCK_NB) == 0 else {
            close(handle)
            return nil
        }
        fd = handle
    }

    // Never unlink a lock another process can already hold by descriptor.
    deinit { close(fd) }

    static func controller(_ id: String) -> Bool { Local.controller(id) }

    @MainActor static func acquire() -> ControllerLease? {
        guard let lease = ControllerLease(directory: FileManager.default.temporaryDirectory),
              !NSWorkspace.shared.runningApplications.contains(where: {
                  $0.processIdentifier != getpid() && !$0.isTerminated && controller($0.bundleIdentifier ?? "")
              }) else { return nil }
        return lease
    }
}

struct ControllerCopy: Equatable {
    let bundle: URL
    let executable: URL
    let id: String
    let codeHash: String

    // Bundle can return a relative URL or escape a literal semicolon as %3B.
    // Rebuild from the local path without following aliases to another copy.
    private static func localFile(_ value: URL?) -> URL? {
        guard let url = value?.absoluteURL, url.isFileURL, url.host?.isEmpty != false,
              url.query == nil, url.fragment == nil else { return nil }
        return URL(fileURLWithPath: url.standardizedFileURL.path, isDirectory: url.hasDirectoryPath)
    }

    init?(bundle: URL?, executable: URL?, id: String?, codeHash: String?) {
        guard let bundle = Self.localFile(bundle), let executable = Self.localFile(executable),
              let id, !id.isEmpty, let codeHash, !codeHash.isEmpty else { return nil }
        self.bundle = bundle
        self.executable = executable
        self.id = id
        self.codeHash = codeHash
    }

    static var current: ControllerCopy? {
        ControllerCopy(bundle: Bundle.main.bundleURL, executable: Bundle.main.executableURL,
                       id: Bundle.main.bundleIdentifier, codeHash: BuildIdentity.codeHash)
    }

    // Avoid placing a home directory or other private path in the argument list.
    static let restartPrefix = "--friday-restart="
    var restartArgument: String {
        let bytes = [bundle.path, executable.path, id, codeHash].joined(separator: "\u{0}").utf8
        return Self.restartPrefix + SHA256.hash(data: Data(bytes)).map { String(format: "%02x", $0) }.joined()
    }

    @MainActor func matches(_ app: NSRunningApplication, selfCheck: Bool = false) -> Bool {
        guard !app.isTerminated, (app.processIdentifier == getpid()) == selfCheck,
              Self.localFile(app.bundleURL) == bundle, Self.localFile(app.executableURL) == executable,
              app.bundleIdentifier == id else { return false }
        var guest: SecCode?
        var requirement: SecRequirement?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: app.processIdentifier] as CFDictionary,
                                              [], &guest) == errSecSuccess, let guest,
              SecRequirementCreateWithString("cdhash H\"\(codeHash)\"" as CFString, [], &requirement)
                == errSecSuccess, let requirement else { return false }
        guard SecCodeCheckValidity(guest, [], requirement) == errSecSuccess else { return false }
        if selfCheck {
            // The live process and the bundle currently occupying its path
            // can differ after an update. Check before asking macOS to open it.
            var disk: SecStaticCode?
            let flags = SecCSFlags(rawValue: kSecCSStrictValidate | SecCSFlags.noNetworkAccess.rawValue)
            guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &disk) == errSecSuccess, let disk,
                  SecStaticCodeCheckValidity(disk, flags, requirement) == errSecSuccess else { return false }
        }
        return true
    }
}
