import Carbon
import CoreGraphics
import Foundation

struct KeyStroke {
    let code: CGKeyCode
    let flags: CGEventFlags
    var isTab: Bool { code == CGKeyCode(kVK_Tab) }
    var traversesFocus: Bool { isTab && (flags.isEmpty || flags == .maskShift) }

    // Drive sets the UTF-16 payload on these events. No printable key lookup is needed.
    static let text = KeyStroke(code: CGKeyCode(kVK_ANSI_A), flags: [])
    private static let named = [
        "return": kVK_Return, "enter": kVK_Return, "tab": kVK_Tab, "space": kVK_Space,
        "delete": kVK_Delete, "backspace": kVK_Delete, "forwarddelete": kVK_ForwardDelete,
        "escape": kVK_Escape, "esc": kVK_Escape,
        "home": kVK_Home, "end": kVK_End, "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
        "left": kVK_LeftArrow, "right": kVK_RightArrow, "up": kVK_UpArrow, "down": kVK_DownArrow,
    ]
    private static let functionKeys = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]
    private static let modifiers: [String: CGEventFlags] = [
        "command": .maskCommand, "cmd": .maskCommand, "⌘": .maskCommand,
        "control": .maskControl, "ctrl": .maskControl, "shift": .maskShift,
        "option": .maskAlternate, "opt": .maskAlternate, "alt": .maskAlternate,
    ]
}

extension KeyStroke {
    // Resolve the entire key list before its first effect. A pause or a
    // read-only mark may separate arrows that share one receiver.
    @MainActor static func arrowSequence(_ steps: [Step], allowGuidance: Bool = false) throws -> Bool {
        let supported = allowGuidance ? ["key", "wait", "show", "indicate"] : ["key", "wait"]
        guard steps.count > 1, steps.allSatisfy({ supported.contains($0.op) }) else { return false }
        let keys = try steps.filter { $0.op == "key" }.map { try KeyStroke($0.arg) }
        let arrows = [kVK_UpArrow, kVK_DownArrow, kVK_LeftArrow, kVK_RightArrow]
        let guided = allowGuidance && steps.contains { $0.op == "show" || $0.op == "indicate" }
        return (keys.count > 1 || (guided && keys.count == 1)) &&
            keys.allSatisfy { $0.flags.isEmpty && arrows.contains(Int($0.code)) }
    }

    static func selectsAll(_ spec: String) -> Bool {
        guard let words = try? tokens(spec), words.count == 2 else { return false }
        return modifiers[words[0]] == .maskCommand && words[1] == "a"
    }
    private static func tokens(_ spec: String) throws -> [String] {
        let parts = spec.lowercased().components(separatedBy: "+")
        guard parts.allSatisfy({ !$0.trim.isEmpty }) else { throw Problem("Incomplete shortcut.") }
        return parts.flatMap { part in
            var words = part.split(separator: " ").map(String.init)
            // A multiword key name cannot cross an explicit chord separator.
            for count in [3, 2, 1] where words.count >= count {
                let name = words.suffix(count).joined(separator: " ")
                let key = Local.keyName(name)
                if key != name {
                    words.removeLast(count)
                    words.append(key)
                    break
                }
            }
            return words
        }
    }
    @MainActor init(_ spec: String, layout: () -> KeyboardLayout? = KeyboardLayout.current) throws {
        var words = try Self.tokens(spec)
        let arrows = ["up", "down", "left", "right"]
        if words.count >= 2 {
            let i = words.count - 2
            if words.last == "arrow", arrows.contains(words[i]) { words.removeLast() }
            else if words[i] == "arrow", arrows.contains(words[i+1]) { words.remove(at: i) }
        }
        guard let key = words.popLast() else { throw Problem("Missing shortcut key.") }
        var flags = CGEventFlags()
        for word in words {
            guard let modifier = Self.modifiers[word], flags.insert(modifier).inserted else {
                throw Problem("Unknown or repeated keyboard modifier.")
            }
        }
        if let special = Self.named[key] {
            self.init(code: CGKeyCode(special), flags: flags)
        } else if key.hasPrefix("f"), let number = Int(key.dropFirst()), key == "f\(number)",
                  (1...Self.functionKeys.count).contains(number) {
            self.init(code: CGKeyCode(Self.functionKeys[number - 1]), flags: flags)
        } else {
            guard key.count == 1, Self.modifiers[key] == nil, let code = layout()?.code(for: key, flags: flags)
            else { throw Problem("Key unavailable or ambiguous on this keyboard layout.") }
            self.init(code: code, flags: flags)
        }
    }
}

// The active layout can change between actions, including when the target gains focus.
struct KeyboardLayout {
    let glyph: (CGKeyCode, Int) -> String?

    static func current() -> Self? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else { return nil }
        return system(source)
    }

    static func system(_ source: TISInputSource) -> Self? {
        guard let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
        let hardware = LMGetKbdType()
        let shape = KBGetLayoutType(Int16(hardware))
        return Self { key, modifiers in
            if key == kVK_ISO_Section && shape != kKeyboardISO { return nil }
            if key == kVK_JIS_Yen || key == kVK_JIS_Underscore, shape != kKeyboardJIS { return nil }
            guard let bytes = CFDataGetBytePtr(data) else { return nil }
            let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
            var dead: UInt32 = 0
            var length = 0
            var buffer = [UniChar](repeating: 0, count: 8)
            let result = UCKeyTranslate(
                layout, key, UInt16(kUCKeyActionDown), UInt32(modifiers >> 8), UInt32(hardware),
                0, &dead, buffer.count, &length, &buffer)
            guard result == noErr, dead == 0, length > 0 else { return nil }
            return String(decoding: buffer.prefix(length), as: UTF16.self)
        }
    }

    // Exclude the numeric keypad and control keys. Some layouts change alphabets with Command.
    private static let printable = ((kVK_ANSI_A...kVK_ANSI_Grave).filter {
        ![kVK_Return, kVK_Tab, kVK_Space].contains($0)
    } + [kVK_JIS_Yen, kVK_JIS_Underscore]).map { CGKeyCode($0) }

    func code(for key: String, flags: CGEventFlags) -> CGKeyCode? {
        let command = flags.contains(.maskCommand) ? cmdKey : 0
        // Match the key label first. Never add Shift or Option to a requested shortcut.
        for layer in flags.contains(.maskShift) ? [command, command | shiftKey] : [command] {
            let matches = Self.printable.filter { glyph($0, layer)?.lowercased() == key }
            if !matches.isEmpty { return matches.count == 1 ? matches[0] : nil }
        }
        return nil
    }
}
