import SwiftUI
import AVFoundation

/// No Session, command dispatch, remote requests or shared microphone callbacks.
@MainActor final class InstructionDictation: ObservableObject {
    @Published private(set) var active = false
    @Published private(set) var status = ""
    @Published private(set) var level = 0.0
    @Published private(set) var transcript = ""
    private var finalized = ""
    private let voice = Voice()
    private var startTask: Task<Void, Never>?

    func start(file: URL? = nil) {
        guard !active else { return }
        active = true
        finalized = transcript
        voice.onTranscript = { [weak self] text, final in
            guard let self, self.active else { return }
            self.transcript = self.finalized.isEmpty ? text : self.finalized + " " + text
            if final { self.finalized = self.transcript }
        }
        voice.onLevel = { [weak self] in self?.level = $0 }
        voice.onStatus = { [weak self] message in
            guard let self, self.active else { return }
            self.status = message
            if !self.voice.listening && !message.hasPrefix("Preparing") { self.active = false }
        }
        startTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            do { try await self.voice.start(file: file) }
            catch {
                guard !Task.isCancelled else { return }
                self.active = false
                self.status = error.localizedDescription
            }
        }
    }

    func stop() {
        guard active else { return }
        active = false
        startTask?.cancel()
        voice.stop()
        status = transcript.isEmpty ? "No words heard. Try again or type your instructions." : ""
    }

    func clear() {
        stop()
        transcript = ""
        finalized = ""
        status = ""
    }

    func insert(into original: String) -> String {
        stop()
        let result = [original, transcript].filter { !$0.isEmpty }.joined(separator: "\n")
        clear()
        return result
    }
}

struct InstructionEditor: View {
    @Binding var text: String
    @ObservedObject var dictation: InstructionDictation
    let manageMic: () -> Void

    var body: some View {
        Form {
            Section {
                Label("Custom instructions", systemImage: "text.alignleft")
                    .font(.headline)
                Text("How should FRIDAY handle visual requests?").foregroundStyle(.secondary)
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .font(.body).frame(minHeight: 138)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("Use Mail for email and ask before sending.")
                                .foregroundStyle(.tertiary).padding(.leading, 5).allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(10)
                    .background(.background.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityLabel("Custom instructions")
                HStack {
                    Button {
                        if dictation.active { dictation.stop() }
                        else if [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .audio)) {
                            manageMic()
                        } else { dictation.start() }
                    } label: {
                        Label(dictation.active ? "Stop dictation" : "Dictate", systemImage: dictation.active ? "stop.fill" : "mic.fill")
                    }.buttonStyle(.glass)
                    if dictation.active {
                        ProgressView(value: dictation.level).tint(Color(nsColor: TakeoffPalette.voice))
                            .frame(maxWidth: 85).accessibilityLabel("Microphone level")
                    }
                    Spacer()
                    Text("\(text.count) / 1,000").monospacedDigit()
                        .foregroundStyle(text.count > 1000 ? Color.orange : .secondary)
                }
                if !dictation.status.isEmpty {
                    Text(dictation.status).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if AVCaptureDevice.authorizationStatus(for: .audio) == .denied {
                        Button("Review Microphone access", action: manageMic).buttonStyle(.link)
                    }
                }
                if !dictation.transcript.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(dictation.transcript).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("Discard") { dictation.clear() }
                            Spacer()
                            Button("Insert text") { text = dictation.insert(into: text) }.buttonStyle(.glassProminent)
                        }
                    }
                }
            } footer: {
                Text("Dictation stays on this Mac. Insert text to review it before saving. With visual assistance on, the first 1,000 characters are sent with requests. Keep secrets out of instructions.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .onDisappear { dictation.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized { dictation.stop() }
        }
    }
}
