// Read only. Validate two on-disk bundles without launching either or querying privacy databases.
import Darwin
import Foundation
import Security

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

struct Identity {
    let code: SecStaticCode
    let requirement: SecRequirement
    let id: String
    let hash: Data
    static let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | SecCSFlags.noNetworkAccess.rawValue)

    init(_ path: String) {
        // Follow the same symlink and parent-directory ordering as the filesystem.
        guard let resolved = realpath(path, nil) else { fail("App path not found.") }
        defer { free(resolved) }
        let url = URL(fileURLWithFileSystemRepresentation: resolved, isDirectory: true, relativeTo: nil)
        var code: SecStaticCode?
        var requirement: SecRequirement?
        var info: CFDictionary?
        guard url.pathExtension == "app", let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
              SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, Self.flags, nil) == errSecSuccess,
              SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let details = info as NSDictionary?, (details[kSecCodeInfoIdentifier] as? String) == id,
              let hash = details[kSecCodeInfoUnique] as? Data, !hash.isEmpty else {
            fail("Could not verify the app bundle, identifier and code signature.")
        }
        self.code = code
        self.requirement = requirement
        self.id = id
        self.hash = hash
    }

    func accepts(_ copy: Identity) -> Bool {
        id == copy.id && SecStaticCodeCheckValidity(copy.code, Self.flags, requirement) == errSecSuccess
    }

    var description: String { id + "   " + hash.prefix(6).map { String(format: "%02x", $0) }.joined() }
}

let args = CommandLine.arguments
guard args.count == 3 else { fail("Usage: swift Tools/CheckUpdate.swift working.app candidate.app") }
let installed = Identity(args[1]), candidate = Identity(args[2])
print("Working    \(installed.description)")
print("Candidate  \(candidate.description)")
guard installed.accepts(candidate), candidate.accepts(installed) else {
    print("Different identity. Keep the working copy. A new approval may be required.")
    exit(1)
}
print("Both designated requirements match. This does not test privacy grants or Gatekeeper.")
