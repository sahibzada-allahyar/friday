import Combine
import SwiftUI
import AppKit

private struct Preferences: Equatable {
    var pace: Int
    var fast: Bool
    var shortcut: Int
    var debug: Bool
    var rapid: Bool
    var instructions: String
}

private final class PreferencesModel: ObservableObject {
    @Published var page = SettingsPage.general
    @Published var draft = Preferences(pace: 1, fast: true, shortcut: 0,
                                       debug: false, rapid: false, instructions: "")
}

private enum SettingsPage: String, CaseIterable {
    case general = "General", instructions = "Instructions", cloud = "OpenRouter"
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .instructions: "text.alignleft"
        case .cloud: "cloud"
        }
    }
}

private struct PreferencesView: View {
    @ObservedObject var model: PreferencesModel
    @ObservedObject var connection: Connection
    @ObservedObject var dictation: InstructionDictation
    let usage: ModelUsage
    let shortcutWarning: String?
    let manage: (PermissionState.Permission?) -> Void
    let setConnected: (Bool) -> Void
    let save: () -> Void
    @State private var access = PermissionState.current()

    var body: some View {
        VStack(spacing: 0) {
            Picker("Settings", selection: $model.page) {
                ForEach(SettingsPage.allCases, id: \.self) { page in
                    Label(page.rawValue, systemImage: page.symbol).tag(page)
                }
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.large)
            .padding(.horizontal, 22).padding(.vertical, 10)
            switch model.page {
            case .general: general
            case .instructions:
                InstructionEditor(text: $model.draft.instructions, dictation: dictation, manageMic: { manage(.microphone) })
            case .cloud: cloud
            }
            Divider()
            HStack {
                Button("Quit FRIDAY") { NSApp.terminate(nil) }.buttonStyle(.glass)
                Spacer()
                if !dictation.transcript.isEmpty && model.page != .instructions {
                    Button("Review dictation") { model.page = .instructions }
                }
                Button(action: save) {
                    Text("Save and return").foregroundStyle(.white)
                }
                .disabled(dictation.active || !dictation.transcript.isEmpty)
                .keyboardShortcut(.defaultAction).buttonStyle(.glassProminent)
                .tint(Color(nsColor: TakeoffPalette.action))
            }
            .controlSize(.large).padding(.horizontal, 22).padding(.vertical, 14)
        }
        .tint(Color(nsColor: TakeoffPalette.accent))
        .task {
            while !Task.isCancelled {
                access = .current()
                connection.refresh()
                do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            }
        }
    }

    private var general: some View {
        Form {
            Section {
                AccessSummary(access: access, manage: manage)
                Button { model.page = .cloud } label: {
                    HStack {
                        Label("OpenRouter", systemImage: "key")
                        Spacer()
                        Text(connection.status.rawValue).foregroundStyle(connection.status == .verified ? Color.setupSuccess : .secondary)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Section("Controls") {
                if let shortcutWarning {
                    Label(shortcutWarning, systemImage: "exclamationmark.triangle")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                Picker(selection: $model.draft.shortcut) {
                    Text("⌃ Space").tag(0)
                    Text("⌃⌥ Space").tag(1)
                    Text("⌃⇧ Space").tag(2)
                    Text("⌘⇧ Space").tag(3)
                } label: { Label("Show or hide FRIDAY", systemImage: "keyboard") }
                Picker(selection: $model.draft.pace) {
                    ForEach(Pace.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                } label: { Label("Action speed", systemImage: "speedometer") }
                Toggle(isOn: $model.draft.rapid) {
                    Label("Directions and pace", systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                    Text("Listen for short directions and speed changes. Say “normal mode” for general instructions.")
                }
            }
            Section {
                Toggle(isOn: $model.draft.debug) {
                    Label("Local debug log", systemImage: "doc.text.magnifyingglass")
                    Text("Records events without audio, screenshots or transcripts.")
                }.help("~/Library/Logs/FRIDAY/debug.jsonl")
                Text("To include commands and replies, choose Start Test Session from the ••• menu in the bar.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.formStyle(.grouped).toggleStyle(.switch)
    }

    private var cloud: some View {
        Form {
            Section("API key") {
                KeyRow(connection: connection, setConnected: setConnected)
                if let limit = connection.checkedLimit {
                    LabeledContent("Key cap at last check", value: limit.description)
                    Text("This cap applies to the key across apps. Your account balance and other limits may differ.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Text("Key verification does not check model access or credit.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if connection.sharing != .disconnected {
                Section("Model") {
                    Picker("Model routing", selection: $model.draft.fast) {
                        Text("Low latency").tag(true)
                        Text("Throughput").tag(false)
                    }
                    if [.missing, .invalid, .exhausted].contains(connection.status) {
                        Label("Resolve the key issue before making visual requests.", systemImage: "exclamationmark.triangle")
                    }
                }
            }
            Section("This launch") {
                LabeledContent("Model requests", value: usage.requestSummary)
                ProgressView(value: usage.requestShare).accessibilityLabel("Request limit")
                LabeledContent("Charges", value: usage.costSummary)
                ProgressView(value: usage.chargeShare).accessibilityLabel("Reported cost limit")
                if usage.unconfirmed > 0 {
                    Label("\(usage.unconfirmed) attempts without cost confirmation", systemImage: "exclamationmark.triangle")
                }
                Text("These counters restart when you quit. A canceled or outstanding request may still be billed. Check OpenRouter for actual charges.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.formStyle(.grouped).toggleStyle(.switch)
    }
}

@MainActor final class Settings: NSObject, NSWindowDelegate {
    let session: Session
    let window = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .resizable],
                         backing: .buffered, defer: false)
    private let prefs = UserDefaults.standard
    private var resumeBar = false
    private let model = PreferencesModel()
    private let connection = Connection()
    private let dictation = InstructionDictation()
    private let dismissTransient = PassthroughSubject<Void, Never>()
    private var showingAccess = false

    // NSPanel normally interprets Escape as a request to close the whole window.
    func handleAccessKey(_ event: NSEvent) -> Bool {
        guard showingAccess, event.type == .keyDown, event.keyCode == 53,
              event.window === window, window.isKeyWindow else { return false }
        if !event.isARepeat { dismissTransient.send() }
        return true
    }

    private var original: Preferences?
    var restart: () -> Void = {}
    var mayResume: () -> Bool = { true }
    var changed: () -> Void = {}

    init(_ session: Session) {
        self.session = session
        super.init()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.hidesOnDeactivate = false
    }

    func load() {
        let saved = SavedPreferences(prefs)
        session.drive.pace = saved.pace
        loadSharing(saved)
        session.providerFast = saved.fast
        session.preferences = saved.instructions
        session.voice.rapidCommands = saved.rapid
        session.debugEnabled = saved.debug
        session.log("settings", ["rapid": session.voice.rapidCommands, "cloud": session.cloud])
    }

    private func loadSharing(_ saved: SavedPreferences) {
        session.cloud = saved.cloud
        session.shareSequence = saved.sequence
        connection.sharing = saved.sharing
    }

    private func setConnected(_ enabled: Bool) {
        // Recompute the fingerprint at activation. The key may have changed
        // since the successful check or since SwiftUI last drew the button.
        if enabled { connection.refresh() }
        guard SavedPreferences.connect(enabled, verified: connection.status == .verified, in: prefs) else { return }
        loadSharing(SavedPreferences(prefs))
    }

    func bringForward() {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func display<Content: View>(_ view: Content, title: String, size: NSSize, minHeight: CGFloat, accessPage: Bool = false) {
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        showingAccess = accessPage
        window.titleVisibility = accessPage ? .hidden : .visible
        window.contentMinSize = NSSize(width: 510, height: minHeight)
        window.contentMaxSize = NSSize(width: 670, height: 780)
        window.title = title
        window.contentView = host
        window.setContentSize(size)
        if !window.isVisible { window.center() }
        bringForward()
    }

    func show(onboarding: Bool = false, permission: PermissionState.Permission? = nil, pageForKey: Bool = false) {
        guard !window.isVisible else { bringForward(); return }
        resumeBar = onboarding || session.bar.panel.isVisible
        session.pauseForSettings()
        connection.refresh()
        if onboarding {
            showAccess(onboarding: true, permission: permission)
            return
        }
        model.draft = Preferences(pace: session.drive.pace.rawValue, fast: session.providerFast,
                            shortcut: SavedPreferences(prefs).shortcut,
                            debug: session.debugEnabled, rapid: session.voice.rapidCommands,
                            instructions: session.preferences)
        original = model.draft
        model.page = pageForKey ? .cloud : .general
        if let permission { showAccess(onboarding: false, permission: permission) }
        else { showPreferences() }
    }

    private func showPreferences() {
        let page = PreferencesView(model: model, connection: connection, dictation: dictation,
                                   usage: session.usage,
                                   shortcutWarning: session.bar.shortcutWarning,
                                   manage: { [weak self] in self?.showAccess(onboarding: false, permission: $0) },
                                   setConnected: { [weak self] in self?.setConnected($0) },
                                   save: { [weak self] in self?.apply() })
        display(page, title: "FRIDAY Settings", size: NSSize(width: 558, height: 548), minHeight: 420)
    }

    private func showAccess(onboarding: Bool, permission: PermissionState.Permission? = nil) {
        dictation.stop()
        let page = AccessView(onboarding: onboarding, setConnected: { [weak self] in
            self?.setConnected($0)
        }, connection: connection, focus: permission, finish: { [weak self] in
            if onboarding { self?.window.close() } else { self?.showPreferences() }
        }, restart: { [weak self] in
            guard let self else { return }
            if !onboarding && (self.model.draft != self.original || !self.dictation.transcript.isEmpty) {
                let alert = NSAlert()
                alert.messageText = "Restart without saving changes?"
                alert.informativeText = "Return to Settings first to save your preferences. macOS keeps permission changes."
                alert.addButton(withTitle: "Back to Settings")
                alert.addButton(withTitle: "Discard and restart")
                guard alert.runModal() == .alertSecondButtonReturn else {
                    self.showPreferences()
                    return
                }
            }
            self.restart()
        }, dismissTransient: dismissTransient)
        display(page, title: onboarding ? "Welcome to FRIDAY" : "FRIDAY Permissions",
                size: NSSize(width: 558, height: onboarding ? 586 : 496), minHeight: onboarding ? 464 : 390, accessPage: true)
    }

    private func apply() {
        let draft = model.draft
        prefs.set(draft.pace, forKey: "pace")
        prefs.set(draft.fast, forKey: "fast")
        prefs.set(draft.shortcut, forKey: "shortcut")
        prefs.set(draft.debug, forKey: "debugLog")
        prefs.set(draft.rapid, forKey: "rapid")
        prefs.set(draft.instructions, forKey: "preferences")
        load()
        window.close()
        changed()
    }

    func windowWillClose(_ notification: Notification) {
        dictation.clear()
        window.contentView = nil
        NSApp.deactivate()
        guard resumeBar else { return }
        DispatchQueue.main.async { self.resumeIfNeeded() }
    }

    // A close can race the asynchronous restart. Recheck at delivery and
    // let the caller retry if the handoff failed after the window closed.
    func resumeIfNeeded() {
        guard resumeBar, mayResume(), !window.isVisible, !session.bar.panel.isVisible else { return }
        session.appear()
    }
}
