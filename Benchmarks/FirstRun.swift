// LaunchServices smoke test. The tested app receives no arguments.
// Only the verified FRIDAY bar may receive AX writes or optional PID-targeted text.
// APP --attach CDHASH [--textedit DIR [--steer|--steer-keys]] never launches or quits FRIDAY.
// No system-wide input, prompt handling or clicks outside the verified controls.
import AppKit
import CryptoKit
import Security

private func signingHash(_ executable: URL) throws -> String {
    var code: SecStaticCode?
    var details: CFDictionary?
    guard SecStaticCodeCreateWithPath(executable as CFURL, [], &code) == errSecSuccess, let code,
          SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &details) == errSecSuccess,
          let hash = (details as NSDictionary?)?[kSecCodeInfoUnique] as? Data, hash.count >= 6
    else { throw Halt("cdhash_unavailable") }
    return hash.map { String(format: "%02x", $0) }.joined()
}

// Checking a path alone can miss a process that predates a rebuild.
private func runningSignature(_ pid: pid_t, matches hash: String) -> Bool {
    var guest: SecCode?
    var requirement: SecRequirement?
    guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid:pid] as CFDictionary, [], &guest)
            == errSecSuccess, let guest,
          SecRequirementCreateWithString("cdhash H\"\(hash)\"" as CFString, [], &requirement)
            == errSecSuccess, let requirement else { return false }
    return SecCodeCheckValidity(guest, [], requirement) == errSecSuccess
}

struct Halt: Error { let reason: String; init(_ s: String) { reason = s } }
private func ax(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(node, key as CFString, &v) == .success ? v : nil
}
private func element(_ node: AXUIElement, _ key: String) -> AXUIElement? {
    guard let v = ax(node,key), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
    return (v as! AXUIElement)
}
private func tree(_ node: AXUIElement, _ depth: Int = 0) -> [AXUIElement] {
    guard depth < 7 else { return [] }
    return [node] + (ax(node,kAXChildrenAttribute) as? [AXUIElement] ?? []).flatMap { tree($0,depth+1) }
}
private func role(_ node: AXUIElement, _ value: String) -> Bool { ax(node,kAXRoleAttribute) as? String == value }
func now() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
func pause(_ ms: Int) async { try? await Task.sleep(nanoseconds: UInt64(ms)*1_000_000) }
@MainActor private func until(_ ms: Int, every interval: Int = 50, _ f: () -> Bool) async -> Bool {
    let end = now() + Double(ms)
    repeat { if f() { return true }; await pause(interval) } while now() < end
    return f()
}

@main @MainActor final class FirstRun {
    private func ordinary(_ id: String) -> Bool {
        ["org.takeoff.desktop", "org.takeoff.desktop.local", "org.takeoff.desktop.friday", "org.takeoff.desktop.friday.local",
         "org.takeoff.desktop.preview", "org.takeoff.desktop.candidate"].contains(id) ||
        id.range(of: #"^org\.takeoff\.desktop\.friday\.build\.[0-9a-f]{12}\z"#, options: .regularExpression) != nil
    }
    var id = ""
    func isolated(_ owner: NSRunningApplication? = nil) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier != nil || front.processIdentifier==getpid(),
              front.bundleIdentifier != "com.apple.systempreferences" else { return false }
        let apps = NSWorkspace.shared.runningApplications.filter { app in
            guard let identifier = app.bundleIdentifier else { return false }
            return ordinary(identifier) || ["org.takeoff.desktop.development", "org.takeoff.desktop.tests"].contains(identifier)
        }
        guard let owner else { return apps.isEmpty }
        return apps.count == 1 && apps[0].processIdentifier == owner.processIdentifier && matches(owner)
    }
    var out = [String:Any]()
    var signature = ""
    var interrupted = false
    private var attachHash: String?
    private var attached: Bool { attachHash != nil }
    private var launchedHere = false
    func permitted() -> Bool {
        let views=panel()
        let modes = statuses(views)
        let micOff = views.contains { role($0,kAXButtonRole) &&
            (label($0,"Start listening  ⌘D") || label($0,"Start listening")) }
        guard !interrupted, let app=owned, isolated(app), !modes.isEmpty, setupWindow()==nil,
              !setupVisible(views), micOff,
              modes.isDisjoint(with:["MIC ON","Mic on","VISION","HEARING","Listening","Viewing","Review","Choose","HOLD",
                "Ready • Screen shared with DeepSeek on request","Starting on-device speech…"]),
              !views.contains(where:{ role($0,kAXButtonRole) && (label($0,"Allow once") || ax($0,kAXValueAttribute) as? String=="Listening") }),
              (CFPreferencesCopyAppValue("cloud" as CFString,id as CFString) as? NSNumber)?.boolValue != true
        else { interrupted = true; return false }
        return true
    }
    var owned: NSRunningApplication?
    var root: AXUIElement!
    var url: URL!
    var editor: NSRunningApplication?
    var file: URL?
    var stoppedPrefix: String?
    let first = "Café in Montréal"
    var second = "North garden at noon"
    var useKeyboard = false
    func require(_ test: Bool, _ name: String) throws {
        out[name] = test
        if !test { throw Halt(name) }
    }
    func matches(_ app: NSRunningApplication) -> Bool {
        app.bundleIdentifier == id && app.bundleURL?.standardizedFileURL.path.utf8.elementsEqual(url.path.utf8) == true &&
        app.executableURL?.standardizedFileURL.path.utf8.elementsEqual(url.appendingPathComponent("Contents/MacOS/FRIDAY").path.utf8) == true &&
        !app.isTerminated
    }
    func windows() -> [AXUIElement] { ax(root,kAXWindowsAttribute) as? [AXUIElement] ?? [] }
    func window(_ name: String) -> AXUIElement? {
        windows().first { ax($0,kAXTitleAttribute) as? String == name }
    }
    func panel() -> [AXUIElement] {
        let bars = windows().compactMap { w -> [AXUIElement]? in
            guard ax(w,kAXTitleAttribute) as? String != "FRIDAY Settings" else { return nil }
            let views = tree(w)
            return views.contains { role($0,kAXButtonRole) && label($0,"Size, displays and settings") }
                ? views : nil
        }
        return bars.count == 1 ? bars[0] : []
    }
    func label(_ node: AXUIElement, _ name: String) -> Bool {
        [kAXTitleAttribute,kAXDescriptionAttribute,kAXHelpAttribute].contains { ax(node,$0) as? String == name }
    }
    // Small and transient feedback show a short title. The detail remains on the
    // status label, never on the command field or an arbitrary overlay window.
    func statuses(_ views: [AXUIElement]) -> Set<String> {
        var values = Set<String>()
        for view in views where role(view,kAXStaticTextRole) {
            for key in [kAXValueAttribute,kAXHelpAttribute] {
                if let value = ax(view,key) as? String { values.insert(value) }
            }
            if let label = ax(view,kAXDescriptionAttribute) as? String,
               let split = label.range(of:" · ") {
                values.insert(String(label[..<split.lowerBound]))
                values.insert(String(label[split.upperBound...]))
            }
        }
        return values
    }
    func text(_ value: String) -> Bool { statuses(panel()).contains(value) }
    func setupWindow() -> AXUIElement? {
        windows().first {
            guard let title=ax($0,kAXTitleAttribute) as? String else { return false }
            return ["FRIDAY Settings","FRIDAY Permissions","Welcome to FRIDAY"].contains(title)
        }
    }
    func setupVisible(_ views: [AXUIElement]? = nil) -> Bool {
        (views ?? panel()).contains { node in
            if role(node,kAXStaticTextRole) { return ax(node,kAXValueAttribute) as? String == "SETUP" }
            return role(node,kAXButtonRole) && ["Set up · 0/2","Set up · 1/2","Retry capture","Set up key","Set up","Retry"]
                .contains { label(node,$0) }
        }
    }
    // The transient Done and Stopped titles can accompany the same Ready detail.
    // A pending command or visible Stop button is never an idle receipt.
    func settled(_ views: [AXUIElement]) -> Set<String> {
        guard !setupVisible(views), !views.contains(where:{
            role($0,kAXButtonRole) && label($0,"Stop task and listening  Esc Esc")
        }) else { return [] }
        let labels=statuses(views)
        guard labels.isDisjoint(with:["Pending","Working","Starting","Typing","Waiting",
                                      "Paused","PAUSED","Review","Choose","HOLD"]) else { return [] }
        return labels
    }
    func stopped() -> Bool { settled(panel()).contains("Stopped") }
    func ready() -> Bool {
        let labels=settled(panel())
        return !labels.contains("Stopped") && (labels.contains("Ready for your next instruction") ||
            labels.contains("Ready • On-device controls"))
    }
    func active(_ action: String) -> Bool {
        text(action) && button("Stop task and listening  Esc Esc") != nil && !setupVisible()
    }
    func field() -> AXUIElement? {
        let fields = panel().filter { role($0,kAXTextFieldRole) && label($0,"Ask FRIDAY") }
        return fields.count == 1 ? fields[0] : nil
    }
    func button(_ name: String) -> AXUIElement? {
        let matches = panel().filter { role($0,kAXButtonRole) && label($0,name) }
        return matches.count == 1 ? matches[0] : nil
    }
    func valid(_ node: AXUIElement) -> Bool {
        var pid: pid_t = -1
        guard let app=owned, permitted(), AXUIElementGetPid(node,&pid) == .success else { return false }
        return pid == app.processIdentifier && ax(node,kAXEnabledAttribute) as? Bool == true
    }
    func offers(_ node: AXUIElement, _ action: String) -> Bool {
        var names: CFArray?
        return AXUIElementCopyActionNames(node,&names) == .success && (names as? [String])?.contains(action) == true
    }
    func press(_ name: String, guardedBy permission: () -> Bool = { true }) throws {
        guard ["Type a command","Stop task and listening  Esc Esc","Hide FRIDAY"].contains(name),
              let target=button(name), valid(target), offers(target,kAXPressAction), permission()
        else { throw Halt("bar_button") }
        let start=now()
        guard AXUIElementPerformAction(target,kAXPressAction as CFString) == .success else { throw Halt("bar_button") }
        // Compare with another button on the same bar without triggering
        // extra actions or subtracting dispatch time from the Stop deadline.
        if name=="Type a command" {
            let elapsed=now()-start
            out["command_button_ax_ms"]=(out["command_button_ax_ms"] as? [Double] ?? []) + [elapsed]
        }
    }
    // Return collapses Small after each submission. Expand only through its
    // verified keyboard button. Never open a menu, change a size or erase a draft.
    func emptyField(guardedBy permission: () -> Bool) async throws -> AXUIElement {
        if field() == nil {
            try press("Type a command", guardedBy:permission)
            guard await until(800,every:15,{ self.field() != nil }) else { throw Halt("typing_not_expanded") }
            out["typing_expansions"] = (out["typing_expansions"] as? Int ?? 0) + 1
        }
        guard let f=field(), valid(f), ax(f,kAXValueAttribute) as? String == "", permission(),
              offers(f,kAXConfirmAction) else { throw Halt("command_field_unavailable") }
        return f
    }
    func confirmable(_ f: AXUIElement, expected: String, guardedBy permission: () -> Bool) throws {
        guard let current=field(), CFEqual(current,f), valid(f), offers(f,kAXConfirmAction),
              ax(f,kAXValueAttribute) as? String == expected, permission() else { throw Halt("confirm_scope") }
    }
    func prepareConfirm(_ s: String, guardedBy permission: () -> Bool) async throws -> AXUIElement {
        let f = try await emptyField(guardedBy:permission)
        guard AXUIElementSetAttributeValue(f,kAXValueAttribute as CFString,s as CFString) == .success else {
            throw Halt("command_entry")
        }
        try confirmable(f,expected:s,guardedBy:permission)
        return f
    }
    @discardableResult func submit(_ s: String, guardedBy permission: () -> Bool = { true }) async throws -> Double {
        let target=try await prepareConfirm(s,guardedBy:permission)
        let start=now()
        guard AXUIElementPerformAction(target,kAXConfirmAction as CFString) == .success else { throw Halt("bar_confirm") }
        return start
    }
    func launch(_ fresh: Bool) async throws -> NSRunningApplication {
        guard !attached, isolated(owned) else { throw Halt("setup_or_app_in_use") }
        let c = NSWorkspace.OpenConfiguration()
        c.promptsUserIfNeeded = false
        c.addsToRecentItems = false
        c.createsNewApplicationInstance = fresh
        c.allowsRunningApplicationSubstitution = false
        return try await NSWorkspace.shared.openApplication(at:url,configuration:c)
    }
    func inspect() throws {
        guard let setup = setupWindow() else { out["setup_visible"]=false; return }
        out["setup_visible"]=true
        guard ax(setup,kAXTitleAttribute) as? String != "FRIDAY Settings" else { return }
        let views=tree(setup).filter { !role($0,kAXTextFieldRole) && !role($0,kAXTextAreaRole) }
        let labels = views.flatMap { view in
            [kAXValueAttribute, kAXDescriptionAttribute].compactMap { ax(view, $0) as? String }
        }
        out["bundle_path_visible"] = labels.contains(url.path)
        let identity = labels.map { label in
            label.components(separatedBy: "•").map { $0.trimmingCharacters(in: .whitespaces) }
        }.first { $0.count == 3 && $0[1] == id }
        out["identity_visible"] = identity != nil
        if let identity {
            try require(identity[2] == String(signature.prefix(12)), "cdhash_prefix_matches")
        } else if labels.contains("Build " + signature.prefix(12)) {
            out["cdhash_prefix_matches"]=true
        }
        out["access_buttons_present"]=["Microphone","Screen Recording","Accessibility"].allSatisfy { name in
            views.contains { view in
                (role(view,kAXButtonRole) || role(view,"AXLink")) && ["", "Set up ", "Manage ", "Open Settings ", "Request access for ", "Manage for ", "Open Settings for "]
                    .contains { label(view, $0 + name) }
            }
        }
        for t in views {
            if let s = ax(t,kAXValueAttribute) as? String,
               s.hasPrefix("Mic ") || s.hasPrefix("Screen "),
               s.contains("Control "), s.contains("Mic "), s.contains("Screen ") {
                out["screen_reported"]=s.contains("Screen ✓")
                out["control_reported"]=s.contains("Control ✓")
                out["microphone_optional"]=s.contains("Mic optional") || s.contains("Mic Not requested")
                if s.contains("Accessibility ") { out["ax_reported"]=s.contains("Accessibility ✓") }
                if s.contains("Input ") { out["input_reported"]=s.contains("Input ✓") }
            }
        }
    }
    func run(_ arguments: [String]) async throws {
        #if WEB_KEYS
        let args=arguments
        #else
        var args=arguments
        if args.dropFirst().contains("--attach") {
            guard args.count>=4, args[2]=="--attach", args[1].hasPrefix("/"),
                  !args.dropFirst(3).contains("--attach"),
                  args[3].utf8.count==40, args[3].allSatisfy({ $0.isASCII && $0.isHexDigit })
            else { throw Halt("attach_usage") }
            attachHash=args[3].lowercased()
            args.removeSubrange(2...3)
        }
        #endif
        useKeyboard = args.count==5 && args.last=="--steer-keys"
        #if !WEB_KEYS
        let steer = useKeyboard || (args.count==5 && args.last=="--steer")
        #endif
        if useKeyboard {
            guard CGPreflightPostEventAccess() else { throw Halt("driver_input_unavailable") }
            second="Draft for the afternoon"
        }
        #if WEB_KEYS
        guard args.count==3 && args[2]=="--web-arrows" else { throw Halt("usage") }
        #else
        guard args.count==2 || ((args.count==4 || steer) && args[2]=="--textedit") else { throw Halt("usage") }
        #endif
        url=URL(fileURLWithPath:args[1],isDirectory:true).standardizedFileURL
        guard url.pathExtension=="app", url.resolvingSymlinksInPath().path==url.path,
              let bundle=Bundle(url:url), let identifier=bundle.bundleIdentifier,
              ordinary(identifier),
              let exe=bundle.executableURL, exe.lastPathComponent=="FRIDAY" else { throw Halt("unexpected_bundle") }
        id = identifier
        out["sha256"]=SHA256.hash(data:try Data(contentsOf:exe)).map { String(format:"%02x",$0) }.joined()
        if let expected = ProcessInfo.processInfo.environment["TAKEOFF_EXPECTED_SHA256"] {
            try require(expected == out["sha256"] as? String, "expected_executable")
        }
        signature = try signingHash(exe)
        guard AXIsProcessTrusted() else { throw Halt("driver_access_unavailable") }
        if !attached && !isolated() { throw Halt("setup_or_app_in_use") }
        guard (CFPreferencesCopyAppValue("cloud" as CFString,id as CFString) as? NSNumber)?.boolValue != true
        else { throw Halt("cloud_enabled") }
        #if !WEB_KEYS
        if let pin=attachHash {
            out["mode"]="attach"
            guard args[1].utf8.elementsEqual(url.path.utf8),
                  exe.standardizedFileURL.path.utf8.elementsEqual(url.appendingPathComponent("Contents/MacOS/FRIDAY").path.utf8),
                  exe.resolvingSymlinksInPath().path==exe.path, signature==pin, try signingHash(url)==pin,
                  let app=NSRunningApplication.runningApplications(withBundleIdentifier:id).first, isolated(app),
                  app.isFinishedLaunching, app.activationPolicy == .regular,
                  runningSignature(app.processIdentifier,matches:pin)
            else { throw Halt("attach_identity_or_isolation") }
            owned=app
            out["identity_verified"]=true
            root=AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root,0.4)
            // A new screen sample may still be pending. Never steer an existing
            // task, dismiss a dialog, or confirm a pre-existing command.
            let idle=await until(4000) {
                self.ready() || self.setupWindow() != nil || self.setupVisible() ||
                    self.button("Stop task and listening  Esc Esc") != nil
            }
            if setupWindow() != nil {
                interrupted=true
                try inspect()
                throw Halt("setup_open")
            }
            guard idle, ready(), permitted(), runningSignature(app.processIdentifier,matches:pin),
                  (field().map { ax($0,kAXValueAttribute) as? String == "" } ?? (button("Type a command") != nil))
            else { interrupted=true; throw Halt("not_local_idle") }
            out["initial_local_ready"]=true
            if args.count>=4 {
                try await document(URL(fileURLWithPath:args[3],isDirectory:true),steer:steer)
            } else {
                out["status_only"]=true
            }
            return
        }
        #endif
        let before=Date(), t=now()
        let app=try await launch(true)
        guard matches(app), let launched=app.launchDate, launched>=before.addingTimeInterval(-1) else {
            throw Halt("unexpected_instance")
        }
        try require(runningSignature(app.processIdentifier, matches:signature), "process_signature_matches")
        owned=app
        launchedHere=true
        let stamp=ISO8601DateFormatter().string(from:Date())
        FileHandle.standardError.write(Data("Launched FRIDAY PID \(app.processIdentifier) at \(stamp)\n".utf8))
        out["identity_verified"]=true
        root=AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root,0.4)
        try require(await until(7000) {
            app.isFinishedLaunching && (!self.panel().isEmpty || self.setupWindow() != nil)
        },"ordinary_launch")
        try require(app.activationPolicy == .regular,"regular_app")
        if setupWindow() != nil {
            interrupted=true
            try inspect()
            throw Halt("setup_open")
        }
        out["bar_ms"]=Int(now()-t)
        let compact = button("Type a command") != nil
        guard compact || field() != nil || setupVisible() else {
            interrupted=true
            throw Halt("no_keyboard_control")
        }
        out["compact_at_launch"]=compact
        let local = await until(8000) {
            self.text("Ready • On-device controls") && !self.setupVisible()
        }
        out["initial_local_ready"]=local
        out["initial_setup"]=setupVisible()
        try inspect()
        // This state requires a live frame and successful AX and PostEvent checks in the app.
        guard local, permitted(), compact || field().map({ ax($0,kAXValueAttribute) as? String == "" }) == true
        else { interrupted=true; throw Halt("setup_or_not_local") }
        out["local_ready_ms"]=Int(now()-t)
        #if WEB_KEYS
        try await arrows()
        #else
        let beforeNote=windows().count
        try await submit("add a note saying Takeoff local check")
        try require(await until(2100) {
            self.ready() && self.windows().count>beforeNote &&
            (self.button("Type a command") != nil || self.field().map { ax($0,kAXValueAttribute) as? String == "" } == true)
        },"note_accepted")
        out["note_window_added"]=windows().count>beforeNote
        out["setup_after_note"]=setupVisible()
        try await submit("wait 2000 ms")
        try require(await until(850) { self.active("Waiting") },"wait_started")
        let stopping=now()
        try press("Stop task and listening  Esc Esc")
        let stoppedInTime = await until(1200,every:15) { self.stopped() }
        out["stop_observed_ms"]=Int(now()-stopping)
        out["stop_status"]=category()
        try require(stoppedInTime,"stop_seen")
        // Stopped is transient. The bar must settle to local Ready without
        // restarting the wait or reporting completion after cancellation.
        let hold = now()
        repeat {
            guard permitted(), stopped() || (ready() && !text("Done")) else { throw Halt("stop_regressed") }
            await pause(75)
        } while now()-hold < 2100
        try require(ready(),"stop_held")
        out["setup_after_stop"]=setupVisible()
        if button("Hide FRIDAY") != nil {
            try press("Hide FRIDAY")
            try require(await until(2000) { self.panel().isEmpty && self.window("FRIDAY")==nil },"bar_hidden")
            out["settings_left_visible"]=window("FRIDAY Settings") != nil
            guard setupWindow()==nil else { interrupted=true; throw Halt("setup_reopened") }
            let reopened=try await launch(false)
            try require(matches(reopened) && reopened.processIdentifier==app.processIdentifier,"same_instance")
            try require(await until(8000) {
                !self.panel().isEmpty && self.text("Ready • On-device controls") && !self.setupVisible()
            },"bar_reopened")
        } else {
            // Do not synthesize clicks into a menu that could change screens or focus.
            guard button("Size, displays and settings") != nil, permitted() else { throw Halt("hide_missing") }
            out["hide_reopen_skipped"]="menu_only"
        }
        if args.count>=4 { try await document(URL(fileURLWithPath:args[3],isDirectory:true), steer:steer) }
        #endif
    }
    // Keep cleanup and background reads separate. A failed receipt must
    // survive later reads and only a verified different URL is a mismatch.
    private var checkingCleanup = false
    private var editorWindow: AXUIElement?
    private var editorArea: AXUIElement?
    func editorText(_ foreground: Bool=true) -> String? {
        let key = checkingCleanup ? "cleanup_editor_check" : foreground ? "editor_check" : "background_editor_check"
        func reject(_ cause: String) -> String? {
            out[key]=cause
            return nil
        }
        guard let ed=editor, !ed.isTerminated, let file else { return reject("editor_unavailable") }
        guard !foreground || (ed.isActive && NSWorkspace.shared.frontmostApplication?.processIdentifier == ed.processIdentifier)
        else { return reject("editor_inactive") }
        let a=AXUIElementCreateApplication(ed.processIdentifier)
        guard let wins=ax(a,kAXWindowsAttribute) as? [AXUIElement] else { return reject("windows_unavailable") }
        if wins.count>1 { out["multiple_editor_windows"]=true; return reject("multiple_windows") }
        guard let w=wins.first else { return reject("no_visible_window") }
        if let editorWindow, !CFEqual(editorWindow,w) { return reject("window_changed") }
        if ax(w,kAXModalAttribute) as? Bool == true || role(w,kAXSheetRole)
            || (ax(w,kAXChildrenAttribute) as? [AXUIElement] ?? []).contains(where: { role($0,kAXSheetRole) }) {
            return reject("editor_prompt")
        }
        var raw: CFTypeRef?
        let status=AXUIElementCopyAttributeValue(w,kAXDocumentAttribute as CFString,&raw)
        switch status {
        case .success: break
        case .cannotComplete: return reject("document_unresponsive")
        case .noValue: return reject("document_unavailable")
        case .attributeUnsupported: return reject("document_unsupported")
        default: return reject("document_unreadable")
        }
        guard let ref=raw as? String, let current=URL(string:ref), current.isFileURL,
              current.host?.isEmpty != false, current.path.hasPrefix("/") else { return reject("document_invalid") }
        guard current.standardizedFileURL.resolvingSymlinksInPath()==file else { return reject("document_mismatch") }
        let field: AXUIElement
        if foreground {
            guard let front=element(a,kAXFocusedWindowAttribute),
                  let focus=element(a,kAXFocusedUIElementAttribute) else { return reject("focus_unavailable") }
            guard CFEqual(front,w), role(focus,kAXTextAreaRole),
                  let parent=element(focus,kAXWindowAttribute), CFEqual(parent,w) else { return reject("focus_changed") }
            if let editorArea, !CFEqual(editorArea,focus) { return reject("field_changed") }
            field=focus
        } else {
            guard let editorArea, let edit=tree(w).first(where:{CFEqual($0,editorArea) && role($0,kAXTextAreaRole)})
            else { return reject("field_unavailable") }
            field=edit
        }
        guard let value=ax(field,kAXValueAttribute) as? String else { return reject("value_unavailable") }
        if editorWindow == nil { editorWindow=w; editorArea=field }
        out.removeValue(forKey:key)
        return value
    }
    // Record classifications only, never arbitrary status or document text.
    func category() -> String {
        let labels = statuses(panel())
        for (prefix, key) in [
            ("The editor changed during Select All", "selection_unverified"),
            ("The editor changed", "editor_changed"), ("Text or selection changed", "content_changed"),
            ("Could not verify the insertion point", "cursor_unverified"),
            ("No editable field", "field_missing"), ("Text verification timed out", "verification_timeout"),
            ("Waiting for the previous text timed out", "delivery_timeout"),
            ("Focus changed", "focus_changed"), ("Secure input", "secure_input"), ("Allow Accessibility", "access"),
            ("You have control", "takeover"), ("You took control", "takeover"), ("Enable DeepSeek", "cloud_required"),
            ("Choose Connect FRIDAY", "cloud_required"),
            ("Review", "review"), ("Stopped", "stopped"), ("Paused", "paused"), ("PAUSED", "paused"),
            ("HOLD", "review"), ("SETUP", "setup"), ("Working", "active"),
            ("Waiting", "active"), ("Typing", "active"), ("Pending", "pending"), ("Ready", "ready")
        ] where labels.contains(where: { $0.hasPrefix(prefix) }) { return key }
        return "other"
    }
    func edit(_ name: String, request: String, before: String, expected: String) async throws {
        let start = try await submit(request) { self.ready() && self.editorText() == before }
        _ = await until(4000) { self.editorText() == expected || self.text("Paused") || self.text("Review") }
        let elapsed = Int(now()-start)
        let focused = editorText()
        let actual = focused ?? editorText(false)
        out[name+"_observed_ms"] = elapsed
        out[name+"_focused"] = focused != nil
        out[name+"_outcome"] = actual == expected ? "exact" : actual == before ? "unchanged" :
            actual == before+expected ? "appended" : actual == nil ? "unavailable" : "other"
        out[name+"_status"] = category()
        if name == "first", text("Paused") {
            out["edit_refused"] = focused == before
            out["accessibility_error"] = text("Allow Accessibility in Privacy & Security.")
            throw Halt("edit_refused")
        }
        try require(focused?.utf8.elementsEqual(expected.utf8) == true, name+"_received")
        let complete = await until(1500) { self.ready() }
        out[name+"_completion_ms"] = Int(now()-start)
        try require(complete, name == "first" ? "first_complete" : "edit_complete")
        try require(permitted() && editorText()?.utf8.elementsEqual(expected.utf8) == true,
                    name+"_exact_at_completion")
    }
    // Test normal key handling without directing any keyboard event to the desktop.
    func enter(_ value: String, in field: AXUIElement, after draft: String) async throws {
        func focused() -> Bool {
            guard let current=element(root,kAXFocusedUIElementAttribute) else { return false }
            return CFEqual(current,field) && ax(field,kAXFocusedAttribute) as? Bool == true
        }
        guard let app=owned, valid(field), editorText() != nil, active("Typing"),
              runningSignature(app.processIdentifier, matches:signature),
              ax(field,kAXValueAttribute) as? String == draft else { throw Halt("key_scope") }
        if draft.isEmpty {
            guard AXUIElementSetAttributeValue(field,kAXFocusedAttribute as CFString,kCFBooleanTrue) == .success,
                  await until(400,focused) else { throw Halt("bar_focus") }
        }
        var expected=draft
        let src=CGEventSource(stateID:.privateState)
        for character in value {
            guard focused(), active("Typing"), editorText() != nil, valid(field),
                  ax(field,kAXValueAttribute) as? String == expected,
                  let down=CGEvent(keyboardEventSource:src,virtualKey:0,keyDown:true),
                  let up=CGEvent(keyboardEventSource:src,virtualKey:0,keyDown:false)
            else {throw Halt("key_target_changed")}
            let units=Array(String(character).utf16)
            for event in [down,up] {
                event.flags=[]
                event.keyboardSetUnicodeString(stringLength:units.count,unicodeString:units)
                event.postToPid(app.processIdentifier)
            }
            expected.append(character)
            guard await until(250,{ ax(field,kAXValueAttribute) as? String == expected })
            else { throw Halt("bar_key_delivery") }
        }
    }
    // Optional supervised --textedit DIR --steer or --steer-keys.
    func steeringTrial() async throws {
        // Different indexed streams expose stale, repeated and skipped chunks.
        func series(_ prefix:String) -> String {
            (0..<850).map { prefix+String(format:"%04d",$0) }.joined()
        }
        let stream=series("x"), otherStream=series("y")
        let stopExpected=second+otherStream
        var phase="first_stream"
        defer {
            if phase != "finished" {
                out["steer_failed_during"]=phase
                out["steer_status"]=category()
            }
        }
        func prefix(_ base:String) throws -> String {
            guard let s=editorText() else { throw Halt(out["editor_check"] as? String ?? "editor_unreadable") }
            guard s.hasPrefix(base), (base.isEmpty ? stream : stopExpected).hasPrefix(s) else { throw Halt("unexpected_stream_text") }
            guard s.count < base.count+stream.count else { throw Halt("stream_finished_before_interruption") }
            return s
        }
        func progress(_ base:String) async throws -> Int {
            let start = now()
            while now()-start<1800 {
                let n=try prefix(base).count
                if n>base.count && active("Typing") {return n}
                await pause(30)
            }
            throw Halt("stream_not_active")
        }
        func stable(_ expected:String, afterStop:Bool=false) async throws {
            let start=now()
            repeat {
                await pause(50)
                guard editorText()==expected else {
                    out["stability_elapsed_ms"]=now()-start
                    out["stability_cause"]=out["editor_check"] as? String ?? "content_changed"
                    throw Halt("late_edit_or_focus_change")
                }
                if afterStop && (text("Done") || button("Stop task and listening  Esc Esc") != nil) {
                    throw Halt("stop_regressed")
                }
            } while now()-start<5000
        }
        out["stream_length"]=stream.count
        out["keyboard_steering"]=useKeyboard
        try await submit("type "+stream) {self.ready() && self.editorText()==""}
        _=try await progress("")
        phase="correction_entry"
        let f=try await emptyField { self.active("Typing") && ((try? prefix("").count) ?? 0)>0 }
        var draft="", lengths=[Int]()
        for part in ["press cmd+a", " then type ", second] {
            guard valid(f) else { throw Halt("steer_lost_scope") }
            guard ax(f,kAXValueAttribute) as? String == draft else { throw Halt("steer_field_changed") }
            guard active("Typing") else {
                out["steer_status"] = category()
                throw Halt("steer_no_longer_active")
            }
            guard try prefix("").count > 0 else { throw Halt("steer_empty_editor") }
            if useKeyboard {
                try await enter(part,in:f,after:draft)
            } else {
                guard AXUIElementSetAttributeValue(f,kAXValueAttribute as CFString,(draft+part) as CFString) == .success
                else {throw Halt("correction_entry")}
            }
            draft+=part
            guard ax(f,kAXValueAttribute) as? String == draft else {throw Halt("correction_entry")}
            lengths.append(try prefix("").count)
            out["correction_progress"]=lengths
            await pause(90)
        }
        try require(lengths[2]>lengths[0] && lengths==lengths.sorted(), "progress_during_entry")
        guard valid(f), ax(f,kAXValueAttribute) as? String == draft, active("Typing"),
              try prefix("").count>=lengths[2] else {throw Halt("correction_scope")}
        var beforeCorrection=0
        try confirmable(f,expected:draft) {
            guard self.active("Typing"), let current=try? prefix("").count, current>=lengths[2] else {return false}
            beforeCorrection=current
            return true
        }
        phase="correction_commit"
        let accepted=now()
        guard AXUIElementPerformAction(f,kAXConfirmAction as CFString) == .success else { throw Halt("bar_confirm") }
        phase="correction_delivery"
        let returned=now()
        out["correction_ax_roundtrip_ms"]=returned-accepted
        out["correction_chars_before"]=beforeCorrection
        var largestSource=beforeCorrection
        var firstSource:Int?
        var replacementSeen:Int?
        var samples=0
        var gap=0.0
        var previous=returned
        // The receiver may briefly have an empty selection replacement.
        // Returning to an old prefix after the change is never valid.
        while now()-accepted<4000 {
            guard let editor=editorText() else { throw Halt("correction_scope_changed") }
            let t=now()
            samples+=1
            gap=max(gap,t-previous)
            previous=t
            if !editor.isEmpty && stream.hasPrefix(editor) {
                guard replacementSeen==nil, editor.count>=largestSource else {throw Halt("source_regression")}
                guard editor.count<stream.count else {throw Halt("correction_after_stream_completed")}
                if firstSource==nil {firstSource=editor.count}
                largestSource=editor.count
            } else {
                guard second.hasPrefix(editor), editor.count >= (replacementSeen ?? 0)
                else {throw Halt("unexpected_replacement_text")}
                if !editor.isEmpty && (replacementSeen ?? 0)==0 {out["correction_first_effect_ms"]=t-accepted}
                replacementSeen=editor.count
                if editor==second {break}
            }
            await pause(7)
        }
        out["correction_samples"]=samples
        out["correction_largest_sample_gap_ms"]=gap
        out["correction_source_growth_since_press"]=largestSource-beforeCorrection
        if let firstSource {
            out["correction_source_growth_after_first_read"]=largestSource-firstSource
        }
        out["correction_ms"]=Int(ceil(now()-accepted))
        out["correction_status"]=category()
        try require(replacementSeen==second.count && editorText()==second,"correction_exact")
        phase="correction_hold"
        try await stable(second)
        try require(permitted() && ready(),"correction_held")

        phase="second_stream"
        try await submit("type "+otherStream) {self.ready() && self.editorText()==self.second}
        let initial=try await progress(second)
        await pause(140)
        guard active("Typing"), try prefix(second).count>initial else {throw Halt("no_second_progress")}
        phase="stop_commit"
        var atStop=0
        var before=now()
        try press("Stop task and listening  Esc Esc") {
            guard let count=try? prefix(second).count, count>initial else {return false}
            atStop=count
            before=now()
            return true
        }
        let stopReturned=now()
        phase="stop_delivery"
        out["stop_ax_roundtrip_ms"]=stopReturned-before
        var initialPostStop:Int?
        var last=atStop
        var seen=false
        repeat {
            let length=try prefix(second).count
            guard length>=last else {throw Halt("unexpected_regression")}
            if initialPostStop==nil {initialPostStop=length}
            if length != last { out["last_edit_after_stop_ms"]=Int(ceil(now()-before)); last=length }
            seen=stopped()
            if !seen { await pause(15) }
        } while !seen && now()-before<1200
        let observed=now()
        let toIdle=observed-before
        if seen {out["stop_observed_after_return_ms"]=observed-stopReturned}
        out["typing_stop_observed_ms"]=Int(ceil(toIdle))
        out["typing_stop_within_100ms"]=seen && toIdle<=100
        try require(seen,"typing_stop_seen")
        let partial=try prefix(second)
        guard partial.count>=last else {throw Halt("stop_regression")}
        if partial.count>last {out["last_edit_after_stop_ms"]=Int(ceil(now()-before))}
        out["additional_characters_at_stop"]=partial.count-atStop
        if let initialPostStop {out["stop_growth_after_first_read"]=partial.count-initialPostStop}
        out["stopped_prefix_length"]=partial.count-second.count
        try require(partial.count>second.count,"stopped_mid_stream")
        phase="stop_hold"
        try await stable(partial, afterStop:true)
        try require(permitted() && ready() && !text("Done"),"typing_stop_held")
        stoppedPrefix=partial
        phase="receiver_limits"
        // An edit already in flight may arrive during AX confirmation.
        // Count that strict check as inconclusive. Dispatch time is unknown.
        try require(largestSource==beforeCorrection,"correction_no_observed_growth")
        try require(partial.count==atStop,"stop_no_observed_growth")
        try require(toIdle<=100,"stop_observed_within_budget")
        phase="finished"
    }
    func document(_ scratch: URL, steer: Bool) async throws {
        guard let app=owned, permitted(), runningSignature(app.processIdentifier, matches:signature)
        else { throw Halt("identity_lost") }
        guard !attached || ready() else {throw Halt("attachment_busy")}
        let fm=FileManager.default
        let dir=scratch.appendingPathComponent("takeoff-test-"+UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        let doc=dir.appendingPathComponent("Takeoff-"+UUID().uuidString+".txt")
        try Data().write(to:doc,options:.withoutOverwriting)
        file=doc.standardizedFileURL.resolvingSymlinksInPath()
        let te=URL(fileURLWithPath:"/System/Applications/TextEdit.app",isDirectory:true)
        let old=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.TextEdit")
        let config=NSWorkspace.OpenConfiguration()
        // A new PID alone can still restore unrelated documents after the first keystroke.
        // This launch argument is scoped to the disposable process. Keep the window guards.
        config.arguments=["-ApplePersistenceIgnoreState","YES"]
        config.createsNewApplicationInstance=true
        config.promptsUserIfNeeded=false
        config.addsToRecentItems=false
        config.allowsRunningApplicationSubstitution=false
        let ed=try await NSWorkspace.shared.open([doc],withApplicationAt:te,configuration:config)
        guard ed.bundleIdentifier=="com.apple.TextEdit",ed.bundleURL?.standardizedFileURL==te,
              !old.contains(where:{$0.processIdentifier==ed.processIdentifier}) else { throw Halt("not_new_textedit") }
        editor=ed
        try require(await until(4200) { self.editorText()=="" },"isolated_empty_file")
        let settled=now()
        repeat {
            await pause(50)
            guard editorText()=="" && permitted() else { throw Halt("editor_scope_changed") }
        } while now()-settled<650
        if steer { try await steeringTrial(); return }
        try await edit("first", request:"type "+first, before:"", expected:first)
        try await edit("replacement", request:"press cmd+a then type "+second, before:first, expected:second)
        // Only a fresh launch gets the intentional focus change and refusal.
        if attached { return }
        try await submit("wait 2000 ms then type stale") { self.editorText()==self.second }
        try require(await until(750) { self.active("Waiting") },"delayed_edit_active")
        guard permitted(), editorText()==second else { throw Halt("focus_changed") }
        _=app.activate(options:[])
        guard await until(650,{ app.isActive && !ed.isActive }) else {
            try press("Stop task and listening  Esc Esc")
            throw Halt("could_not_switch_focus")
        }
        let switched = now()
        let focusFailure = "Focus changed. Stopped before sending more input."
        var rejected=false
        repeat {
            guard editorText(false)==second else { throw Halt("edit_after_focus_change") }
            if !rejected && text(focusFailure) {
                rejected=true
                out["focus_observed_ms"] = Int(now()-switched)
            }
            await pause(40)
        } while now()-switched < 2350
        out["focus_status"] = category()
        let unchanged = editorText(false) == second
        out["focus_text_unchanged"] = unchanged
        try require(rejected && text(focusFailure) && unchanged, "stale_edit_rejected")
    }
    func cleanup() async {
        checkingCleanup=true
        guard let app=owned, root != nil, permitted(), runningSignature(app.processIdentifier, matches:signature)
        else { return }
        if launchedHere && !attached && matches(app) {
            _=app.terminate()
            out["quit"]=await until(3000) { app.isTerminated }
        }
        guard let ed=editor else { return }
        out["test_editor_quit"]=false
        guard let url=file, let expected=editorText(false),
              ["",first,second].contains(expected) || stoppedPrefix==expected else { return }
        if out["failure"]==nil && expected != (stoppedPrefix ?? second) { return }
        let bytes = Data(expected.utf8)
        func unchanged() -> Bool {
            if attached && (!permitted() || !ready()) { return false }
            return url.resolvingSymlinksInPath() == url && editorText(false)?.utf8.elementsEqual(bytes) == true
        }
        func saved() -> Bool { (try? Data(contentsOf:url)) == bytes }
        let start=now()
        while now()-start < 55_000 && unchanged() && !saved() { await pause(250) }
        out["autosave_wait_ms"]=Int(now()-start)
        let matches = unchanged() && saved()
        out["saved"]=matches
        // Only quit our single-window test instance with unchanged, already saved contents.
        guard matches, unchanged() else { return }
        _=ed.terminate()
        out["test_editor_quit"]=await until(2800) { ed.isTerminated }
    }
    #if WEB_KEYS
    static func main() {
        let app=NSApplication.shared
        app.setActivationPolicy(.regular)
        Task { await runTrial(); exit(0) }
        app.run()
    }
    #else
    static func main() async { await runTrial() }
    #endif
    static func runTrial() async {
        let root=URL(fileURLWithPath:NSTemporaryDirectory())
        let lock=root.appendingPathComponent("takeoff-desktop-test-\(getuid()).lock")
        let fd=open(lock.path,O_RDWR|O_CREAT|O_CLOEXEC|O_NOFOLLOW,0o600)
        guard fd>=0,flock(fd,LOCK_EX | LOCK_NB)==0 else { exit(3) }
        defer { close(fd) }
        let trial=FirstRun()
        do { try await trial.run(CommandLine.arguments) }
        catch let problem as Halt { trial.out["failure"]=problem.reason }
        catch { trial.out["failure"]="launch_or_file_error" }
        await trial.cleanup()
        let controllerOK:Bool
        if let hash=trial.attachHash {
            controllerOK=trial.owned.map {
                trial.isolated($0) && runningSignature($0.processIdentifier,matches:hash)
            } ?? false
            trial.out["attached_preserved"]=controllerOK
        } else {
            controllerOK=trial.out["quit"] as? Bool==true
        }
        let receiverOK=trial.editor==nil || (trial.out["test_editor_quit"] as? Bool==true &&
            trial.out["saved"] as? Bool==true)
        if trial.out["failure"]==nil {
            if !controllerOK {trial.out["failure"]=trial.attached ? "attachment_changed" : "quit_unverified"}
            else if !receiverOK {trial.out["failure"]=trial.out["saved"] as? Bool == true ?
                "scratch_quit_unverified" : "autosave_unverified"}
        }
        let ok=trial.out["failure"]==nil && controllerOK && receiverOK
        trial.out["passed"]=ok
        let json=try! JSONSerialization.data(withJSONObject:trial.out,options:[.prettyPrinted,.sortedKeys])
        FileHandle.standardOutput.write(json+Data([10]))
        if !ok { exit(1) }
    }
}
