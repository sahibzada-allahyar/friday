import Combine
import SwiftUI
import AVFoundation

struct AccessView: View {
    typealias Permission = PermissionState.Permission
    private let appName = Bundle.main.bundleURL.deletingPathExtension().lastPathComponent
    private let identity = BuildIdentity.label
    let onboarding: Bool
    let setConnected: (Bool) -> Void
    @ObservedObject var connection: Connection
    let focus: Permission?
    let finish: () -> Void
    let restart: () -> Void
    let dismissTransient: PassthroughSubject<Void, Never>

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var access = PermissionState.current()
    @State private var attempted: Set<Permission> = []
    @State private var selected: Permission?
    @State private var openFailed = false
    @State private var requestingMic = false
    @State private var help = false
    @State private var checked = false
    @State private var note: Overlay?
    private let noteText = "Take a break"

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable().frame(width: 56, height: 56).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(onboarding ? "Meet FRIDAY" : "Permissions")
                                .font(.system(size: 24, weight: .semibold)).accessibilityAddTraits(.isHeader)
                            HStack(spacing: 10) {
                                Text(Bundle.main.bundleIdentifier?.hasPrefix("org.takeoff.desktop.friday.build.") == true
                                     ? appName : "Build \(BuildIdentity.fingerprint)").monospacedDigit()
                                    .foregroundStyle(.secondary).textSelection(.enabled)
                                Button("Show in Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                                }
                                .buttonStyle(.link)
                                .help(Bundle.main.bundlePath)
                            }
                            .font(.caption)
                            Text(subtitle).foregroundStyle(.secondary)
                                .accessibilityLabel(subtitle)
                                .accessibilityValue(access.desktop.summary(microphone: access.status(.microphone).rawValue))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.bottom, 14)
                    if onboarding { exampleButton.padding(.bottom, 18) }
                    SetupProgress(access: access).padding(.leading, 4).padding(.bottom, 6)
                    ForEach(Permission.allCases, id: \.self) { permission in
                        if permission != .microphone { Divider().padding(.leading, 40) }
                        row(permission)
                            .background {
                                if focus == permission && selected == nil {
                                    RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: TakeoffPalette.accent).opacity(0.09))
                                        .padding(.horizontal, -10)
                                }
                            }
                    }
                    if let hint {
                        Text(hint).font(.callout).fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 6).accessibilityElement(children: .combine)
                    }
                }
                .padding(.horizontal, 26).padding(.top, 8).padding(.bottom, 10)
            }
            .scrollBounceBehavior(.basedOnSize)
            footer
        }
        .tint(Color(nsColor: TakeoffPalette.accent))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: access)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
        .onReceive(dismissTransient) { _ in
            // Skipping setup is an explicit action. Escape only dismisses temporary content.
            if help { help = false }
            else if note != nil { removeExample() }
        }
        .onDisappear { removeExample() }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
                refresh()
            }
        }
    }

    private var subtitle: String {
        if access.ready && onboarding { return "Start FRIDAY to check the screen and give it a task." }
        if !onboarding { return "Choose what \(appName) can use on this Mac." }
        return "Ask for guidance or let FRIDAY work in your apps."
    }

    private var exampleButton: some View {
        Button(action: toggleExample) {
            HStack(spacing: 12) {
                Image(systemName: note == nil ? "note.text" : "checkmark")
                    .foregroundStyle(note == nil ? Color(nsColor: TakeoffPalette.accent) : .setupSuccess)
                Text(note == nil ? "Show a note saying “\(noteText)”" : noteText).font(.system(size: 14, weight: .medium))
                    .multilineTextAlignment(.leading)
                Spacer()
                Text(note == nil ? "Try it" : "Remove").fontWeight(.semibold)
                Image(systemName: note == nil ? "arrow.right.circle.fill" : "xmark.circle.fill")
                    .font(.system(size: 21))
                    .foregroundStyle(LinearGradient(colors: [Color(nsColor: TakeoffPalette.cobalt),
                                                              Color(nsColor: TakeoffPalette.violet)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .padding(.horizontal, 17).frame(minHeight: 54)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .keyboardShortcut("t", modifiers: .command)
        .accessibilityLabel(note == nil ? "Try a note on your screen" : "Remove the note from your screen")
        .help("Try or remove a local note without granting access (⌘T)")
    }

    private func row(_ permission: Permission) -> some View {
        let status = access.status(permission)
        let enabled = status == .enabled
        let action = access.action(permission, attempted: attempted.contains(permission))
        let waiting = permission == .microphone && requestingMic
        let preferred = selected == nil ? focus : nil
        let next = !enabled && (preferred ?? access.next(after: attempted)) == permission
        let key: KeyEquivalent = permission == .microphone ? "1" : permission == .screen ? "2" : "3"
        let title = waiting ? "Waiting…" : enabled ? "Manage" : action == .request ? "Set up" : "Open Settings"
        return HStack(spacing: 12) {
            PermissionBadge(permission: permission, enabled: enabled, next: next)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(permission.name).font(.system(size: 14, weight: .semibold))
                    Text(status == .unrequested ? "Off" : status.rawValue)
                        .font(.callout.weight(.medium)).foregroundStyle(enabled ? Color.setupSuccess : .secondary)
                }
                Text(description(permission)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(permission.name), \(status.rawValue). \(description(permission))")
            Spacer(minLength: 0)
            if action != .none {
                let button = Button(title) { request(permission) }
                    .keyboardShortcut(key, modifiers: .command)
                    .disabled(waiting)
                    .accessibilityLabel("\(title) \(permission.name)")
                    .help("\(title) \(permission.name) (⌘\(String(key.character)))")
                if next {
                    button.buttonStyle(.glassProminent).tint(Color(nsColor: TakeoffPalette.action)).foregroundStyle(.white)
                } else if enabled {
                    button.buttonStyle(.link)
                } else {
                    button.buttonStyle(.glass)
                }
            }
        }
        .frame(minHeight: 68)
    }

    private func description(_ permission: Permission) -> String {
        switch permission {
        case .microphone:
            switch access.microphone {
            case .restricted: return "Your Mac restricts voice input. You can still type."
            case .denied: return "You can type or turn on voice in System Settings."
            case .authorized: return "Voice starts when you turn on the mic."
            default: return "Optional. Speak instead of typing. Audio stays local."
            }
        case .screen: return "See the selected display without recording audio."
        case .control:
            if access.status(permission) == .partial { return "Access is on, but macOS still blocks clicks and typing." }
            return "Click, scroll and type in other apps when you ask."
        }
    }

    private var hint: String? {
        if openFailed { return "Open System Settings → Privacy & Security and choose \(selected?.name ?? "the permission")." }
        if access.ready { return onboarding ? "Press Escape twice to stop a task." : nil }
        if let selected, selected != .microphone, access.status(selected) != .enabled {
            let name = selected == .screen ? "Screen & System Audio Recording" : selected.name
            if selected == .screen && !access.desktop.control {
                return "Enable \(appName) in \(name). If macOS offers Later, choose it and use Restart FRIDAY here to reopen this copy."
            }
            return "Enable \(appName) in \(name). Already on? Restart FRIDAY to apply the change."
        }
        if access.status(.control) == .partial { return "Restart \(appName) to check input access again." }
        if access.completed == 1 {
            return access.desktop.screen ? "Allow Accessibility to control other apps." : "Allow Screen Recording to find items on screen."
        }
        return nil
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 11) {
            Divider()
            KeyRow(connection: connection, setConnected: setConnected)
            Divider()
            HStack {
                Button("Access help") { help.toggle() }
                    .buttonStyle(.link).keyboardShortcut("?", modifiers: .command)
                    .popover(isPresented: $help) { troubleshooting }
                Spacer()
                if !access.ready && (access.status(.control) == .partial ||
                    attempted.contains(where: { $0 != .microphone && access.status($0) != .enabled })) {
                    Button("Restart FRIDAY") { removeExample(); restart() }
                }
                if onboarding && !access.ready {
                    Button("Set up later", action: finish)
                        .keyboardShortcut(.return, modifiers: .command).buttonStyle(.glass)
                } else {
                    Button(onboarding ? "Start using FRIDAY" : "Back to Settings", action: finish)
                        .keyboardShortcut(.defaultAction).buttonStyle(.glassProminent)
                        .tint(Color(nsColor: TakeoffPalette.action)).foregroundStyle(.white)
                }
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 26).padding(.bottom, 20).padding(.top, 6)
    }

    private var troubleshooting: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Access on this Mac").font(.headline)
            Text("In System Settings → Privacy & Security, choose \(appName). If access stays off after restarting, an enabled entry may belong to a different build even when Finder shows this path.")
            Text("Keyboard and mouse input is \(access.desktop.input ? "enabled" : "off"). Input Monitoring isn’t needed.")
            Text(identity).accessibilityElement(children: .combine).textSelection(.enabled).font(.caption).foregroundStyle(.secondary)
            Text(Bundle.main.bundlePath).accessibilityElement(children: .combine).textSelection(.enabled).font(.caption).foregroundStyle(.secondary)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
            Divider()
            HStack {
                Button(checked ? "Checked" : "Check again") { refresh(); checked = true }
                    .task(id: checked) {
                        guard checked else { return }
                        do { try await Task.sleep(for: .seconds(2)) } catch { return }
                        checked = false
                    }
                Spacer()
                Button("Restart FRIDAY") { help = false; removeExample(); restart() }
            }
        }
        .fixedSize(horizontal: false, vertical: true).frame(width: 316).padding(20)
        .onExitCommand { help = false }
        .onDisappear { checked = false }
    }

    private func refresh() {
        let current = PermissionState.current()
        if current != access { access = current }
        if note?.count == 0 { note = nil }
    }

    private func removeExample() {
        note?.clear()
        note = nil
    }

    private func toggleExample() {
        if note != nil { removeExample(); return }
        guard let screen = NSApp.keyWindow?.screen ?? NSScreen.main,
              let steps = Local.commands("Show a note saying " + noteText), steps.count == 1, steps[0].op == "say" else { return }
        // An independent overlay never replaces a user's existing annotations or enters cloud history.
        let overlay = Overlay()
        overlay.attach(screen)
        let bounds = screenRect(screen)
        let top = bounds.minY + screen.frame.maxY - screen.visibleFrame.maxY + 16
        overlay.mark("note", CGPoint(x: bounds.midX - 68, y: top), nil, steps[0].arg)
        note = overlay
    }

    private func request(_ permission: Permission) {
        removeExample()
        refresh()
        selected = permission
        openFailed = false
        switch access.action(permission, attempted: attempted.contains(permission)) {
        case .none: return
        case .settings:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + permission.pane) {
                openFailed = !NSWorkspace.shared.open(url)
            }
        case .request:
            attempted.insert(permission)
            switch permission {
            case .screen: _ = CGRequestScreenCaptureAccess()
            case .control:
                let option = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([option: true] as CFDictionary)
            case .microphone:
                requestingMic = true
                Task {
                    _ = await AVCaptureDevice.requestAccess(for: .audio)
                    requestingMic = false
                    refresh()
                }
            }
            refresh()
        }
    }
}
