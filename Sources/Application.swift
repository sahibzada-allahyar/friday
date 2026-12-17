import AVFoundation
import AppKit
import Carbon

@main @MainActor final class Application: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    var state: Session!
    var global: Any?, local: Any?
    var hotKey: EventHotKeyRef?, micKey: EventHotKeyRef?
    private var voiceKey = VoiceShortcut()
    var handler: EventHandlerRef?
    var settings: Settings!
    private var restarting = false
    private var lease: ControllerLease?
    #if TAKEOFF_TESTING
    var trialSpeech: Process?
    #endif
    static func main() {
        let app = NSApplication.shared
        let delegate = Application()
        app.delegate = delegate
        #if TAKEOFF_TESTING
        app.setActivationPolicy(CommandLine.arguments.contains("--scenario") ? .accessory : .regular)
        #else
        app.setActivationPolicy(.regular)
        #endif
        withExtendedLifetime(delegate) { app.run() }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Return from launch before waiting so NSWorkspace can hand the new
        // PID to the previous process. Never register or capture during a wait.
        let args = CommandLine.arguments.filter { $0.hasPrefix(ControllerCopy.restartPrefix) }
        if !args.isEmpty {
            guard let here = ControllerCopy.current, args == [here.restartArgument] else {
                declineLaunch("This is a different copy of FRIDAY.")
                return
            }
            Task {
                let deadline = ContinuousClock.now.advanced(by: .seconds(6))
                while ContinuousClock.now < deadline {
                    if beginSession() { return }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                declineLaunch("The other copy of FRIDAY is still open.")
            }
        } else if !beginSession() {
            declineLaunch("Couldn’t start another FRIDAY session.")
        }
    }

    private func declineLaunch(_ message: String) {
        #if TAKEOFF_TESTING
        if CommandLine.arguments.contains("--scenario") {
            FileHandle.standardError.write(Data("Test controller startup declined.\n".utf8))
            exit(2)
        }
        #endif
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = "Quit any other FRIDAY or Takeoff copy and open the exact app you want in Finder."
        alert.runModal()
        NSApp.terminate(nil)
    }

    private func beginSession() -> Bool {
        guard let claim = ControllerLease.acquire() else { return false }
        lease = claim
        state = Session()
        if let saved = SavedPreferences().barSize, let size = BarSize(rawValue: saved) {
            state.bar.resize(size)
        }
        state.bar.onResize = { UserDefaults.standard.set($0.rawValue, forKey: "barSize") }
        settings = Settings(state)
        state.bar.onGear = { [weak self] in self?.settings.show() }
        state.bar.onResolve = { [weak self] destination in
            guard let self else { return }
            switch destination {
            case .retry: self.state.capture()
            case .screen: self.settings.show(permission: .screen)
            case .control: self.settings.show(permission: .control)
            case .microphone: self.settings.show(permission: .microphone)
            case .openRouter: self.settings.show(pageForKey: true)
            }
        }
        settings.changed = { [weak self] in self?.register() }
        settings.restart = { [weak self] in self?.restart() }
        settings.mayResume = { [weak self] in self?.restarting == false }
        installMenu()
        monitors()
        #if TAKEOFF_TESTING
        if CommandLine.arguments.contains("--scenario") {
            state.bar.onResize = { _ in }
            state.bar.resize(.large)
            state.tracing = true
            Task { await runScenario() }
            return true
        }
        #endif
        state.onVoiceShortcutChange = { [weak self] in self?.voiceShortcut($0) }
        settings.load()
        register()
        if DesktopAccess.current().complete {
            state.appear()
            NSApp.deactivate()
        } else {
            settings.show(onboarding: true)
        }
        return true
    }

    private func restart() {
        guard !restarting else { return }
        restarting = true
        if let hotKey {
            UnregisterEventHotKey(hotKey)
            self.hotKey = nil
        }
        Task {
            let config = NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance = true
            config.allowsRunningApplicationSubstitution = false
            do {
                guard let here = ControllerCopy.current, here.matches(NSRunningApplication.current, selfCheck: true) else {
                    throw Problem("This copy changed. Quit FRIDAY and open the intended copy from Finder.")
                }
                config.arguments = [here.restartArgument]
                config.addsToRecentItems = false
                let app = try await NSWorkspace.shared.openApplication(at: here.bundle, configuration: config)
                guard here.matches(app) else {
                    throw Problem("Quit FRIDAY and open it again from Finder.")
                }
                NSApp.terminate(nil)
            } catch {
                restarting = false
                register()
                let alert = NSAlert(error: error)
                alert.messageText = "Couldn’t restart FRIDAY"
                alert.runModal()
                settings.resumeIfNeeded()
            }
        }
    }
    func installMenu() {
        let m = NSMenu()
        let item = NSMenuItem()
        let sub = NSMenu(title: "FRIDAY")
        m.addItem(item)
        item.submenu = sub
        sub.addItem(withTitle: "Show or hide FRIDAY", action: #selector(toggle), keyEquivalent: "").target =
            self
        sub.addItem(withTitle: "Settings…", action: #selector(configure), keyEquivalent: ",").target = self
        sub.addItem(withTitle: "Stop", action: #selector(halt), keyEquivalent: ".").target = self
        sub.addItem(.separator())
        sub.addItem(
            withTitle: "Quit FRIDAY", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenuItem()
        let em = NSMenu(title: "Edit")
        m.addItem(edit)
        edit.submenu = em
        for (name, key) in [("Cut", "x"), ("Copy", "c"), ("Paste", "v"), ("Select All", "a")] {
            em.addItem(
                withTitle: name,
                action: Selector(name == "Select All" ? "selectAll:" : name.lowercased() + ":"),
                keyEquivalent: key)
        }
        NSApp.mainMenu = m
    }
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard state != nil, settings != nil, !restarting else { return nil }
        return NSApp.mainMenu?.items.first?.submenu?.copy() as? NSMenu
    }
    @objc func configure() {
        guard !restarting else { return }
        settings?.show()
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let state, settings != nil, !restarting else { return false }
        return item.action != #selector(halt) || state.active || state.listeningRequested
    }
    @objc func halt() { state?.stop("menu") }
    @objc func toggle() {
        guard let state, let settings, !restarting else { return }
        if settings.window.isVisible { settings.bringForward(); return }
        if state.bar.panel.isVisible {
            state.hide()
        } else {
            state.appear()
            if state.bar.size == .large { state.bar.focus() }
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard let state, let settings, !restarting else { return false }
        if settings.window.isVisible { settings.bringForward(); return true }
        state.appear()
        if state.bar.size == .large { state.bar.focus() }
        return true
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        state?.displaysChanged()
    }
    func voiceShortcut(_ available: Bool) {
        voiceKey.update(available: available, now: ProcessInfo.processInfo.systemUptime)
        if !available {
            if let micKey {
                UnregisterEventHotKey(micKey)
                self.micKey = nil
            }
        } else if micKey == nil {
            guard handler != nil else { state.bar.voiceShortcutUnavailable = true; return }
            let result = RegisterEventHotKey(
                UInt32(kVK_ANSI_D), UInt32(cmdKey), EventHotKeyID(signature: 0x5441_4b45, id: voiceKey.id),
                GetApplicationEventTarget(), 0, &micKey)
            state.bar.voiceShortcutUnavailable = result != noErr || micKey == nil
        }
    }
    func register() {
        if let hotKey {
            UnregisterEventHotKey(hotKey)
            self.hotKey = nil
        }
        if handler == nil {
            var spec = EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(
                GetApplicationEventTarget(),
                { _, event, context in
                    guard let context, let event else { return OSStatus(eventNotHandledErr) }
                    var key = EventHotKeyID()
                    guard
                        GetEventParameter(
                            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                            nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                        key.signature == 0x5441_4b45
                    else { return OSStatus(eventNotHandledErr) }
                    let pointer = Unmanaged<Application>.fromOpaque(context)
                    let id = key.id
                    MainActor.assumeIsolated {
                        let delegate = pointer.takeUnretainedValue()
                        // A queued event can outlive the visible bar or registration.
                        if delegate.voiceKey.accepts(id: id), delegate.micKey != nil,
                           delegate.state.voiceShortcutAvailable {
                            delegate.state.toggleVoice()
                        } else if id == 1, delegate.hotKey != nil {
                            delegate.toggle()
                        }
                    }
                    return noErr
                }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        guard handler != nil else { state.bar.showShortcutUnavailable = true; return }
        let opt = SavedPreferences().shortcut
        let result = RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(
                [controlKey, controlKey | optionKey, controlKey | shiftKey, cmdKey | shiftKey][
                    min(3, max(0, opt))]), EventHotKeyID(signature: 0x5441_4b45, id: 1),
            GetApplicationEventTarget(), 0, &hotKey)
        state.bar.showShortcutUnavailable = result != noErr || hotKey == nil
    }
    @objc private func frontAppChanged(_ notification: Notification) {
        guard let state, state.audit.recording && state.active else { return }
        state.log("front_app_changed")
    }

    func monitors() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(frontAppChanged(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        let mask: NSEvent.EventTypeMask = [
            .keyDown, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .scrollWheel,
        ]
        global = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated { _ = self?.observe(event, external: true) }
        }
        local = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                guard let self else { return false }
                return self.settings.handleAccessKey(event) || self.observe(event, external: false)
            }
            return handled ? nil : event
        }
    }
    func observe(_ event: NSEvent, external: Bool) -> Bool {
        guard let state, state.bar.panel.isVisible, event.cgEvent?.getIntegerValueField(.eventSourceUserData) != inputTag
        else { return false }
        if event.type == .keyDown {
            if event.keyCode == 53 && !event.isARepeat {
                let picker = state.belongsToPicker(event)
                if !external && !picker && state.bar.isEditing && !state.active && !state.listeningRequested {
                    state.bar.endTyping()
                    return true
                }
                // Let a first Escape dismiss the native picker or its sheet.
                // The ordinary double-Escape emergency stop still runs.
                state.escape()
                return !external && !picker
            }
            // A failed registration leaves other apps' Command-D alone.
            if !external, micKey == nil, state.voiceShortcutAvailable,
               voiceKey.accepts(timestamp: event.timestamp),
               event.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.command],
               event.keyCode == kVK_ANSI_D, !event.isARepeat {
                state.toggleVoice()
                return true
            }
        }
        if external && !state.belongsToPicker(event) {
            let source = event.type == .keyDown ? "keyboard" : event.type == .scrollWheel ? "scroll" : "mouse"
            state.takeover(source)
        }
        return false
    }
    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if let global { NSEvent.removeMonitor(global) }
        if let local { NSEvent.removeMonitor(local) }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        state?.hide()
    }
    #if TAKEOFF_TESTING
    // The same app and event loop, limited to one explicit test window. No control socket or background listener.
    func runScenario() async {
        let args = CommandLine.arguments
        func val(_ name: String) -> String? {
            guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        do {
            guard let path = val("--scenario"), let id = val("--window").flatMap(UInt32.init),
                let pid = val("--pid").flatMap(Int32.init),
                let spec = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path)))
                    as? [String: Any],
                let events = spec["events"] as? [[String: Any]], let duration = spec["duration"] as? Int,
                (200...150000).contains(duration)
            else { throw Problem("Scenario requires --scenario file.json --window id --pid pid") }
            state.log(
                "permissions",
                [
                    "capture": CGPreflightScreenCaptureAccess(), "accessibility": AXIsProcessTrusted(),
                    "post": CGPreflightPostEventAccess(), "singleSnapshotReplay": 1,
                ])
            guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess(),
                let app = NSRunningApplication(processIdentifier: pid),
                let rows = CGWindowListCopyWindowInfo([.optionIncludingWindow, .excludeDesktopElements], id)
                    as? [[String: Any]],
                let row = rows.first, (row[kCGWindowOwnerPID as String] as? Int32) == pid,
                let name = row[kCGWindowName as String] as? String,
                name.hasPrefix("Takeoff ") || name.hasPrefix("Takeoff-")
            else { throw Problem("Expected a visible, titled Takeoff test window and screen + input access.") }
            let eligible = name == "Takeoff Notebook" || name == "Takeoff Grid"
            let testDocument = app.bundleIdentifier == "com.apple.TextEdit" && name.hasPrefix("Takeoff-")
            guard eligible || testDocument else {
                throw Problem("The test runner accepts disposable fixture windows only.")
            }
            if testDocument {
                guard let win = AX.focused(pid), let doc = AX.value(win, kAXDocumentAttribute) as? String,
                    let url = URL(string: doc), url.isFileURL,
                    url.lastPathComponent.hasPrefix("Takeoff-"),
                    url.deletingLastPathComponent().lastPathComponent.hasPrefix("takeoff-test-")
                else {
                    throw Problem("Use Benchmarks/textedit.py to create a temporary test document.")
                }
            }
            state.windowID = id
            state.drive.protectedWindow = id
            state.drive.protectedPID = pid
            state.cloud = spec["cloud"] as? Bool ?? false
            state.shareSequence = state.cloud && spec["shareSequence"] as? Bool == true
            if spec["singleSnapshotReplay"] != nil {
                guard spec["singleSnapshotReplay"] as? Bool == true,
                      name == "Takeoff Notebook", app.executableURL?.lastPathComponent == name,
                      CGPreflightPostEventAccess(), state.cloud, !state.shareSequence, duration <= 30000,
                      spec["acoustic"] == nil, spec["rapid"] as? Bool != true,
                      let replay = SnapshotReplay(spec, events) else { throw Problem("Bad replay scope.") }
                state.snapshotReplay = replay
            }
            if spec["acoustic"] as? Bool == true {
                guard name == "Takeoff Grid", !state.cloud, duration <= 15000 else {
                    throw Problem("Invalid acoustic test scope.")
                }
                state.acousticTest = true
            }
            state.drive.pace = Pace(rawValue: spec["pace"] as? Int ?? 1) ?? .balanced
            state.voice.rapidCommands = spec["rapid"] as? Bool ?? false
            state.providerFast = spec["fast"] as? Bool ?? true
            app.activate(options: [])
            state.appear()
            let f = try await state.frame()
            state.drive.protectedRect = f.rect
            state.runStart = clockMS()
            state.log(
                "scenario_ready",
                ["width": f.rect.width, "height": f.rect.height, "front": state.drive.frontPID == pid])
            var last = 0
            for e in events {
                guard let at = e["at"] as? Int, at >= last, at < duration else {
                    throw Problem("Events must have increasing millisecond times")
                }
                last = at
                try await delay(at - Int(clockMS() - state.runStart))
                if state.snapshotReplay?.failed == true { throw Problem("Replay scope changed.") }
                if let text = e["text"] as? String {
                    state.bar.field.stringValue = text
                    state.bar.send()
                }
                if let audio = e["audio"] as? String { state.toggleVoice(file: URL(fileURLWithPath: audio)) }
                if let steps = e["steps"] as? [String] {
                    state.submit("test actions", source: "actions", direct: try steps.map(Step.parse))
                }
                if let action = e["control"] as? String {
                    switch action {
                    case "mic-trial" where state.acousticTest:
                        state.toggleVoice()
                    case "speak-slow", "speak-fast", "speak-stop":
                        guard state.acousticTest, state.voice.listening, app.isActive else {
                            state.log("trial_speech_skipped")
                            continue
                        }
                        let i = action == "speak-slow" ? 1 : (action == "speak-fast" ? 2 : 3)
                        let proc = Process()
                        proc.executableURL = URL(fileURLWithPath: "/usr/bin/say")
                        proc.arguments = [
                            "-v", "Samantha", "-r", "170", ["Slow down", "Go faster", "Stop"][i - 1],
                        ]
                        proc.terminationHandler = { [weak self] _ in
                            Task { @MainActor in self?.state.log("synthesis_finished", ["cue": i]) }
                        }
                        trialSpeech = proc
                        state.log("synthesis_requested", ["cue": i])
                        try proc.run()
                    case "end-mic" where state.acousticTest:
                        if state.listeningRequested || state.active { state.stop("trial_timeout") }
                    case "stop": state.bar.halt()
                    case "escape": state.escape()
                    case "mute": if state.voice.listening { state.toggleVoice() }
                    case "takeover": state.takeover()
                    case "hide": state.hide()
                    case "show": state.appear()
                    case "focus": state.bar.focus()
                    case "approve":
                        if eligible && state.waiting && !state.bar.approve.isHidden { state.bar.allow() }
                    case "proof" where !state.acousticTest:
                        let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
                        try await FixtureProof.snapshot(
                            windowID: id, pid: pid, to: folder.appendingPathComponent("desktop-\(at).png"))
                        state.log("proof", ["at": at])
                    case "snapshot":
                        if let v = state.bar.panel.contentView,
                            let bitmap = v.bitmapImageRepForCachingDisplay(in: v.bounds)
                        {
                            v.cacheDisplay(in: v.bounds, to: bitmap)
                            if let image = bitmap.representation(using: .png, properties: [:]) {
                                let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
                                try image.write(
                                    to: folder.appendingPathComponent("panel-\(at).png"),
                                    options: .withoutOverwriting)
                            }
                        }
                    case "sample":
                        state.log(
                            "sample",
                            [
                                "marks": state.overlay.count, "active": state.active,
                                "question": state.overlay.questionVisible,
                                "frame": state.sight.latest?.number ?? 0, "listening": state.voice.listening,
                            ])
                    default: throw Problem("Unknown test control")
                    }
                }
            }
            try await delay(duration - Int(clockMS() - state.runStart))
            if let replay = state.snapshotReplay, replay.failed || state.requests != 1 {
                throw Problem("Replay scope or request count failed.")
            }
            state.log(
                "scenario_end",
                [
                    "active": state.active, "frames": state.sight.latest?.number ?? 0,
                    "marks": state.overlay.count, "cost": state.total,
                ])
        } catch { state.log("scenario_failed", ["reason": error.localizedDescription]) }
        NSApp.terminate(nil)
    }
    #endif
}
