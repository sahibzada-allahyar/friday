import Carbon
import CoreGraphics
import Foundation

@main @MainActor struct Keys {
    static var checks = 0
    static func check(_ ok: Bool, _ name: String) {
        guard ok else { print("FAIL", name); exit(1) }
        checks += 1
    }
    static func expect(_ spec: String, _ code: Int, _ flags: CGEventFlags, _ layout: KeyboardLayout?) {
        let k = try? KeyStroke(spec, layout: { layout })
        check(k?.code == CGKeyCode(code) && k?.flags == flags, spec)
    }
    static func reject(_ spec: String, _ layout: KeyboardLayout?) {
        check((try? KeyStroke(spec, layout: { layout })) == nil, "reject " + spec)
    }
    static func main() throws {
        for (name, code) in [
            ("up", kVK_UpArrow), ("down arrow", kVK_DownArrow), ("arrow left", kVK_LeftArrow),
            ("right", kVK_RightArrow), ("esc", kVK_Escape), ("escape", kVK_Escape),
            ("home", kVK_Home), ("end", kVK_End), ("pageup", kVK_PageUp), ("pagedown", kVK_PageDown),
            ("return", kVK_Return), ("enter", kVK_Return), ("delete", kVK_Delete),
            ("backspace", kVK_Delete), ("tab", kVK_Tab), ("space", kVK_Space),
        ] { expect(name, code, [], nil) }
        for name in ["tab", "shift tab", "Shift+Tab"] {
            check(try KeyStroke(name, layout: { nil }).traversesFocus, "focus traversal " + name)
        }
        for name in ["cmd+tab", "control+shift+tab", "option tab"] {
            let key = try KeyStroke(name, layout: { nil })
            check(key.isTab && !key.traversesFocus, "no automatic retarget for " + name)
        }
        check(try !KeyStroke("space", layout: { nil }).isTab, "space does not trigger tab observation")
        for name in ["spacebar", "space bar", "the spacebar", "the space bar"] {
            expect(name, kVK_Space, [], nil)
            expect("shift+" + name, kVK_Space, .maskShift, nil)
            check(try Local.checkedCommands("Press " + name) == [Step("key", "space")], "local " + name)
            check(try Local.checkedCommands("Press Option and " + name) == [Step("key", "option+space")],
                  "modifier " + name)
            let held = try Step.parse("HOLD 350 " + name)
            expect(held.arg, kVK_Space, [], nil)
            check(Local.guardStep(held, goal: "", label: "", app: "Editor", remote: true), "review hold " + name)
        }
        reject("space+bar", nil)
        let openMenu = Step("menu", "project tools")
        check(try Local.checkedCommands("Open the Project Tools menu") == [openMenu], "standalone menu stays in the app")
        check(try Local.checkedCommands("Open the Project Tools menu then press down") == nil,
              "compound menu needs fresh observation before the next key")
        check(try Local.checkedCommands("Open the Project Tools menu and search for tracks") == nil,
              "mixed menu request goes to the planner without launching an app")
        check(try Local.checkedCommands("Open Project Menu.app") == [Step("open", "project menu")],
              "explicit application suffix wins")
        check(Local.startsWithMenuRequest("Open the Project Tools menu and search for tracks"),
              "model app launch cannot stand in for a menu")
        check(!Local.startsWithMenuRequest("Open Resolve then show the Edit menu"),
              "an explicit app can open before a later menu step")
        check(try Step.parse("MENU Project Tools") == Step("menu", "Project Tools") && openMenu.writes && !openMenu.navigates,
              "planned menu is an action in the current app")
        check((try? Step.parse("MENU")) == nil && (try? Step.parse("MENU Audio\nTools")) == nil,
              "planned menu needs one label")
        check(!WorkArea.permits(openMenu), "a menu is outside a protected window area")
        for (name, code) in [("page up", kVK_PageUp), ("Page Down", kVK_PageDown)] {
            let local = try Local.checkedCommands("Press " + name) ?? []
            check(local.count == 1 && local[0].op == "key", "single " + name)
            expect(local[0].arg, code, [], nil)
            check(try !KeyStroke.arrowSequence(local + [Step("key", "up")]), "page navigation is not arrow steering")
            let modified = try Local.checkedCommands("Press Option and " + name) ?? []
            check(modified.count == 1 && modified[0].op == "key", "modified " + name)
            expect(modified[0].arg, code, .maskAlternate, nil)
            check(try Local.checkedCommands("Type " + name) == [Step("type", name)], "retain literal " + name)
            let planned = try Step.parse("KEY cmd+shift+" + name)
            expect(planned.arg, code, [.maskCommand, .maskShift], nil)
            check(Local.guardStep(planned, goal: "", label: "", app: "", remote: true), "review " + name)
        }
        for bad in ["page", "page right", "page+up", "cmd+page+down", "page up down", "up page down", "ctrl+ctrl+page up"] {
            reject(bad, nil)
        }
        let functions = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                         kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        for (offset, code) in functions.enumerated() {
            let number = offset + 1
            let key = "f" + String(number)
            for spelling in [key, "F \(number)", "function key \(number)"] {
                let command = "Press " + spelling
                let local = try Local.checkedCommands(command) ?? []
                check(local == [Step("key", key)], "local " + spelling)
                expect(local[0].arg, code, [], nil)
                let chord = try Local.checkedCommands("Press Control and " + spelling) ?? []
                check(chord == [Step("key", "control+" + key)], "local modified " + spelling)
                expect(chord[0].arg, code, .maskControl, nil)
                let planned = try Step.parse("KEY Shift+" + spelling)
                expect(planned.arg, code, .maskShift, nil)
                check(Local.guardStep(planned, goal: "", label: "", app: "Editor", remote: true), "review " + spelling)
                check(!Local.guardStep(Step("key", spelling), goal: command, label: "", app: "Editor", remote: false),
                      "explicit function key")
            }
        }
        for invalid in ["F0", "F03", "F21", "F123", "F+3", "function+key+3", "cmd+f3/",
                        "f3 then f4", "shift+shift+f3", "fn+f3"] {
            reject(invalid, nil)
        }
        check(try Local.checkedCommands("Type F3 then press comma") == [Step("type", "F3 then press comma")],
              "a keyboard alias inside literal text is not a command")
        check(try !KeyStroke.arrowSequence(Local.checkedCommands("Press F3 then press Left") ?? []),
              "function keys do not enter the rapid direction queue")
        check(Local.guardStep(Step("hold", "Shift+F8", [500]), goal: "", label: "", app: "Editor", remote: true),
              "model-issued held function key uses the review gate")
        for (name, code) in [("home", kVK_Home), ("end", kVK_End), ("forward delete", kVK_ForwardDelete)] {
            let parsed = try Local.checkedCommands("Press Shift plus " + name) ?? []
            check(parsed.count == 1 && parsed[0].op == "key", "modified " + name)
            expect(parsed[0].arg, code, .maskShift, nil)
            expect(name, code, [], nil)
        }
        let symbols = [("comma", ",", kVK_ANSI_Comma), ("period", ".", kVK_ANSI_Period),
                       ("semicolon", ";", kVK_ANSI_Semicolon), ("apostrophe", "'", kVK_ANSI_Quote),
                       ("equals", "=", kVK_ANSI_Equal), ("minus", "-", kVK_ANSI_Minus),
                       ("left bracket", "[", kVK_ANSI_LeftBracket), ("right bracket", "]", kVK_ANSI_RightBracket),
                       ("forward slash", "/", kVK_ANSI_Slash), ("backslash", "\\", kVK_ANSI_Backslash),
                       ("grave accent", "`", kVK_ANSI_Grave)]
        let symbolsLayout = KeyboardLayout { code, layer in
            if code == kVK_ANSI_Grave, layer & shiftKey != 0 { return "~" }
            return symbols.first(where: { $0.2 == Int(code) })?.1
        }
        for (name, glyph, code) in symbols {
            for spoken in [name, glyph] {
                let parsed = try Local.checkedCommands("Press " + spoken) ?? []
                check(parsed == [Step("key", glyph)], "local punctuation " + spoken)
                expect(parsed[0].arg, code, [], symbolsLayout)
                expect(try Step.parse("KEY Shift+" + spoken).arg, code, .maskShift, symbolsLayout)
                check(try Local.checkedCommands("Type " + spoken) == [Step("type", spoken)], "literal " + spoken)
            }
        }
        expect("shift+tilde", kVK_ANSI_Grave, .maskShift, symbolsLayout)
        reject("tilde", symbolsLayout)
        reject("ctrl+forward+slash", symbolsLayout)
        reject("ctrl+grave+accent", symbolsLayout)
        for command in ["Press up, left, left, down", "Press up arrow then press right arrow",
                        "Press arrow left then wait 200 ms then press down"] {
            check(try KeyStroke.arrowSequence(Local.checkedCommands(command) ?? []), "bind " + command)
        }
        for command in ["Press left then circle Score then press arrow right",
                        "Press up then draw an arrow pointing to Total then wait 100 ms then press down",
                        "Circle Score then press down"] {
            let steps = try Local.checkedCommands(command) ?? []
            check(try KeyStroke.arrowSequence(steps, allowGuidance: true), "bind guided arrows " + command)
            check(try !KeyStroke.arrowSequence(steps), "guidance needs the final compound route")
        }
        check(try !KeyStroke.arrowSequence([Step("key", "shift+left"), Step("key", "up")]), "modified key")
        check(try !KeyStroke.arrowSequence([Step("key", "up"), Step("type", "left")]), "literal text")
        for step in [Step("hit", "Score"), Step("type", "down"), Step("open", "Calendar"),
                     Step("hold", "down", [500]), Step("key", "shift+left"), Step("say", "Score")] {
            check(try !KeyStroke.arrowSequence([Step("key", "up"), Step("show", "Score"), step], allowGuidance: true),
                  "guided arrows cannot authorize " + step.description)
        }
        do {
            _ = try KeyStroke.arrowSequence([Step("key", "up"), Step("key", "down or left")])
            check(false, "malformed shortcut must not allow a partial list")
        } catch is Problem {
            check(true, "validate every key before the first press")
        }
        expect("CMD + Shift + Left Arrow", kVK_LeftArrow, [.maskCommand, .maskShift], nil)
        expect("ctrl opt right", kVK_RightArrow, [.maskControl, .maskAlternate], nil)
        check(KeyStroke.text.flags.isEmpty && KeyStroke.text.code == kVK_ANSI_A, "text sentinel")
        reject("cmd+a", nil)

        let alternate = KeyboardLayout { code, mods in
            switch Int(code) {
            case kVK_ANSI_Q: return mods & cmdKey == 0 ? "a" : "q"
            case kVK_ANSI_A: return mods & cmdKey == 0 ? "q" : "a"
            case kVK_ANSI_1: return mods & shiftKey == 0 ? "&" : "1"
            case kVK_ANSI_2: return "é"
            case kVK_ANSI_Slash: return "/"
            case kVK_ANSI_RightBracket: return "]"
            default: return nil
            }
        }
        expect("a", kVK_ANSI_Q, [], alternate)
        expect("cmd+a", kVK_ANSI_A, .maskCommand, alternate)
        expect("command q", kVK_ANSI_Q, .maskCommand, alternate)
        expect("⌘+a", kVK_ANSI_A, .maskCommand, alternate)
        expect("Alt+A", kVK_ANSI_Q, .maskAlternate, alternate)
        expect("control+option+q", kVK_ANSI_A, [.maskControl, .maskAlternate], alternate)
        expect("shift+1", kVK_ANSI_1, .maskShift, alternate)
        expect("É", kVK_ANSI_2, [], alternate)
        expect("cmd+/", kVK_ANSI_Slash, .maskCommand, alternate)
        expect("cmd+shift+/", kVK_ANSI_Slash, [.maskCommand, .maskShift], alternate)
        expect("control+]", kVK_ANSI_RightBracket, .maskControl, alternate)
        reject("cmd+/", KeyboardLayout { _, _ in "/" })
        reject("cmd+z", alternate)
        reject("a", KeyboardLayout { _, _ in "a" })
        for bad in ["", "cmd+", "cmd++a", "cmd++", "cmd++/", "cmd+a/", "cmd+n/", "⌘+", "cmd+ +a", "+a", "a+", "q a", "cmd+command+a",
                    "cmd+missing", "cmd+1", "ctrl+cmd+1", "no+a", "cmd+arrow", "arrow a", "a\n", "⌘"] {
            reject(bad, alternate)
        }

        // Query installed layouts without enabling or switching any of them.
        var installed = 0
        for (name, spec, code) in [
            ("French", "cmd+a", kVK_ANSI_Q), ("French", "cmd+q", kVK_ANSI_A),
            ("German", "cmd+z", kVK_ANSI_Y), ("German", "cmd+y", kVK_ANSI_Z),
            ("Russian", "cmd+a", kVK_ANSI_A), ("ABC", "cmd+a", kVK_ANSI_A),
            ("ABC", "cmd+/", kVK_ANSI_Slash),
        ] {
            let filter = [kTISPropertyInputSourceID as String: "com.apple.keylayout." + name] as CFDictionary
            guard let sources = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource],
                  let source = sources.first, let layout = KeyboardLayout.system(source)
            else { print("SKIP", name, spec); continue }
            expect(spec, code, .maskCommand, layout)
            installed += 1
            if name == "German", spec == "cmd+z" {
                expect("cmd+shift+z", kVK_ANSI_Y, [.maskCommand, .maskShift], layout)
                check(layout.glyph(CGKeyCode(kVK_ANSI_Equal), 0) == nil, "German acute accent is a dead key")
            }
            if name == "Russian" {
                expect("ф", kVK_ANSI_A, [], layout)
                reject("a", layout)
            }
        }
        guard let current = KeyboardLayout.current() else {
            print("Current keyboard layout unavailable, current-source checks incomplete.")
            exit(2)
        }
        var roundTrips = 0
        for code in [kVK_ANSI_A, kVK_ANSI_Q, kVK_ANSI_Z, kVK_ANSI_Y] {
            guard let glyph = current.glyph(CGKeyCode(code), cmdKey), glyph.count == 1 else { continue }
            let chord = try KeyStroke("cmd+" + glyph)
            check(chord.code == CGKeyCode(code) && chord.flags == .maskCommand, "current layout round trip")
            roundTrips += 1
        }
        check(roundTrips > 0, "at least one current-layout shortcut")
        print("Passed", checks, "checks including", installed, "installed-layout and", roundTrips, "active-layout chords.")
    }
}
