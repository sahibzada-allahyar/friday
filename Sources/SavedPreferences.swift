import Foundation

/// Only read choices persisted for this build. UserDefaults' normal search
/// list also consults launch arguments, global preferences and registered defaults.
struct SavedPreferences {
    private let values: [String: Any]
    init(_ prefs: UserDefaults = .standard, domain: String? = Bundle.main.bundleIdentifier) {
        values = domain.flatMap { prefs.persistentDomain(forName: $0) } ?? [:]
    }

    private func flag(_ key: String, fallback: Bool = false) -> Bool {
        guard let value = values[key] as? NSNumber,
              CFGetTypeID(value) == CFBooleanGetTypeID() else { return fallback }
        return value.boolValue
    }

    var barSize: Int? { values["barSize"] as? Int }
    var shortcut: Int { (values["shortcut"] as? Int).flatMap { (0...3).contains($0) ? $0 : nil } ?? 0 }
    var pace: Pace { (values["pace"] as? Int).flatMap(Pace.init(rawValue:)) ?? .balanced }
    var fast: Bool { flag("fast", fallback: true) }
    var cloud: Bool { flag("cloud") }
    var sequence: Bool { cloud && flag("shareSequence") }
    var debug: Bool { flag("debugLog") }
    var rapid: Bool { flag("rapid") }
    var instructions: String { values["preferences"] as? String ?? "" }

    // Existing grants retain their original limit until an explicit upgrade.
    enum Sharing { case disconnected, limited, connected }
    var sharing: Sharing { cloud ? (sequence ? .connected : .limited) : .disconnected }

    // This action is independent of Save and return. A key check by itself
    // never grants sharing, and revocation must work with a missing key.
    static func connect(_ enabled: Bool, verified: Bool, in prefs: UserDefaults) -> Bool {
        guard !enabled || verified else { return false }
        saveSharing(enabled, sequence: enabled, in: prefs)
        return true
    }

    static func saveSharing(_ enabled: Bool, sequence: Bool = false, in prefs: UserDefaults) {
        prefs.set(enabled && sequence, forKey: "shareSequence")
        prefs.set(enabled, forKey: "cloud")
    }
}
