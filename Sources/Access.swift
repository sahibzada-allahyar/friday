import ApplicationServices
import CryptoKit
import Foundation
import Security

/// Only the running app can preflight its own access. No requests or settings writes here.
struct DesktopAccess: Equatable {
    let screen: Bool
    let accessibility: Bool
    let input: Bool
    var control: Bool { accessibility && input }
    var complete: Bool { screen && control }

    static func current() -> DesktopAccess {
        DesktopAccess(
            screen: CGPreflightScreenCaptureAccess(),
            accessibility: AXIsProcessTrusted(), input: CGPreflightPostEventAccess())
    }
    func setupHint(frameAvailable: Bool) -> String? {
        if !screen { return "Open Settings for Screen Recording" }
        if !accessibility { return "Open Settings for Accessibility" }
        if !input { return "Open Settings to check keyboard and mouse access" }
        if !frameAvailable { return "Open Settings to retry screen capture" }
        return nil
    }
    func summary(microphone: String) -> String {
        func flag(_ value: Bool) -> String { value ? "✓" : "–" }
        return "Mic \(microphone)    Screen \(flag(screen))    Control \(flag(control))    Accessibility \(flag(accessibility))    Input \(flag(input))"
    }
}

/// A window and text field can be reused when a document changes. Compare
/// the reported identity without saving the URL or reading the file.
struct KeyboardTarget {
    enum Document: Equatable {
        case absent, unsupported, invalid, known(SHA256.Digest)

        init(_ status: AXError, _ raw: CFTypeRef?) {
            switch status {
            case .attributeUnsupported: self = .unsupported
            case .noValue: self = .absent
            case .success:
                guard let value = raw as? String, value.utf8.count <= 16_384 else {
                    self = .invalid
                    return
                }
                self = value.isEmpty ? .absent : .known(SHA256.hash(data: Data(value.utf8)))
            default: self = .invalid
            }
        }

        func permits(_ other: Self) -> Bool { self != .invalid && self == other }
        var identified: Bool {
            if case .known = self { return true }
            return false
        }
    }

    let window: AXUIElement?
    let field: AXUIElement?
    let secure: Bool
    private(set) var document: Document = .absent
    private(set) var fieldSubrole: String? = nil

    func targeting(_ field: AXUIElement) -> KeyboardTarget {
        KeyboardTarget(window: window, field: field, secure: secure, document: document)
    }

    func permits(_ current: KeyboardTarget) -> Bool { mismatch(current) == nil }

    // A new, untitled document can report no value. A window that does not
    // support document identity at all cannot safely resume a prior draft.
    func requireDraftWindow() throws {
        guard window != nil, document != .unsupported, document != .invalid else {
            throw Problem("This window cannot identify the draft. Revise the text manually.")
        }
    }

    enum Mismatch: String {
        case focus = "Focus changed. No further keys sent."
        case document = "The document changed. No further keys sent."
        case identity = "Could not verify the document. No further keys sent."
    }

    func mismatch(_ current: KeyboardTarget) -> Mismatch? {
        func same(_ a: AXUIElement?, _ b: AXUIElement?) -> Bool {
            if let a, let b { return CFEqual(a, b) }
            return a == nil && b == nil
        }
        guard !secure, !current.secure, window != nil || field != nil,
              same(window, current.window), same(field, current.field) else { return .focus }
        if document.permits(current.document) { return nil }
        if case .known = document, case .known = current.document { return .document }
        return .identity
    }

    /// Compare two actual focus readings after querying an editor. A target
    /// inferred from a click alone has no observed subrole to compare.
    func verifyEditor(_ live: KeyboardTarget) throws {
        if let reason = mismatch(live) { throw Problem(reason.rawValue) }
        guard field != nil, live.fieldSubrole == fieldSubrole else {
            throw Problem("The editor changed. Stopped before sending more input.")
        }
    }

    // A stored window still answers after a switch. Read the front window
    // and document between matching field receipts, never retry a mismatch.
    func verifiedCursor(focus: () -> KeyboardTarget,
                        read: () throws -> EditCursor?) throws -> EditCursor {
        guard let initial = try read() else { throw Problem("Could not verify the insertion point.") }
        try verifyEditor(focus())
        guard try read()?.identical(to: initial) == true else {
            throw Problem("Text or selection changed. Check the editor before continuing.")
        }
        return initial
    }

    /// For an initial observation only. A missing field is never evidence
    /// that a known destination may be changed or that input is safe.
    func sameUnresolvedWindow(as next: KeyboardTarget) -> Bool {
        guard field == nil, !secure, !next.secure, let window, let candidate = next.window else { return false }
        return CFEqual(window, candidate) && document.permits(next.document)
    }

    static func read(_ pid: pid_t) -> KeyboardTarget {
        let app = AXUIElementCreateApplication(pid)
        let unavailable = KeyboardTarget(window: nil, field: nil, secure: false, document: .invalid)
        guard AXUIElementSetMessagingTimeout(app, 0.08) == .success else { return unavailable }
        // Optional metadata may be absent. An AX timeout or malformed
        // response must never count as a successful non-secure reading.
        var failed = false
        func attribute(_ element: AXUIElement, _ key: String, type: CFTypeID) -> CFTypeRef? {
            var raw: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(element, key as CFString, &raw)
            if status == .noValue || status == .attributeUnsupported { return nil }
            guard status == .success, let raw, CFGetTypeID(raw) == type else {
                failed = true
                return nil
            }
            return raw
        }
        func element(_ key: String) -> AXUIElement? {
            guard !failed, let value = attribute(app, key, type: AXUIElementGetTypeID()) else { return nil }
            // The application timeout does not extend to the returned
            // window or editor. Draft selection also reuses this editor.
            let result = value as! AXUIElement
            guard AXUIElementSetMessagingTimeout(result, 0.08) == .success else {
                failed = true
                return nil
            }
            return result
        }
        let window = element(kAXFocusedWindowAttribute)
        let field = element(kAXFocusedUIElementAttribute)
        let subrole = field.flatMap { attribute($0, kAXSubroleAttribute, type: CFStringGetTypeID()) as? String }
        if failed { return unavailable }
        var target = KeyboardTarget(window: window, field: field, secure: subrole == kAXSecureTextFieldSubrole)
        target.fieldSubrole = subrole
        if let window {
            var raw: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(window, kAXDocumentAttribute as CFString, &raw)
            target.document = Document(status, raw)
        }
        return target
    }
}

/// Some receivers publish the active document on the focused web area's
/// ancestry. Retain element identities and URL digests locally.
struct WebDocument: Equatable {
    private let chain: [(area: AXUIElement, location: SHA256.Digest)]

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.chain.count == rhs.chain.count && zip(lhs.chain, rhs.chain).allSatisfy {
            CFEqual($0.area, $1.area) && $0.location == $1.location
        }
    }

    static func location(_ raw: CFTypeRef?) -> SHA256.Digest? {
        guard let raw else { return nil }
        let text: String
        switch CFGetTypeID(raw) {
        case CFURLGetTypeID():
            guard let string = CFURLGetString((raw as! CFURL)) else { return nil }
            text = string as String
        case CFStringGetTypeID():
            guard let string = raw as? String else { return nil }
            text = string
        default:
            return nil
        }
        func invalidSpace(_ value: String) -> Bool {
            value.unicodeScalars.contains {
                $0.properties.isBidiControl || $0.properties.generalCategory == .control ||
                    $0.properties.isWhitespace
            }
        }
        guard text.utf8.count <= 16_384, !text.isEmpty, !invalidSpace(text),
              let url = URLComponents(string: text, encodingInvalidCharacters: false),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty, !invalidSpace(host),
              !host.contains(where: { "/\\?#@".contains($0) }), url.user == nil, url.password == nil
        else { return nil }
        return SHA256.hash(data: Data(text.utf8))
    }

    // An exposed AXWebArea alone does not prove it belongs to this window.
    static func areas<T>(from field: T, to window: T, same: (T, T) -> Bool,
                         inspect: (T) -> (role: String, parent: T)?) -> [T]? {
        var node = field, path = [T](), result = [T]()
        for _ in 0..<24 {
            if same(node, window) { return result }
            guard !path.contains(where: { same($0, node) }), let entry = inspect(node) else { return nil }
            path.append(node)
            if entry.role == "AXWebArea" { result.append(node) }
            node = entry.parent
        }
        return nil
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    static func areas(from field: AXUIElement, in window: AXUIElement, pid: pid_t,
                      deadline: Double) -> [AXUIElement]? {
        var owner: pid_t = 0
        guard AXUIElementGetPid(window, &owner) == .success, owner == pid else { return nil }
        let matched = areas(from: field, to: window, same: { CFEqual($0, $1) }) { node in
            var owner: pid_t = 0
            guard !Task.isCancelled, clockMS() < deadline,
                  AXUIElementGetPid(node, &owner) == .success, owner == pid,
                  AXUIElementSetMessagingTimeout(node, 0.08) == .success,
                  let role = attribute(node, kAXRoleAttribute) as? String,
                  let parent = attribute(node, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID()
            else { return nil }
            return (role, parent as! AXUIElement)
        }
        guard !Task.isCancelled, clockMS() <= deadline else { return nil }
        return matched
    }

    static func read(_ target: KeyboardTarget, pid: pid_t) -> Self? {
        guard target.document != .invalid, !target.secure,
              let field = target.field, let window = target.window else { return nil }
        return read(from: field, in: window, pid: pid)
    }

    static func read(from field: AXUIElement, in window: AXUIElement, pid: pid_t) -> Self? {
        scope(from: field, in: window, pid: pid).document
    }

    // Some embedded editors have a web area but no usable URL. Native
    // window identity can still bind an explicit local action there.
    static func scope(from field: AXUIElement, in window: AXUIElement, pid: pid_t)
        -> (inWeb: Bool, document: Self?) {
        let deadline = clockMS() + 120
        guard let areas = areas(from: field, in: window, pid: pid, deadline: deadline),
              !areas.isEmpty else { return (false, nil) }
        var chain = [(AXUIElement, SHA256.Digest)]()
        for area in areas {
            guard !Task.isCancelled, clockMS() < deadline,
                  let location = location(attribute(area, kAXURLAttribute)) else { return (true, nil) }
            chain.append((area, location))
        }
        guard clockMS() <= deadline else { return (true, nil) }
        return (true, Self(chain: chain))
    }
}

/// An ad hoc signature can change on every rebuild, even with the same version and path.
enum BuildIdentity {
    static var codeHash: String? {
        var code: SecCode?
        var disk: SecStaticCode?
        var details: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
            SecCodeCopyStaticCode(code, [], &disk) == errSecSuccess, let disk,
            SecCodeCopySigningInformation(disk, SecCSFlags(rawValue: kSecCSSigningInformation), &details)
                == errSecSuccess,
            let hash = (details as NSDictionary?)?[kSecCodeInfoUnique] as? Data
        else { return nil }
        return hash.map { String(format: "%02x", $0) }.joined()
    }
    static let fingerprint = codeHash.map { String($0.prefix(12)) } ?? "unavailable"
    static var label: String {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let kind = bundle.object(forInfoDictionaryKey: "TakeoffLocalBuild") as? Bool == true ? "Local build" : "Build"
        return "\(kind) \(version)   •   \(bundle.bundleIdentifier ?? "unknown")   •   \(fingerprint)"
    }
}
