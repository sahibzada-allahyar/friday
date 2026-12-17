import AppKit
import UniformTypeIdentifiers

/// A trim names an interval, never a file path. Choose both files locally.
struct TrimCommand {
    let start: Double
    let end: Double
    let removing: Bool
    let adjustments: MovieTrim.Adjustments

    private static let digits = #"[0-9]{1,7}(?:\.[0-9]{1,6})?"#
    private static let clock = #"(?:[0-9]{1,6}|[0-9]{1,4}:[0-5][0-9]):[0-5][0-9](?:\.[0-9]{1,6})?"#
    private static let media = #"(?:(?:the|this) +)?(?:movie|video|clip)"#
    private static let address = #"^"# + Guidance.addressOrCorrection + #"(?:please +)?"#
    private static let keep = #"keep +(?:only +)?from"#
    private static let effects = #"(?: +with +([^\r\n]+?))?"#

    static func claims(_ input: String) -> Bool {
        let text = input.trim
        if text.lowercased().hasPrefix("/trim") { return true }
        return text.groups(address + keep + #"\b[^\r\n]*\bof +\#(media)\b"#) != nil
    }

    init?(_ input: String) {
        guard input.utf8.count <= 256 else { return nil }
        let fields: [String]
        let numeric = #"(?:\#(Self.clock)|\#(Self.digits))"#
        if let parts = input.groups(#"^/trim +(remove +)?(\#(numeric)) +(\#(numeric))\#(Self.effects) *\z"#) {
            removing = !parts[1].isEmpty
            fields = Array(parts.dropFirst())
        } else {
            removing = false
            let seconds = #"(?:\#(Self.digits)|[a-z]+(?:[ -][a-z]+){0,9}?)"#
            let start = #"(\#(Self.clock)|\#(seconds))(?: +seconds?)?"#
            let end = #"(\#(Self.clock)|\#(seconds) +seconds?)"#
            guard let parts = input.groups(Self.address + Self.keep +
                #" +\#(start) +to +\#(end) +of +\#(Self.media)\#(Self.effects)(?: +please)?[.!]?\z"#)
            else { return nil }
            fields = parts
        }
        guard let start = Self.seconds(fields[1]), let end = Self.seconds(fields[2]), start < end, !removing || start > 0,
              let adjustments = Self.adjustments(fields[3]) else { return nil }
        self.start = start
        self.end = end
        self.adjustments = adjustments
    }

    private static func seconds(_ input: String) -> Double? {
        if input.groups(#"^\#(clock)\z"#) != nil {
            let pieces = input.split(separator: ":")
            let components = pieces.compactMap { Double($0) }
            guard components.count == pieces.count else { return nil }
            let total = components.reduce(0) { $0 * 60 + $1 }
            return (0...9_999_999.999999).contains(total) ? total : nil
        }
        let number = input.replacingOccurrences(of: #" +seconds?$"#, with: "", options: [.regularExpression, .caseInsensitive])
        return Local.spokenNumber(number)
    }

    private static func adjustments(_ text: String) -> MovieTrim.Adjustments? {
        if text.isEmpty { return MovieTrim.Adjustments.none }
        var values = [String: Double]()
        for clause in text.lowercased().components(separatedBy: " and ") {
            guard let match = clause.groups(#"^(saturation|zoom|volume|exposure|gain) +(?:to +)?(.+?)( *%| +percent| +ev| +stops?| +db| +decibels?)\z"#)
            else { return nil }
            let adjustment = match[1], number = match[2], unit = match[3].trim
            let key = adjustment == "gain" ? "volume" : adjustment
            guard values[key] == nil else { return nil }
            if adjustment == "exposure" || adjustment == "gain" {
                let units = adjustment == "exposure" ? ["ev", "stop", "stops"] : ["db", "decibel", "decibels"]
                guard units.contains(unit),
                      let signed = number.groups(#"^(minus |plus |negative |positive |[-+])?(\#(Self.digits)|[a-z]+(?:[ -][a-z]+)*)\z"#),
                      let value = Local.spokenNumber(signed[2]) else { return nil }
                let amount = ["-", "minus ", "negative "].contains(signed[1]) ? -value : value
                if adjustment == "gain" {
                    guard (-12...12).contains(amount) else { return nil }
                    values[key] = pow(10, amount / 20)
                } else { values[key] = amount }
            } else {
                guard ["%", "percent"].contains(unit), let value = Local.spokenNumber(number) else { return nil }
                values[key] = value / 100
            }
        }
        return MovieTrim.Adjustments(saturation: values["saturation"], zoom: values["zoom"],
                                     volume: values["volume"], exposure: values["exposure"])
    }

    @MainActor func run(progress: (String, NSSavePanel?) -> Void) async throws -> Double {
        try Task.checkCancellation()
        let select = NSOpenPanel()
        select.title = "Choose a local video"
        let changes = [("Exposure", adjustments.exposure, " EV"), ("Saturation", adjustments.saturation.map { $0 * 100 }, "%"),
                       ("Center zoom", adjustments.zoom.map { $0 * 100 }, "%"),
                       ("Volume", adjustments.volume.map { $0 * 100 }, "%")].compactMap { name, value, unit in
            value.map { "\(name) \(String(format: "%g", $0))\(unit)" }
        }
        let operation = removing
            ? "Remove \(start) to \(end) seconds and join both sides in a new movie on this Mac."
            : "Keep \(start) to \(end) seconds in a new movie on this Mac."
        select.message = ([operation] + changes).joined(separator: "\n")
        select.allowedContentTypes = [.quickTimeMovie, .mpeg4Movie, UTType(filenameExtension: "m4v") ?? .mpeg4Movie]
        select.allowsMultipleSelection = false
        select.canChooseDirectories = false
        select.resolvesAliases = false
        progress("Choose a video", select)
        let input = try await choose(select)
        let selection = try MovieTrim.Source(input)
        try Task.checkCancellation()
        let save = NSSavePanel()
        save.title = "Save the new clip"
        save.message = "Choose a new local filename. Existing files cannot be replaced."
        save.allowedContentTypes = [.quickTimeMovie]
        save.directoryURL = input.deletingLastPathComponent()
        save.nameFieldStringValue = "Clip.mov"
        save.isExtensionHidden = false
        progress("Choose a destination", save)
        let output = try await choose(save)
        progress("Exporting clip", nil)
        return try await MovieTrim.export(selection, from: start, to: end, output: output,
                                          adjustments: adjustments, removing: removing)
    }

    @MainActor private func choose(_ dialog: NSSavePanel) async throws -> URL {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            NSApp.activate()
            let response = await dialog.begin()
            try Task.checkCancellation()
            guard response == .OK, let url = dialog.url else { throw CancellationError() }
            return url
        } onCancel: {
            Task { @MainActor in dialog.cancel(nil) }
        }
    }
}

// AppKit can deliver input to a system-hosted file panel through the global
// event monitor. Only the exact chooser and its own sheet belong to this task.
struct PickerInput {
    let key: Int
    let panel: Int
    let sheet: Int?

    func accepts(keyboard: Bool, topmost: Int?, source: Int = 0) -> Bool {
        guard panel > 0, key > 0, key == (sheet ?? panel), source <= 0 || source == key else { return false }
        return keyboard || topmost == key
    }

    @MainActor static func owns(_ event: NSEvent, panel: NSSavePanel) -> Bool {
        guard panel.isVisible, NSApp.isActive, let key = NSApp.keyWindow,
              key.isKeyWindow, key.isVisible,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() else { return false }
        let sheet = panel.attachedSheet
        guard key === (sheet ?? panel) else { return false }
        let focus = PickerInput(key: key.windowNumber, panel: panel.windowNumber, sheet: sheet?.windowNumber)
        if event.type == .keyDown {
            return focus.accepts(keyboard: true, topmost: nil, source: event.windowNumber)
        }
        guard let point = event.cgEvent?.location, point.x.isFinite, point.y.isFinite,
              let screen = NSScreen.screens.first else { return false }
        let at = CGPoint(x: point.x, y: screen.frame.maxY - point.y)
        let hit = NSWindow.windowNumber(at: at, belowWindowWithWindowNumber: 0)
        return focus.accepts(keyboard: false, topmost: hit, source: event.windowNumber)
    }
}
