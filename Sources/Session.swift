import AppKit
import Carbon
import CoreVideo

// Reopening the bar or leaving a file panel starts a new registration.
// A shortcut queued before the transition must never enable the mic later.
struct VoiceShortcut {
    private(set) var id: UInt32 = 1 // 1 is reserved for the bar
    private var since: TimeInterval?

    mutating func update(available: Bool, now: TimeInterval) {
        if !available {
            since = nil
        } else if since == nil {
            id = id == .max ? 2 : id + 1
            since = now
        }
    }

    func accepts(id received: UInt32) -> Bool { since != nil && id == received }
    func accepts(timestamp: TimeInterval) -> Bool { timestamp.isFinite && (since.map { timestamp >= $0 } ?? false) }
}

/// Visual evidence is a reason to recheck the result, never proof that the goal succeeded.
struct ClickObservation {
    let pid: pid_t
    let point: CGPoint
    let targetChanged: Bool
    let screenChanged: Bool
    let responseArea: CGRect?

    init(unconfirmedAt point: CGPoint, pid: pid_t) {
        self.pid = pid
        self.point = point
        targetChanged = false
        screenChanged = false
        responseArea = nil
    }

    private static func region(_ p: CGPoint) -> CGRect {
        CGRect(x: p.x - 48, y: p.y - 24, width: 96, height: 48)
    }

    init(pid: pid_t, point: CGPoint, before: Frame, after: Frame, settled: Bool = false, area: CGRect? = nil) {
        self.pid = pid
        self.point = point
        let local = after.pixelChange(from: before, area: Self.region(point)) == true
        targetChanged = settled && local
        screenChanged = local || after.pixelChange(from: before) == true
        responseArea = targetChanged ? area : nil
    }

    // Two observations of the same changed target can include an idle
    // confirmation. Polling old pixels twice cannot establish persistence.
    // Keep these frames out of the history and duplicate-click guard.
    struct Response {
        private var candidate: Frame?
        private(set) var latest: Frame?
        private(set) var evidenceArea: CGRect?
        var settled: Bool { evidenceArea != nil }

        func current(_ image: Frame?, sent: Double, now: Double) -> Bool {
            guard let area = evidenceArea, let image, let latest,
                  image.fresh(since: sent, at: now) else { return false }
            // An unrelated preview can present new frames while the button's
            // confirmed response stays on screen. Compare its exact pixels.
            return image.retainsSurface(latest, area: area, exact: true)
        }

        mutating func observe(_ next: Frame?, before: Frame, point: CGPoint, sent: Double, now: Double,
                              target: CGRect? = nil) {
            evidenceArea = nil
            guard before.fresh(since: -.infinity, at: sent), let next, (latest ?? before).reference.permits(next),
                  next.evidenceMS > sent, next.fresh(since: sent, at: now) else {
                candidate = nil
                return
            }
            if let latest, latest.latestObservationMS >= next.latestObservationMS { return }
            latest = next
            // A neighbouring control can animate while the clicked button stays unchanged.
            let local = ClickObservation.region(point)
            let area = target.map { $0.intersection(local) } ?? local
            // Preserve the same minimum changed area in points on Retina displays.
            let scale = CGFloat(CVPixelBufferGetWidth(next.buffer)) / next.rect.width
            let threshold = Int(22 * min(16, max(1, scale * scale)))
            guard area.contains(point), next.pixelChange(from: before, area: area, threshold: threshold) == true
            else { candidate = nil; return }
            guard let candidate, !next.changed(from: candidate, area: area) else {
                self.candidate = next
                return
            }
            if next.latestObservationMS >= max(sent + 150, candidate.latestObservationMS + 80) {
                evidenceArea = area
            }
        }
    }

    func blocks(_ next: CGPoint, pid: pid_t) -> Bool {
        // A clock, video or notification elsewhere must not authorise a duplicate press.
        self.pid == pid && !targetChanged && hypot(next.x - point.x, next.y - point.y) <= 16
    }

    static func canReplan(using frame: Frame, after dispatch: Double?, at now: Double = clockMS()) -> Bool {
        guard let dispatch else { return true }
        return frame.evidenceMS > dispatch && frame.fresh(since: dispatch, at: now)
    }
}

@MainActor final class Session {
    let bar = Bar(), overlay = Overlay(), drive = Drive(), voice = Voice()
    var sight = Sight()
    var selectedScreen = NSScreen.screens.first!
    private var displays = DisplayGeometry.current()
    private var progress: TaskProgress?
    private lazy var questions = TaskQuestions { [weak self] answer in
        guard let self else { return }
        if answer != nil, self.progress?.standaloneWindow == true { self.progress?.completed = 1 }
        self.overlay.question(answer)
        if answer == nil && !self.active { self.bar.working(false) }
    }
    var task: Task<Void, Never>? {
        didSet {
            if !active {
                directions = nil
                progress = nil
                muteAtUsageBoundary()
            }
            bar.working(active, finishingQuestion: questions.finishing)
        }
    }
    var setup: Task<Void, Never>?
    var speechStart: Task<Void, Never>?
    private var appOptions = 0
    private var appRequest: Step?
    private var appAnswer: Int?
    private var failedLaunch: (pid: pid_t, time: Double)?
    private var issuedInput = false
    var spoken = Utterance()
    private var resetOnFreshSpeech = false
    // The prefix may finish before or after its final dictation result.
    // A tail needs both that exact result and a verified keyboard destination.
    struct ControlFocus {
        var focus: KeyboardTarget
        var clicked: KeyboardTarget?
        var namedField: AX.PointerTarget?

        var receiver: KeyboardTarget? {
            guard focus.window != nil, focus.field != nil, clicked?.permits(focus) == true else { return nil }
            return focus
        }
        func permits(_ next: KeyboardTarget) -> Bool {
            guard let window = focus.window, let other = next.window, CFEqual(window, other) else { return false }
            return focus.permits(next) || clicked?.permits(next) == true
        }
    }
    private var handoff: (target: ControlFocus?, tail: String?)?
    private var sequence: ControlFocus?
    // Capture identity at the start of a word. A later recognition result
    // cannot grant a different receiver permission to consume the arrow.
    private struct DirectionFocus {
        let expires: ContinuousClock.Instant
        let pid: pid_t
        let target: KeyboardTarget
        var correction: (revision: Int, expires: ContinuousClock.Instant)?
    }
    private var onsetFocus: DirectionFocus?
    private var onsetRead: Task<Void, Never>?
    private func bindDirection(_ captured: ContinuousClock.Instant?, packet: Duration = .zero) {
        onsetRead?.cancel()
        onsetRead = nil
        onsetFocus = nil
        let correction = pendingAction ? generation : nil
        let directionsReady = !waiting
        guard !trimming, let captured, !acousticTest, voice.rapidCommands,
              directionsReady || correction != nil, !voice.possibleStop else { return }
        // The tap timestamps the first frame. Keep late starts out, but give
        // an already-started focus check time after a larger packet arrives.
        let end = captured + min(packet, .milliseconds(100))
        let startBy = min(captured + .milliseconds(120), end + .milliseconds(40))
        guard captured <= .now, .now < startBy,
              let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier > 0, app.processIdentifier != getpid(),
              drive.protectedPID == nil || drive.protectedPID == app.processIdentifier,
              windowID == drive.protectedWindow, windowID == nil || drive.protectedPID != nil,
              let name = app.localizedName, let bundle = app.bundleIdentifier,
              !Local.forbiddenApp(name), !Local.controller(bundle),
              AXIsProcessTrusted(), CGPreflightPostEventAccess(), !IsSecureEventInputEnabled()
        else { return }
        let pid = app.processIdentifier
        let expires = directionsReady ? captured + .milliseconds(1500) : captured
        let correctionExpiry = captured + .seconds(8)
        onsetRead = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let target = await Task.detached(priority: .userInitiated) { () -> KeyboardTarget? in
                guard .now < startBy, app.isActive, !app.isTerminated else { return nil }
                return KeyboardTarget.read(pid)
            }.value
            guard !Task.isCancelled, .now < end + .milliseconds(120), app.isActive,
                  let target, target.window != nil, target.permits(target) else { return }
            self?.onsetFocus = DirectionFocus(expires: expires, pid: pid, target: target,
                                             correction: correction.map { ($0, correctionExpiry) })
            try? await Task.sleep(until: correction == nil ? expires : correctionExpiry, clock: .continuous)
            if !Task.isCancelled { self?.onsetFocus = nil }
        }
    }
    // Final speech callbacks can arrive together after a busy main actor.
    // In directions mode alone, preserve their order inside the existing
    // keyboard task. Never let a slow receiver accumulate a long replay.
    private struct Directions {
        let focus: DirectionFocus
        private static let lifetimeMS = 500.0
        private var pending: [(step: Step, deadline: Double)] = []
        private(set) var deadline: Double

        init(at now: Double, focus: DirectionFocus) {
            deadline = now + Self.lifetimeMS
            self.focus = focus
        }
        mutating func append(_ keys: [Step], at now: Double, pace: Pace) -> Bool {
            // A new list shares one deadline. Refuse a batch that cannot
            // fit its pacing delays. Keep single-word expiry independent.
            let intervals = pending.count + keys.count
            guard intervals < Local.rapidLimit,
                keys.count <= 1 || Double(intervals * pace.interval) < Self.lifetimeMS
            else { return false }
            pending += keys.map { ($0, now + Self.lifetimeMS) }
            return true
        }
        mutating func next() -> Step? {
            guard !pending.isEmpty else { return nil }
            let move = pending.removeFirst()
            deadline = move.deadline
            return move.step
        }
    }
    private var directions: Directions?
    private var pendingAction: Bool { active || handoff != nil }
    var generation = 0
    var listeningRequested = false {
        didSet { bar.startingMic(listeningRequested && !voice.listening) }
    }
    var waiting = false, allowed = false
    var history = PlannerHistory()
    private var missedClicks = MissedClicks()
    private var localMissedClicks = MissedClicks()
    private func clearContext() {
        history = PlannerHistory()
        failedLaunch = nil
        missedClicks = MissedClicks()
        localMissedClicks = MissedClicks()
        lastRemoteClick = nil
    }
    private var draft: Draft?
    private var pendingDrawing: DrawingRequest?
    private var preview: DrawingPreview?
    private enum SelectionReceipt {
        case gesture(TextSelection.Receipt, Sight)
        case shortcut(Draft.Selection?)
    }
    private var selectionReceipt: SelectionReceipt?
    private var selectedTarget: KeyboardTarget? {
        didSet { selectionReceipt = nil }
    }
    private var lastRemoteClick: ClickObservation?
    var windowID: CGWindowID?
    var onVoiceShortcutChange: (Bool) -> Void = { _ in }
    private let diagnostics = DebugLog()
    let audit: TestAudit
    var debugEnabled = false
    var tracing = false
    var acousticTest = false
    #if TAKEOFF_TESTING
    var snapshotReplay: SnapshotReplay?
    private func blockReplay() {
        snapshotReplay?.failed = true
        stop("scope")
        log("replay_blocked")
    }
    #endif
    var heardSound = false
    var cloud = false {
        didSet {
            // Never promote a local-only instruction history to a cloud session.
            if cloud != oldValue {
                bar.modelEnabled = cloud
                if !cloud { shareSequence = false }
                if active { invalidate() } else { cancelDrawing() }
                clearContext()
                draft = nil
                pointed = nil
                questions.cancel()
            }
        }
    }
    var shareSequence = false
    var providerFast = true
    var preferences = ""
    private var mutePending = false
    private(set) var usage = ModelUsage() {
        didSet {
            bar.usage = usage
            let paused = usage.checkpoint != nil && oldValue.checkpoint != usage.checkpoint
            if paused || (usage.exhausted && !oldValue.exhausted) {
                // The reservation gate closes immediately. If a concurrent
                // question triggered it mid-edit, keep spoken Stop available
                // until the current action task reaches a safe boundary.
                mutePending = listeningRequested || voice.listening || handoff != nil
                muteAtUsageBoundary()
            }
        }
    }
    private func muteAtUsageBoundary() {
        guard mutePending, !active else { return }
        mutePending = false
        handoff = nil
        muteVoice()
        bar.mutedForUsage()
    }
    var total: Double { usage.reported }
    var requests: Int { usage.requests }
    private func recordReceipt(_ cost: Double) {
        usage.receive(cost)
        log("cost", ["usd": cost])
    }
    var runStart = clockMS()
    typealias Indication = (pid: pid_t, control: AX.PointerTarget, mark: UUID)
    private var pointed: Indication?
    private func verifyIndication(_ expected: Indication?) throws {
        guard let expected else { return }
        guard expected.pid == drive.activePID, pointed?.mark == expected.mark,
              overlay.visibleCue == expected.mark else {
            throw Problem("The highlight changed. Name the control or point to it again.")
        }
    }
    var lastEscape: Double = -.infinity
    var active: Bool { task != nil }
    var record: ((String, [String: Any]) -> Void)?
    func log(_ event: String, _ values: [String: Any] = [:]) {
        if audit.recording {
            audit.record(event, values, revision: generation, display: selectedScreen.takeoffID,
                         target: drive.activePID, front: NSWorkspace.shared.frontmostApplication)
        }
        if debugEnabled { diagnostics.write(event, values) }
        if let record {
            record(event, values)
            return
        }
        guard tracing else { return }
        var row = values
        if acousticTest { row.removeValue(forKey: "value") }
        row["event"] = event
        row["ms"] = Int(clockMS() - runStart)
        row["uptime_ms"] = clockMS()
        row["revision"] = generation
        if let d = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) {
            FileHandle.standardOutput.write(d + Data([10]))
        }
    }
    init(audit: TestAudit? = nil) {
        self.audit = audit ?? TestAudit()
        self.audit.changed = { [weak self] active, message in
            guard let self else { return }
            if active {
                self.clearContext()
                self.draft = nil
                self.pointed = nil
            }
            self.bar.testActive = active
            if self.bar.panel.isVisible { self.overlay.reply(message) }
        }
        bar.onTest = { [weak self] in self?.toggleTest() }
        bar.onFlag = { [weak self] in self?.markProblem("", source: "menu") }
        bar.onReveal = { [weak self] in
            guard let self else { return }
            guard let file = self.audit.latest else { self.overlay.reply("No test sessions yet."); return }
            NSWorkspace.shared.activateFileViewerSelecting([file])
        }
        bar.onContinueUsage = { [weak self] shown in
            guard let self, self.cloud, !self.pendingAction, !self.waiting, !self.questions.finishing,
                  !self.listeningRequested, !self.voice.listening,
                  self.usage.confirm(shown) else { return }
            // No queue to drain. A new request has to re-read its target.
            if self.bar.resolve.isHidden {
                self.bar.ready(self.usage.checkpoint == nil ? "Ready for a new instruction" : "Review the other limit in •••")
            }
        }
        bar.onSubmit = { [weak self] input, finish in
            guard let self else { finish(); return }
            self.submit(input, finishEditing: finish)
        }
        bar.onMic = { [weak self] in self?.toggleVoice() }
        bar.onStop = { [weak self] in self?.stop("button") }
        bar.onClose = { [weak self] in self?.hide() }
        bar.onApprove = { [weak self] in self?.allowed = true }
        bar.onDragStart = { [weak self] in
            guard let self, self.pendingAction, self.appOptions == 0 else { return }
            self.log("takeover", ["source": "bar_drag"])
            self.invalidate()
            self.voice.discardCurrentSpeech()
            self.spoken = Utterance()
            self.bar.ready("You have control")
            self.bar.feedback(.stopped)
        }
        bar.onMove = { [weak self] in
            guard let self else { return }
            self.overlay.anchor(to: self.bar.panel.frame)
            if let item = self.preview?.drawing {
                if let layout = self.drawingLayout(item) { self.preview?.place(layout) }
                else { self.cancelDrawing() }
            }
        }
        bar.onWindows = { [weak self] in self?.submit("Choose window") }
        bar.onScreen = { [weak self] screen in
            guard let self, screen.takeoffID != self.selectedScreen.takeoffID else { return }
            guard self.windowID == nil, self.drive.protectedPID == nil else {
                self.bar.show(self.selectedScreen)
                return
            }
            self.invalidate()
            self.voice.discardCurrentSpeech()
            self.spoken = Utterance()
            self.bar.feedback(nil)
            self.selectScreen(screen)
        }
        drive.onPointer = { [weak self] p, t in self?.overlay.pointer(p, tap: t) }
        drive.log = { [weak self] event, info in self?.log(event, info) }
        drive.possibleStop = { [weak self] in
            guard let self else { return false }
            return self.voice.blocksInput(duringDirections: self.directions != nil)
        }
        voice.hasActiveWork = { [weak self] in self?.pendingAction == true }
        voice.permitsParallelSpeech = TaskQuestion.permitsParallelSpeech
        voice.workControl = { text in
            guard !TaskQuestion.beginsSlashCommand(text) else { return nil }
            switch TaskQuestion(text, active: true) {
            case .stop: return .stop
            case .mute: return .mute
            default: return nil
            }
        }
        voice.onRapidOnset = { [weak self] in self?.bindDirection($0, packet: $1) }
        voice.onCorrection = { [weak self] in self?.correctSpokenTask($0) }
        voice.onPossibleStop = { [weak self] in
            guard let self else { return }
            self.drive.release()
            self.bindDirection(nil)
            if self.directions != nil {
                self.invalidate()
                self.bar.ready("Paused • Give the next direction")
            }
        }
        voice.onUnexpectedEnd = { [weak self] message in
            guard let self, self.pendingAction || self.sequence != nil || self.waiting
                || self.questions.finishing else { return }
            // Losing spoken Stop must also revoke pending approvals, gestures
            // and unfinished clauses. Deliberate mute leaves typed work alone.
            self.stop("voice_failure")
            self.bar.ready("Stopped • " + message, "PAUSED")
        }
        voice.onTranscript = { [weak self] text, final in
            guard let self else { return }
            // Voice discards old and mixed intervals before this callback.
            // The first fresh word may repeat the previous instruction.
            if self.resetOnFreshSpeech {
                self.resetOnFreshSpeech = false
                self.spoken = Utterance()
            }
            self.hear(text, final)
        }
        voice.onLevel = { [weak self] n in
            guard let self else { return }
            self.bar.level(n)
            if (self.acousticTest || self.debugEnabled || self.audit.recording) && n > 0.04 && !self.heardSound {
                self.heardSound = true
                self.log("mic_signal_detected")
            }
        }
        voice.onStatus = { [weak self] s in
            guard let self else { return }
            self.bar.listening(self.voice.listening)
            self.bar.startingMic(self.listeningRequested && !self.voice.listening)
            if !self.voice.listening && !s.hasPrefix("Installing") && !s.hasPrefix("Preparing") {
                self.listeningRequested = false
            }
            let phase = s.hasPrefix("Preparing") ? "preparing" : s.hasPrefix("Installing") ? "installing"
                : self.voice.listening ? "listening" : "ended"
            let title = s == "Listening" && self.voice.rapidCommands ? "Directions and pace • Say normal mode" : s
            if !self.active {
                self.bar.ready(title == "Listening" ? "Speak a command" : title, self.voice.listening ? "MIC ON" : "LOCAL")
            }
            self.log("voice_status", ["status": s, "phase": phase, "rapid": self.voice.rapidCommands])
        }
    }
    func toggleTest() {
        if audit.recording { audit.end(); return }
        guard !active else { overlay.reply("Finish the current task before starting a test."); return }
        if listeningRequested || voice.listening { toggleVoice() }
        let alert = NSAlert()
        alert.messageText = "Start a 30-minute test session?"
        alert.informativeText = """
            Save final speech transcripts, typed commands, replies, app identities, steps and errors on this Mac. Avoid secrets and private content. No audio or screenshots are saved. Visual assistance settings stay the same.

            Turn on the mic for voice tests. Say “test note” followed by what went wrong, or choose Mark a Problem. End the session from •••. Files remain until you delete them.
            """
        alert.addButton(withTitle: "Start Test Session")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        NSApp.activate()
        let response = alert.runModal()
        NSApp.deactivate()
        guard response == .alertFirstButtonReturn else { return }
        do {
            try audit.start()
            let permissions = PermissionState.current()
            log("environment", ["screen": permissions.desktop.screen, "accessibility": permissions.desktop.accessibility,
                                "input": permissions.desktop.input, "mic": permissions.microphone == .authorized,
                                "rapid": voice.rapidCommands, "cloud": cloud, "listening": voice.listening])
        } catch { overlay.reply("Couldn’t create a private test log.") }
    }

    private func markProblem(_ text: String, source: String) {
        guard audit.recording else { overlay.reply("Start a test session from ••• to save notes."); return }
        log("test_note", ["value": text, "source": source])
        if audit.recording { overlay.reply("Problem marked in the test log") }
    }

    private func idle(_ message: String, _ mode: String, stopped: Bool = false) {
        let access = DesktopAccess.current()
        if access.setupHint(frameAvailable: sight.latest != nil && sight.error == nil) != nil {
            bar.setup(access, stopped: stopped)
        } else if !stopped && cloud && Router.credential() == nil {
            bar.ready("Visual assistance needs an API key", "SETUP")
            bar.offer(.openRouter, title: "Set up key")
        } else {
            bar.ready(message, mode)
        }
    }
    private func selectScreen(_ screen: NSScreen, refresh: Bool = false) {
        let changed = refresh || screen.takeoffID != selectedScreen.takeoffID
        selectedScreen = screen
        if changed {
            if audit.recording { log("display_selected") }
            draft = nil
            pointed = nil
            selectedTarget = nil
            clearContext()
            cancelDrawing()
            overlay.clear()
            drive.resetPointer()
            overlay.attach(screen)
        }
        drive.displayBounds = NSScreen.screens.count > 1 ? screenRect(screen) : nil
        if bar.panel.isVisible {
            bar.show(screen)
            if changed { capture(warm: false) }
        }
    }

    func displaysChanged() {
        guard windowID == nil, drive.protectedPID == nil else { return }
        let next = DisplayGeometry.current()
        guard next != displays else { return }
        displays = next
        guard let screen = NSScreen.screens.first(where: { $0.takeoffID == selectedScreen.takeoffID })
                ?? NSScreen.screens.first else { hide(); return }
        if active || listeningRequested || questions.finishing { stop("display") }
        selectScreen(screen, refresh: true)
    }

    func capture(warm: Bool = true) {
        questions.cancel()
        setup?.cancel()
        setup = nil
        sight.stop()
        guard CGPreflightScreenCaptureAccess() else {
            bar.setup(.current(), stopped: false)
            return
        }
        #if TAKEOFF_TESTING
        if cloud && warm && snapshotReplay == nil { Router.warm() }
        #else
        if cloud && warm { Router.warm() }
        #endif
        let eye = Sight()
        sight = eye
        eye.onFailure = { [weak self, weak eye] in
            Task { @MainActor in
                guard let self, let eye, self.sight === eye, self.setup != nil else { return }
                self.captureFailed(eye)
            }
        }
        bar.ready("Starting screen capture…", "START")
        let display = selectedScreen.takeoffID
        let id = windowID
        setup = Task {
            do {
                try await eye.start(window: id, display: display)
                try Task.checkCancellation()
                _ = try await frame()
                try Task.checkCancellation()
                if !active && voice.listening {
                    bar.ready("Speak a command", "MIC ON")
                } else if !active && !listeningRequested {
                    captureReady()
                }
                log("capture_started")
            } catch {
                if !Task.isCancelled && sight === eye { captureFailed(eye, code: (error as NSError).code) }
            }
        }
    }
    private func captureReady() {
        idle(cloud ? "Ready • Screen shared with DeepSeek on request" : "Ready • On-device controls",
             cloud ? "VISION" : "LOCAL")
    }
    private func captureFailed(_ eye: Sight, code: Int? = nil) {
        setup?.cancel()
        setup = nil
        eye.stop()
        stop("capture")
        overlay.clear()
        pointed = nil
        log("capture_unavailable", code.map { ["code": $0, "phase": "start"] } ?? ["phase": "stream"])
    }
    func appear() {
        if windowID == nil && drive.protectedPID == nil {
            drive.displayBounds = NSScreen.screens.count > 1 ? screenRect(selectedScreen) : nil
        }
        bar.show(selectedScreen)
        onVoiceShortcutChange(voiceShortcutAvailable)
        if setup == nil {
            capture()
        } else if bar.canRefreshDesktopSetup && !pendingAction && !listeningRequested && !voice.listening {
            // Access can change outside FRIDAY while capture continues.
            // Refresh only the old permission notice, without restarting the stream.
            if sight.latest?.fresh(since: -.infinity, at: clockMS()) == true {
                captureReady()
            } else {
                bar.setup(.current(), stopped: false)
            }
        }
    }
    func pauseForSettings() {
        stop("settings")
        suspendBar()
    }
    private func suspendBar() {
        bar.endTyping()
        bar.panel.orderOut(nil)
        onVoiceShortcutChange(false)
        setup?.cancel()
        setup = nil
        sight.stop()
    }
    func hide() {
        stop("hide")
        overlay.clear()
        suspendBar()
        log("hidden")
        audit.end("hidden")
    }
    func stop(_ reason: String) {
        let begin = clockMS()
        mutePending = false
        draft = nil
        invalidate()
        clearContext()
        listeningRequested = false
        speechStart?.cancel()
        spoken = Utterance()
        voice.stop()
        bar.listening(false)
        overlay.dismissReply()
        pointed = nil
        idle("Ready for your next instruction", "LOCAL", stopped: reason != "capture")
        bar.feedback(["button", "voice", "menu", "typed", "partial", "escape"].contains(reason) ? .stopped : nil)
        log("stopped", ["source": reason, "began_ms": begin,
                        "cancel_ms": clockMS() - begin, "listening": voice.listening])
    }
    func invalidate(forDrawing: DrawingRequest? = nil) {
        // Propagate cancellation to pending accessibility work before
        // closing panels or writing diagnostics. Keep the old revision
        // for the interruption record and balance any held gesture below.
        task?.cancel()
        drive.validatePlanCapture = nil
        bindDirection(nil)
        if draft?.inFlight == true { draft = nil }
        handoff = nil
        sequence = nil
        pendingDrawing = forDrawing
        if forDrawing != nil { preview?.busy = true } else { dismissDrawing() }
        lastRemoteClick = nil
        if active {
            history.end("interrupted; check current screen before continuing")
            log("interrupted")
        }
        selectedTarget = nil
        dismissApps()
        generation += 1
        bar.reviewedRequestsThrough = nil
        questions.cancel()
        task = nil
        drive.release()
        drive.resetPointer()
        overlay.hidePointer()
        allowed = false
        waiting = false
        bar.review(false)
    }
    func escape() {
        let now = clockMS()
        if appOptions > 0 || now - lastEscape <= 1000 {
            lastEscape = -.infinity
            stop("escape")
        } else {
            lastEscape = now
            log("escape_once")
        }
    }
    func takeover(_ source: String = "user") {
        bindDirection(nil)
        // Only events outside our panels reach takeover. A review must
        // not survive the user changing the target, even before approval.
        // Speech may already be in flight before an action is accepted.
        // Keep any consumed clause until the decoder verifies fresh audio.
        let working = pendingAction || sequence != nil
        if working || voice.listening {
            voice.discardCurrentSpeech()
            resetOnFreshSpeech = true
        }
        guard working else {
            if questions.finishing { questions.cancel() }
            return
        }
        drive.handoff()
        invalidate()
        bar.ready("You have control • Give another instruction")
        bar.feedback(.stopped)
        log("takeover", ["source": source])
    }
    private func muteVoice() {
        if directions != nil { invalidate() }
        speechStart?.cancel()
        voice.stop()
        if handoff?.tail == nil { handoff = nil }
        listeningRequested = false
        spoken = Utterance()
        bar.listening(false)
        log("muted")
    }
    func toggleVoice(file: URL? = nil) {
        #if TAKEOFF_TESTING
        if snapshotReplay != nil && file == nil && !listeningRequested && !voice.listening {
            blockReplay()
            return
        }
        #endif
        mutePending = false
        if listeningRequested || voice.listening {
            muteVoice()
            if !active { bar.ready("Microphone off • Type to steer") }
        } else {
            appear()
            heardSound = false
            log("voice_start", ["rapid": voice.rapidCommands])
            listeningRequested = true
            spoken = Utterance()
            bar.feedback(nil)
            if !active { bar.ready("Starting on-device speech…", "START") }
            speechStart = Task {
                do { try await voice.start(file: file) } catch {
                    if !Task.isCancelled {
                        listeningRequested = false
                        failure(error)
                        if file == nil && PermissionState.current().status(.microphone) == .denied {
                            bar.offer(.microphone, title: "Microphone")
                        }
                    }
                }
            }
        }
    }
    func hear(_ s: String, _ final: Bool) {
        if acousticTest {
            if Local.stop(s) {
                stop("voice")
                return
            }
            guard final, ["go faster", "slow down", "faster", "slower", "speed up"].contains(s.canonical) else {
                return
            }
            submit(s, source: "voice")
            return
        }
        log("transcript", ["value": tracing || (audit.recording && final) ? s : "", "final": final])
        if Local.mute(s, final: final) {
            if listeningRequested || voice.listening { toggleVoice() }
            return
        }
        if let action = MacControl.interruption(s, working: pendingAction || questions.finishing,
                                                final: final, interruptionOnly: voice.interruptionOnly) {
            switch action {
            case .stop:
                stop("voice")
                if TestAudit.Intent.parse(s) == .stopExperiment { audit.end() }
            case .pausePlayer:
                spoken = Utterance()
                submit(s, source: "voice")
            case .ignore: break
            }
            return
        }
        if final, !spoken.prefix.isEmpty {
            let first = spoken.prefix
            let tail = spoken.accept(s, final: true, stable: false)
            // A complete control in a parallel question must take effect
            // before an early action finishes or discards its continuation.
            let next = tail ?? s
            let question = TaskQuestion(next, active: pendingAction || questions.finishing)
            if Local.stop(next) || Local.mute(next) || question == .stop || question == .mute {
                submit(next, source: "voice")
                return
            }
            guard handoff != nil else { return }
            guard let tail else {
                handoff = nil
                if s.canonical != first {
                    invalidate()
                    failure(Problem("The first instruction changed. Check the result before continuing."))
                }
                return
            }
            handoff?.tail = tail
            followSpeech()
            return
        }
        let direction = Local.directions.contains(s.canonical)
        if let command = spoken.accept(s, final: final, stable: direction && voice.rapidCommands) {
            if !final, !spoken.prefix.isEmpty, !DesktopAccess.current().control {
                // Leave the full sentence for finalization on read-only setups.
                spoken = Utterance()
                return
            }
            submit(command, source: final ? "voice" : "partial")
        } else if !final && !active {
            bar.ready(s, "HEARING")
        }
    }
    private func followSpeech() {
        guard let target = handoff?.target, let tail = handoff?.tail else { return }
        handoff = nil
        submit(tail, source: "voice", following: target)
    }
    // Stop must cancel the current action before focus changes, layout and
    // any reentrant AppKit callbacks. Other commands still run after dismissal.
    private static func confirmed(_ text: String, working: Bool, stop: () -> Void,
                                  finishEditing: () -> Void) -> TaskQuestion? {
        defer { finishEditing() }
        // Direct controls do not need to parse a screen question first.
        // Mute still wins for “stop listening”. Questions can carry either
        // control, and Stop must run before the field is dismissed.
        if Local.mute(text) { return .mute }
        let question: TaskQuestion? = MacControl.interruption(text, working: working) == .stop
            ? .stop : TaskQuestion(text, active: working)
        if question == .stop { stop() }
        return question
    }
    private func correctSpokenTask(_ text: String) {
        guard let origin = onsetFocus, let proof = origin.correction, proof.revision == generation,
              .now < proof.expires, pendingAction, voice.listening else { return }
        bindDirection(nil)
        Task { [weak self] in
            guard let self, generation == proof.revision, pendingAction else { return }
            let focused = drive.activePID == origin.pid ? try? await drive.focus(matching: origin.target) : nil
            guard generation == proof.revision, pendingAction, voice.listening, !voice.possibleStop else { return }
            guard focused != nil, drive.frontPID == origin.pid, .now < proof.expires else {
                invalidate()
                bar.ready("Focus changed • Check the result before repeating the correction")
                return
            }
            submit(text, source: "voice", correctionOrigin: origin.target)
        }
    }

    func submit(_ s: String, source: String = "typed", direct: [Step]? = nil,
                correctionOrigin: KeyboardTarget? = nil,
                following: ControlFocus? = nil, finishEditing: () -> Void = {}) {
        var text = s.trim
        guard !text.isEmpty else { return }
        // An interrupt must win even when its final words are a QA cue.
        // A dispatched question can outlive its action.
        let submitted = generation
        let question = Self.confirmed(text, working: pendingAction || questions.finishing,
                                      stop: { stop(source) }, finishEditing: finishEditing)
        if question == .stop {
            if TestAudit.Intent.parse(text, recording: audit.recording) == .stopExperiment { audit.end() }
            return
        }
        // Dismissing the field can re-enter AppKit. Respect a Stop, takeover
        // or replacement that arrived while this submission was unwinding.
        guard generation == submitted else { return }
        if question == .mute {
            if listeningRequested || voice.listening { toggleVoice() }
            return
        }
        #if TAKEOFF_TESTING
        if let replay = snapshotReplay,
           direct != nil || following != nil || !replay.permits(text, source: source, active: active) {
            blockReplay()
            return
        }
        #endif
        // A file chooser must never become an automation target. Stop and
        // mute above remain immediate. Keep progress answers local.
        if trimming {
            if question == .status, let progress { questions.reportProgress(progress.summary(at: clockMS())) }
            return
        }
        if TrimCommand.claims(text) {
            guard (source == "typed" || (source == "voice" && !text.hasPrefix("/"))),
                  direct == nil, following == nil else { return }
            trimMovie(s)
            return
        }
        if question == nil, ArrowLoop.claims(text) {
            guard source == "typed" || source == "voice", direct == nil, following == nil else { return }
            steer(s, source: source)
            return
        }
        if case .window(let prompt)? = question {
            guard source == "typed", direct == nil, following == nil else { return }
            askWindow(prompt)
            return
        }
        if let intent = TestAudit.Intent.parse(text, recording: audit.recording) {
            guard source != "partial" else { return }
            switch intent {
            case .note(let note): markProblem(note, source: source)
            case .feedback(let note):
                if pendingAction { invalidate() }
                bar.ready("Paused • Give a new instruction")
                if audit.recording { markProblem(note, source: source) }
                else { overlay.reply("Paused. Tell me which control you meant.") }
            case .status:
                overlay.reply(audit.recording ? "This test session is being logged on this Mac." : "Test logging is off.")
            case .end: audit.end()
            case .stopExperiment:
                stop(source)
                audit.end()
            }
            return
        }
        if audit.recording { log("input", ["value": text, "source": source]) }
        if preview?.saving == true {
            bar.ready("Finish or cancel Save first")
            return
        }
        let workArea = direct == nil && WorkArea.claims(text)
        if direct == nil, !workArea, let question {
            if progress?.standaloneWindow == true {
                if question == .status { bar.ready("One window • Read only") }
            } else if source != "partial" { answerWhileWorking(question) }
            return
        }
        // A change of pace neither replaces work nor responds to a choice.
        if direct == nil, let steering = Local.steering(text, active: pendingAction) {
            switch steering {
            case .proceed:
                log("continue")
            case .pace(let pace):
                if source == "typed" { voice.noteTypedPace() }
                drive.pace = pace
                if !waiting && appOptions == 0 { bar.ready("Action speed • " + pace.label) }
                log("speed", ["pace": pace.label])
            }
            return
        }
        if appOptions > 0 {
            if let number = AppResolver.number(text) {
                if (1...appOptions).contains(number), source != "partial" {
                    appAnswer = number - 1
                    if source == "typed" {
                        voice.discardCurrentSpeech()
                        spoken = Utterance()
                    }
                } else {
                    bar.ready("Choose a number from 1 to \(appOptions).", "CHOOSE")
                }
                return
            }
            if let appRequest, let correction = text.groups(#"^(?:actually|instead)[, ]+(.+)$"#),
                Local.commands(text) == nil
            {
                if Local.stop(correction[1]) { stop(source); return }
                text = (appRequest.op == "switch" ? "Switch to " : "Open ") + correction[1]
            }
            invalidate()
        }
        if ["normal mode", "exit directions mode", "exit game mode"].contains(text.canonical) {
            if directions != nil { invalidate() }
            voice.rapidCommands = false
            log("voice_mode", ["rapid": false])
            bar.ready("Regular voice commands")
            return
        }
        if ["direction mode", "directions mode", "game mode"].contains(text.canonical) {
            voice.rapidCommands = true
            log("voice_mode", ["rapid": true])
            bar.ready("Try left, right, up, down or go faster")
            return
        }
        let rapidVoice = voice.rapidCommands && source == "voice" && direct == nil && following == nil
        let moves = !rapidVoice ? [] : Local.directions.contains(text.canonical)
            ? [Step("key", text.canonical)] : Local.rapidList(text) ?? []
        let rapid = !moves.isEmpty
        let received = rapid ? clockMS() : nil
        let origin = rapid ? onsetFocus : nil
        if rapid {
            bindDirection(nil)
            guard let origin, .now < origin.expires, origin.pid == (drive.protectedPID ?? drive.frontPID),
                  directions.map({ $0.focus.pid == origin.pid && $0.focus.target.permits(origin.target) }) != false else {
                // No receiver is safe, but a confirmed correction must
                // still revoke any pending input from the previous plan.
                let checkResult = interruptForSteering(unbound: true)
                bar.ready(checkResult ? "Work stopped • Check the result, then repeat the direction request"
                                      : "Check window focus and repeat the direction")
                return
            }
        }
        if let received, directions != nil {
            guard directions?.append(moves, at: received, pace: drive.pace) == true else {
                invalidate()
                bar.ready("Too many directions • Check the result")
                return
            }
            log("direction_added")
            return
        }
        let drawing = direct == nil ? DrawingRequest(text, updating: pendingDrawing) : nil
        if direct == nil, drawing == nil, DrawingRequest.claims(text) {
            if source != "partial" { bar.ready("Use /draw or /refine followed by a space and a description.") }
            return
        }
        let strokes = direct == nil && drawing == nil ? StrokeRequest(text) : nil
        let revision = direct == nil && drawing == nil ? DraftRevision(text) : nil
        let selection = direct == nil && drawing == nil && SelectionRoute.claims(text)
        // Run only after all explicit tools had a chance to claim the
        // command and before adding this instruction to planner history.
        if direct == nil, drawing == nil, strokes == nil, revision == nil, !selection, !workArea,
           TaskQuestion.beginsSlashCommand(text) {
            if source != "partial" { bar.ready("Check the slash command and add a space before the request") }
            return
        }
        if source == "partial" && (revision != nil || selection || workArea) {
            spoken = Utterance()
            return
        }
        // A sequence of appearance changes should not replace the running
        // action, drop the answer being styled or consume a mixed request.
        if direct == nil, revision == nil, drawing == nil, strokes == nil, !workArea,
           let immediate = Local.commands(text), !immediate.isEmpty, immediate.allSatisfy(\.overlayControl) {
            for item in immediate {
                if item.op == "clear" {
                    // Detach the readout from the next or in-flight arrow
                    // decision without interrupting the approved movement.
                    progress?.arrowQuestion = nil
                    questions.cancel()
                    cancelDrawing()
                    overlay.clear()
                    pointed = nil
                } else if item.op == "resize" {
                    overlay.resize(item.arg)
                } else {
                    overlay.style(item.arg)
                }
                log(item.op, ["marks": overlay.count])
            }
            if !active { bar.feedback(.done) }
            return
        }
        if source == "typed" {
            voice.discardCurrentSpeech()
            spoken = Utterance()
        }
        let secondReading = source == "voice" ? voice.alternative : nil
        let display = revision == nil && direct == nil && drawing == nil && strokes == nil ? DisplayRequest.parse(text) : nil
        let system = revision == nil && direct == nil && drawing == nil && strokes == nil && display == nil ? MacNavigation.parse(text) : nil
        let control = revision == nil && direct == nil && drawing == nil && strokes == nil && system == nil && display == nil ? MacControl.parse(text) : nil
        if (drawing != nil || strokes != nil || display != nil || system != nil || control != nil) && source == "partial" {
            // An ignored prefix has consumed no action. Reparse the whole final.
            spoken = Utterance()
            return
        }
        var corrected: Step?
        if let prior = failedLaunch, prior.pid == drive.frontPID, clockMS() - prior.time < 20_000,
           source != "partial", direct == nil, drawing == nil, strokes == nil,
           let name = text.groups(#"^(?:it['’]s called|the app is called|i meant) ([\p{L}\d -]{1,50})[.!?]*$"#)?[1] {
            corrected = Step("open", name.trim)
        }
        failedLaunch = nil
        let anotherRequest = drawing != nil || strokes != nil || revision != nil ||
            control != nil || system != nil || display != nil
        if ((strokes != nil || revision != nil || selection || workArea) && following != nil)
            || (selection && (anotherRequest || lastRemoteClick?.targetChanged == false)) {
            invalidate()
            failure(Problem("Ask for this change in a separate instruction."))
            return
        }
        if let following, Local.commands(text) == nil,
            !Guidance.readOnly(text) || following.clicked?.permits(following.focus) == false
        {
            invalidate()
            failure(Problem("Check the result, then give the next instruction."))
            return
        }
        let previous = active && following == nil
        // A second correction can arrive before the first one reaches its
        // review. Carry only the write receipt, never the interrupted approval.
        let formatting: ListChange?
        if let draft, draft.localFormatting, !anotherRequest, !selection,
           direct == nil, corrected == nil, Local.commands(text) == nil {
            formatting = ListChange.parse(text, original: draft.original)
        } else {
            formatting = nil
        }
        let interruptedDraft = previous && draft?.inFlight == true
            && (revision != nil || formatting != nil) ? draft : nil
        let early = source == "partial" && !spoken.prefix.isEmpty
        overlay.dismissReply()
        invalidate(forDrawing: drawing)
        if let received, let origin {
            var queue = Directions(at: received, focus: origin)
            guard queue.append(Array(moves.dropFirst()), at: received, pace: drive.pace) else {
                bar.ready("Too many directions at this speed • Try a shorter list")
                return
            }
            directions = queue
        }
        let token = generation
        if drawing == nil {
            if following == nil {
                drive.activePID = drive.protectedPID ?? drive.frontPID
                drive.pausedUntil = 0
                if let interruptedDraft, interruptedDraft.pid == drive.activePID {
                    draft = interruptedDraft
                }
            }
            if early { handoff = (nil, nil) }
            if revision != nil { progress = TaskProgress(phase: "Revising draft", textOnly: true) }
            else if display == nil {
                progress = TaskProgress(localOnly: Local.restrictSharing(text), imageRestricted: Guidance.oneImage(text))
            }
        } else {
            progress = TaskProgress(phase: drawing?.refining == true ? "Updating drawing" : "Preparing drawing",
                                    textOnly: true)
        }
        issuedInput = false
        bar.action(display == nil ? "Working" : "Switching")
        log(
            "accepted",
            [
                "source": source, "steering": previous, "listening": voice.listening,
                "value": (tracing || audit.recording) && drawing == nil && strokes == nil && revision == nil && !selection ? text : "",
            ])
        let old = history.context(for: text)
        if display == nil && drawing == nil && strokes == nil && revision == nil && !selection && system == nil && control == nil {
            history.begin(text, app: drive.appName)
        }
        task = Task {
            var completed = false
            defer {
                if token == generation {
                    // Only a verified, complete draft can outlive its task.
                    if draft?.inFlight == true { draft = nil }
                    if selectionReceipt != nil { selectedTarget = nil }
                    sequence = nil
                    pendingDrawing = nil
                    preview?.busy = false
                    if completed { questions.completedAction() } else { questions.cancel() }
                    task = nil
                    drive.release()
                    if early { followSpeech() }
                }
            }
            do {
                try Task.checkCancellation()
                if let correctionOrigin {
                    _ = try await drive.focus(matching: correctionOrigin)
                    selectedTarget = correctionOrigin
                }
                if let following {
                    _ = try await drive.focus(matching: following.focus)
                    try Task.checkCancellation()
                    sequence = following
                }
                if workArea {
                    guard (source == "typed" || source == "voice" && !text.hasPrefix("/")),
                          let area = try WorkArea(text), !history.viewConversation else {
                        throw Problem("Start a separate instruction for the selected area.")
                    }
                    if let secondReading, WorkArea.claims(secondReading) {
                        let alternative = try? WorkArea(secondReading)
                        guard alternative?.label == area.label else {
                            throw Problem("I heard two different areas. Please type the request.")
                        }
                    }
                    progress = TaskProgress(workArea: area.label, readOnlyPlan: area.readOnly)
                    do { try await planInArea(area) }
                    catch is CancellationError {
                        try Task.checkCancellation()
                        throw Problem("Could not verify the selected window. Bring it fully into view and try again.")
                    }
                    completed = true
                    bar.ready("Check the result in the selected area")
                    bar.feedback(.done)
                    log("finished", ["area": true, "listening": voice.listening])
                    return
                }
                if let revision {
                    try await proposeRevision(revision, of: draft)
                    try Task.checkCancellation()
                    bar.ready("Draft checked")
                    bar.feedback(.done)
                    log("finished", ["revision_checked": true, "listening": voice.listening])
                    return
                }
                if let strokes {
                    guard !Guidance.readOnly(text) else { throw Problem("Ask explicitly to draw on this canvas.") }
                    try await paint(strokes)
                    try Task.checkCancellation()
                    log("finished", ["listening": voice.listening])
                    completed = true
                    bar.ready("Strokes visible. Check the drawing.")
                    bar.feedback(.done)
                    return
                }
                if let drawing {
                    try await previewDrawing(drawing)
                    bar.ready(cloud ? "Export the drawing or type /refine" : "Shift-drag to draw, then save or copy", "DRAWING")
                    bar.feedback(.done)
                    log("finished", ["drawing": true, "listening": voice.listening])
                    return
                }
                try Task.checkCancellation()
                if let control {
                    guard windowID == nil, drive.protectedPID == nil else { throw Problem("Stay in the selected window.") }
                    if let secondReading, let other = MacControl.parse(secondReading), other != control {
                        throw Problem("Check the requested control and type it to confirm.")
                    }
                    bar.action("Checking")
                    log("action", ["op": control.op, "remote": false])
                    let message = try await control.run(drive)
                    try Task.checkCancellation()
                    log("applied", ["op": control.op])
                    log("verified", ["op": control.op])
                    overlay.reply(message)
                    if audit.recording { log("reply", ["value": message]) }
                } else if let system {
                    guard windowID == nil, drive.protectedPID == nil else { throw Problem("Stay in the selected window.") }
                    if let secondReading, let other = MacNavigation.parse(secondReading), other != system {
                        throw Problem("Check the request and type it to confirm.")
                    }
                    bar.action(system == .controlCentre ? "Control Centre" : "Spotlight")
                    log("action", ["op": system.op, "remote": false])
                    let pid = try await system.show(from: drive.activePID, beforeInput: drive.checkInputDispatch)
                    try Task.checkCancellation()
                    drive.activePID = pid
                    log("applied", ["op": system.op])
                    log("verified", ["op": system.op])
                } else if let display {
                    if let secondReading, let other = DisplayRequest.parse(secondReading), other != display {
                        throw Problem("Check the display number in the menu.")
                    }
                    try await navigate(display)
                }
                var local: [Step]? = []
                if selection {
                    guard let goal = try SelectionRoute.request(text), sequence == nil, !history.viewConversation else {
                        throw Problem("Start a new instruction after checking the selection.")
                    }
                    guard cloud else {
                        throw Problem("Choose Connect FRIDAY in Settings → OpenRouter to plan arrow keys.", setup: .openRouter)
                    }
                    history.begin("Move selection", app: drive.appName)
                    try await moveSelection(goal)
                } else if let first = moves.first {
                    local = [first]
                } else if display == nil && system == nil && control == nil {
                    local = try direct ?? corrected.map { [$0] } ?? Local.checkedCommands(text)
                }
                if local == nil, let question = Guidance.question(text), let f = sight.latest {
                    let pid = drive.activePID
                    let name = await Task.detached(priority: .userInitiated) { () -> String? in
                        let buttons = AX.labels(pid, rect: f.rect).filter { $0.titledButton }
                        guard let name = Guidance.label(for: question, candidates: buttons.map({ $0.name })),
                            let hit = buttons.first(where: { $0.name == name }),
                            AX.at(hit.center).0 == pid, f.displays(hit)
                        else { return nil }
                        return name
                    }.value
                    try Task.checkCancellation()
                    if let name, pid == drive.frontPID, let now = sight.latest, !now.changed(from: f) {
                        log("local_guidance", ["frame": f.number])
                        local = [Step("indicate", name), Step("say", "Look for “" + name + "”.")]
                    }
                }
                if local == nil, let formatting {
                    guard let draft, draft.pid == drive.activePID else {
                        throw Problem("Return to the original draft before changing the list.")
                    }
                    try await revise(draft, replacement: formatting.text, preserving: formatting.header)
                    local = []
                }
                if let local {
                    if local.contains(where: { $0.op == "stop" }) { stop(source); return }
                    if local.contains(where: { $0.writes }), Guidance.readOnly(text) {
                        throw Problem("Guidance mode prevents changes. Ask explicitly to act.")
                    }
                    // A same-process window or field change must not redirect a
                    // later arrow. Drive rechecks this identity before each press.
                    var arrowTarget: KeyboardTarget?
                    var verifyGuidedArrow: Drive.SelectionCheck?
                    let allowGuidance = !early && !rapid && following == nil && direct == nil
                        && (source == "typed" || source == "voice")
                    if try KeyStroke.arrowSequence(local, allowGuidance: allowGuidance) || rapid, sequence == nil {
                        let initial = try await drive.focus(matching: origin?.target ?? selectedTarget)
                        try Task.checkCancellation()
                        guard initial.window != nil else { throw Problem("No stable target window.") }
                        arrowTarget = initial
                        if allowGuidance, local.contains(where: { $0.op == "show" || $0.op == "indicate" }) {
                            let pid = drive.activePID
                            let page = await Task.detached { WebDocument.read(initial, pid: pid) }.value
                            try Task.checkCancellation()
                            guard initial.field != nil, initial.document.identified || page != nil else {
                                throw Problem("Focus a control in an identifiable document before combining arrows and highlights.")
                            }
                            verifyGuidedArrow = { [self] in
                                let focus = try await drive.focus(matching: initial)
                                if let page {
                                    let current = await Task.detached { WebDocument.read(focus, pid: pid) }.value
                                    guard current == page else {
                                        throw Problem("The focused document changed. Stopped before sending more input.")
                                    }
                                    _ = try await drive.focus(matching: initial)
                                }
                            }
                            try await verifyGuidedArrow?()
                        }
                    }
                    let standalone = local.count == 1 && direct == nil && following == nil && !rapid
                        && (source == "typed" || source == "voice")
                    var original = local.makeIterator()
                    var index = 0
                    while let requested = original.next() ?? (rapid && token == generation ? directions?.next() : nil) {
                        defer { index += 1 }
                        try Task.checkCancellation()
                        var a = requested
                        var reference: Indication?
                        if a.op == "hit", a.arg.canonical == "it" {
                            guard let pointed else {
                                throw Problem("Name the control or point to it again.")
                            }
                            try verifyIndication(pointed)
                            reference = pointed
                            a = Step("hit", pointed.control.label)
                        }
                        // A full final can arrive without a partial. Give both
                        // paths the same proof requirement for later key events.
                        if sequence == nil, early || (verifyGuidedArrow == nil && ["hit", "show", "indicate"].contains(a.op)
                            && local.dropFirst(index + 1).contains(where: { $0.keyboard }))
                        {
                            let initial = try await drive.focus()
                            try Task.checkCancellation()
                            guard initial.window != nil else { throw Problem("No stable target window.") }
                            sequence = ControlFocus(focus: initial)
                        }
                        if let sequence, a.keyboard {
                            guard let receiver = sequence.receiver, let field = receiver.field else {
                                throw Problem("The requested control isn’t focused. Check it before typing.")
                            }
                            if a.op == "type" {
                                let editable = await Task.detached { AX.acceptsText(field) }.value
                                try Task.checkCancellation()
                                guard editable else { throw Problem("Focus an editable field before typing.") }
                            }
                            if selectionReceipt != nil {
                                guard selectedTarget?.permits(receiver) == true else {
                                    throw Problem("Focus changed after selection. No further keys sent.")
                                }
                            } else {
                                selectedTarget = receiver
                            }
                        }
                        let alternate = local.count == 1 ? AppResolver.alternative(for: a, transcript: secondReading) : nil
                        do {
                            let selectForEdit = a.op == "key" && KeyStroke.selectsAll(a.arg)
                                && local.dropFirst(index + 1).first(where: { $0.writes })?.op == "type"
                            try await execute(a, goal: text, remote: false, alternative: alternate,
                                              reference: reference, selectForEdit: selectForEdit, arrowTarget: arrowTarget,
                                              verifyGuidedArrow: verifyGuidedArrow, standalone: standalone)
                        } catch let p as Problem
                            where cloud && source != "partial" && sequence == nil && reference == nil && arrowTarget == nil
                            && !local.contains(where: { $0.navigates }) && p.why.hasPrefix("Couldn’t find")
                        {
                            try await plan(goal: text, prior: old, correctionOrigin: correctionOrigin)
                            break
                        }
                        try Task.checkCancellation()
                        if a.op == "hit", let bound = sequence {
                            let current = try await drive.focus()
                            try Task.checkCancellation()
                            guard bound.permits(current) else {
                                throw Problem("Focus changed. Check the field before continuing.")
                            }
                            sequence?.focus = current
                        } else if !a.keyboard && (a.writes || ["show", "indicate"].contains(a.op)) {
                            sequence?.clicked = nil
                            sequence?.namedField = nil
                        }
                    }
                } else {
                    try await plan(goal: text, prior: old, correctionOrigin: correctionOrigin)
                }
                try Task.checkCancellation()
                if token == generation {
                    if early { handoff?.target = sequence }
                    let replyOnly = local == nil && !issuedInput
                    history.end(replyOnly ? "answered only; no input sent" : "ended")
                    log("finished", ["marks": overlay.count, "listening": voice.listening, "reply_only": replyOnly])
                    if early && handoff?.tail != nil { return }
                    completed = true
                    let editorFocused = progress?.namedEditorFocused == true
                    let visibleClick = progress?.localClickObserved == true
                    idle(
                        editorFocused ? "Named field has focus." :
                            visibleClick ? "The area changed after the click. Check the result." :
                            voice.listening ? "Listening • Tell me what’s next" : "Ready for your next instruction",
                        voice.listening ? "MIC ON" : "READY")
                    bar.feedback(replyOnly || visibleClick ? nil : .done)
                }
            } catch {
                if token == generation && !Task.isCancelled {
                    handoff = nil
                    // Never put arbitrary error text (which can include private data) in the prompt.
                    let refused = (error as? Problem)?.why.contains("No click sent") == true
                    history.end(refused ? "failed; control changed or unavailable, no click sent" : "failed; result unverified")
                    failure(error)
                }
            }
        }
    }
    // A possible Stop can arrive during a slow focus check. If the decoder
    // withdraws it, verify the target again before allowing any dispatch.
    private func beforeDispatch<T>(_ validate: @MainActor () async throws -> T) async throws -> T {
        for _ in 0..<2 {
            try await drive.waitForStopDecision()
            try Task.checkCancellation()
            let result = try await validate()
            try Task.checkCancellation()
            if !drive.possibleStop() { return result }
        }
        throw Problem("Paused for a possible Stop. No request sent.")
    }

    // Check at dispatch, after all asynchronous preparation. Concurrent work
    // counts against the same per-session ceiling.
    private func reserveRequest(approvedThrough: Int? = nil) throws {
        try Task.checkCancellation()
        // A model request cannot be recalled after dispatch. Do not send
        // data or spend an attempt during a spoken Stop revision.
        guard !drive.possibleStop() else { throw Problem("Paused for a possible Stop. No request sent.") }
        #if TAKEOFF_TESTING
        if let replay = snapshotReplay {
            guard replay.authorized, !replay.failed, requests == 0 else {
                blockReplay()
                throw Problem("Blocked request outside replay scope.")
            }
            replay.authorized = false
        }
        #endif
        guard cloud else {
            throw Problem("Choose Connect FRIDAY in Settings → OpenRouter.", setup: .openRouter)
        }
        try usage.reserve(approvedThrough: approvedThrough)
    }

    /// One request owns one proposal and one review. The approval lives
    /// only in this task. Never send this batch through the desktop planner.
    private func paint(_ request: StrokeRequest) async throws {
        let local = try request.offline()
        let token = generation, eye = sight, pid = drive.activePID, scope = drive.protectedRect
        let selectedID = windowID, protectedID = drive.protectedWindow
        let remote = local == nil
        if remote && !cloud {
            throw Problem("Use /stroke with coordinates or choose Connect FRIDAY in Settings → OpenRouter to plan a drawing.", setup: .openRouter)
        }
        if remote { try usage.checkRequest() }
        let focus = try await drive.focus()
        guard let window = focus.window, let bounds = AX.frame(window), bounds.origin == .zero,
              scope?.contains(bounds) != false, let app = NSRunningApplication(processIdentifier: pid)
        else { throw Problem("Use an unobstructed drawing window at the top left of the main display.") }
        func current() throws {
            try context()
            guard CGPreflightScreenCaptureAccess() else { throw Problem("Drawing capture stopped.") }
        }
        func context() throws {
            try Task.checkCancellation()
            guard token == generation, !app.isTerminated, drive.activePID == pid, drive.frontPID == pid,
                  drive.protectedPID == nil || drive.protectedPID == pid, drive.protectedRect == scope,
                  windowID == selectedID, drive.protectedWindow == protectedID,
                  eye === sight, eye.error == nil, !remote || cloud,
                  !IsSecureEventInputEnabled() else { throw Problem("Drawing context changed. Stopped.") }
        }
        func snapshot() async throws -> (image: QuestionImage, frame: Frame) {
            try current()
            _ = try await drive.focus(matching: focus)
            guard AX.frame(window) == bounds else { throw Problem("The drawing window moved.") }
            let since = clockMS()
            repeat {
                try current()
                if let frame = eye.latest, frame.rect.contains(bounds),
                   QuestionImage.fresh(frame, since: since, at: clockMS()) {
                    let image = try await QuestionImage.read(frame, window: bounds, scope: scope)
                    try current()
                    return (image, frame)
                }
                try await delay(10)
            } while clockMS() - since < 800
            throw Problem("No fresh view of the drawing window.")
        }
        let initial = try await snapshot().image
        let batch: StrokeBatch
        if let local { batch = local }
        else {
            progress?.phase = "Planning strokes"
            bar.ready("Planning strokes", "DEEPSEEK")
            let jpeg = try await initial.jpeg()
            _ = try await beforeDispatch { try await drive.focus(matching: focus) }
            try current()
            try reserveRequest()
            log("model_request", ["images": 1, "bytes": jpeg.count])
            let updates = Router.stream(prompt: request.subject, images: [jpeg], fast: providerFast, mode: .strokes)
            batch = try await StrokeBatch.collect(updates) { cost in
                self.recordReceipt(cost)
            }
            guard try await snapshot().image == initial else { throw Problem("The drawing window changed during planning.") }
        }
        let lines = batch.points(in: bounds), first = lines[0].0
        let target = try await Task.detached(priority: .userInitiated) {
            let surface = try AX.pointerTarget(at: first, pid: pid)
            try surface.requireDrawingArea()
            for (a, b) in lines {
                for p in [a, CGPoint(x: (a.x+b.x)/2, y: (a.y+b.y)/2), b] {
                    guard surface.matches(try AX.pointerTarget(at: p, pid: pid)) else {
                        throw Problem("Keep all the strokes on one visible drawing surface.")
                    }
                }
            }
            return surface
        }.value
        try current()
        guard CFEqual(window, target.window), target.windowBounds == bounds else { throw Problem("Drawing surface changed.") }
        let surface = try WindowPointer(pid: pid, target: target, point: first)
        guard selectedID.map({ Int($0) == surface.id }) != false,
              protectedID.map({ Int($0) == surface.id }) != false else { throw Problem("Choose the selected window.") }
        for (a, b) in lines {
            try surface.checkSurface(a)
            try surface.checkSurface(b)
            guard let frame = eye.latest else { throw Problem("Drawing capture stopped.") }
            _ = try StrokeEvidence(frame, from: a, to: b, inside: target.bounds.intersection(bounds))
        }
        let name = drive.appName.isEmpty ? "Foreground app" : drive.appName
        progress?.phase = "Reviewing strokes"
        let diagram = Bar.LinePreview(window: bounds, surface: target.bounds.intersection(bounds), paths: lines)
        try await confirm(batch.review(app: name, label: target.label), preview: diagram)
        let review = try await snapshot()
        guard review.image == initial else {
            throw Problem("The drawing window changed since review.")
        }
        var approved = review.frame
        log("stroke_reviewed", ["count": lines.count])
        for (index, line) in lines.enumerated() {
            try current()
            _ = try await drive.focus(matching: focus)
            try current()
            try surface.checkSurface(line.0)
            let phase = "Drawing \(index + 1) of \(lines.count)"
            progress?.phase = phase
            bar.action(phase)
            log("action", ["op": "stroke"])
            let observed = try await drive.drag(line.0, line.1, target: target, strokeIn: eye,
                                                windowID: surface.id, reference: approved, validate: context)
            guard let settled = eye.latest,
                  settled.retainsStroke(from: approved, observed: observed, after: drive.lastDispatch,
                                        area: target.bounds.intersection(bounds), line: line) else {
                throw Problem("The drawing surface changed. Check the result before continuing.")
            }
            approved = settled
            try current()
            issuedInput = true
            progress?.completed += 1
            log("applied", ["op": "stroke"])
            if index + 1 < lines.count { try await drive.waitForPace() }
        }
    }

    private func previewDrawing(_ request: DrawingRequest) async throws {
        let prior = preview?.context ?? DrawingRequest.Context()
        let item = try await request.generate(previous: preview?.drawing, context: prior) { prompt, repairing in
            try await drive.waitForStopDecision()
            guard pendingDrawing == request else { throw CancellationError() }
            try reserveRequest()
            log("model_request", ["images": 0, "bytes": prompt.utf8.count, "repair": repairing])
            let status = request.refining ? "Refining the drawing" : "Preparing a drawing"
            bar.ready(repairing ? "Correcting the drawing" : status, "DEEPSEEK")
            var reply = DrawingReply()
            for try await update in Router.stream(prompt: prompt, images: [], fast: providerFast, mode: .drawing) {
                try Task.checkCancellation()
                if let cost = update.cost { recordReceipt(cost) }
                if let step = update.step { try reply.accept(step) }
            }
            return reply
        }
        try Task.checkCancellation()
        guard cloud || request.blankCanvas != nil, pendingDrawing == request else { throw CancellationError() }
        guard let layout = drawingLayout(item) else {
            throw Problem("Move the command bar to make room for the drawing.")
        }
        let context = prior.adding(request)
        if let preview {
            try preview.replace(with: item, context: context, layout: layout, continuing: request.usePreview)
            return
        }
        let next = try DrawingPreview(item, context: context, report: { [weak self] message in
            self?.bar.ready(message)
        }, dismiss: { [weak self] in
            self?.invalidate()
            self?.bar.ready("Drawing dismissed")
        })
        next.onPickerChange = { [weak self] in self?.filePanel = $0 }
        preview = next
        next.place(layout)
    }
    private func drawingLayout(_ item: Drawing) -> DrawingLayout? {
        DrawingLayout(image: item.size, visible: selectedScreen.visibleFrame, bar: bar.panel.frame)
    }
    // Losing the preview area also invalidates a pending replacement.
    private func cancelDrawing() {
        if pendingDrawing != nil { invalidate() } else { dismissDrawing() }
    }
    private func dismissDrawing() {
        preview?.close()
        preview = nil
    }

    func failure(_ error: Error) {
        let s =
            (error as? URLError)?.code == .timedOut
            ? "OpenRouter took too long. Check the current screen before trying again."
            : error.localizedDescription
        bar.ready(s, "PAUSED")
        switch (error as? Problem)?.setup {
        case .control: bar.offer(.control, title: "Accessibility")
        case .screen: bar.setup(.current(), stopped: false)
        case .openRouter: bar.offer(.openRouter, title: "OpenRouter")
        case nil: break
        }
        overlay.reply(s)
        log("error", ["reason": s, "code": (error as NSError).code])
    }
    func frame(freshSince: Double? = nil) async throws -> Frame {
        for _ in 0..<120 {
            try Task.checkCancellation()
            if let e = sight.error { throw Problem(e) }
            if let f = sight.latest, freshSince.map({ f.fresh(since: $0, at: clockMS()) }) != false { return f }
            try await delay(15)
        }
        if freshSince != nil, sight.latest != nil {
            throw Problem("No recent screen update. Check the display and try again.")
        }
        throw Problem("No screen frames. Enable Screen Recording and reopen FRIDAY.", setup: .screen)
    }
    // The visible intersection is useful for feedback, but can stay unchanged
    // while a larger focused control moves, resizes or changes purpose.
    struct ArrowRegion: Equatable {
        let role: String
        let field: CGRect
        let visible: CGRect

        // AX.Editor also accepts custom controls that advertise a writable
        // text selection. Check that capability without reading the text.
        static func accepts(role: String, subrole: String?, focused: Bool?,
                            selection: (inout DarwinBoolean) -> AXError) -> Bool {
            guard focused == true, !role.isEmpty, role != kAXUnknownRole, role != kAXComboBoxRole, !AX.textRole(role),
                  subrole != kAXSearchFieldSubrole, subrole != kAXSecureTextFieldSubrole else { return false }
            var writable: DarwinBoolean = false
            let status = selection(&writable)
            return status == .attributeUnsupported || (status == .success && !writable.boolValue)
        }

        init?(role: String, window: CGRect, field: CGRect) {
            guard let region = Target.textRegion(window, window: window, field: field) else { return nil }
            self.role = role
            self.field = field
            visible = region
        }
    }
    struct ObservedWindow {
        let element: AXUIElement
        let bounds: CGRect
        let keyboard: KeyboardTarget
        var value: AX.ObservedValue?
        var editing = false
        var arrowRegion: ArrowRegion?
        var webDocument: WebDocument?

        func matchesDocument(_ other: ObservedWindow) -> Bool {
            CFEqual(element, other.element) && bounds == other.bounds &&
                keyboard.document.permits(other.keyboard.document) && webDocument == other.webDocument
        }

        func matches(_ other: ObservedWindow) -> Bool {
            matchesDocument(other) && keyboard.permits(other.keyboard)
        }
        func permitsFocusChange(to other: ObservedWindow) -> Bool {
            guard keyboard.document.identified || webDocument != nil, matchesDocument(other),
                  !keyboard.secure, !other.keyboard.secure, other.keyboard.fieldSubrole != kAXSecureTextFieldSubrole,
                  let previous = keyboard.field, let next = other.keyboard.field else { return false }
            return !CFEqual(previous, next)
        }

        // A named HIT asks for focus, never an inferred caret position.
        // This is a proposal until Drive confirms uniqueness and live focus.
        func proposedEditor(_ step: Step, at field: AX.PointerTarget?) throws -> AX.Editor? {
            guard step.op == "hit", let field, field.textEntry else { return nil }
            guard let window = keyboard.window, CFEqual(window, element), CFEqual(window, field.window),
                  bounds == field.windowBounds, field.named(step.arg), !keyboard.secure,
                  keyboard.document != .invalid, field.subrole != kAXSecureTextFieldSubrole else {
                throw Problem("The named field or window changed. No input sent.")
            }
            return AX.Editor(keyboard: keyboard.targeting(field.element), role: field.role,
                             label: field.label, named: field, subrole: field.subrole)
        }
    }

    private struct SteeringSelection {
        let target: VisibleSelection
        let route: SelectionRoute.Path
        var completed = 0

        var next: (key: SelectionRoute.Arrow, from: Int, to: Int)? {
            guard route.keys.indices.contains(completed) else { return nil }
            return (route.keys[completed], route.indices[completed], route.indices[completed + 1])
        }
    }

    private enum ArrowObservation { case model, local }

    /// Validate the focused window before retaining any image for comparison
    /// and again before transmission. No observation survives a task change.
    private func watchWindow(_ expected: ObservedWindow? = nil, checkEditor: Bool = false,
                             forArrows: ArrowObservation? = nil,
                             bindDocument: Bool = false, captureWebDocument: Bool = false,
                             onDevice: Bool = false) async throws -> ObservedWindow {
        try Task.checkCancellation()
        let pid = drive.activePID
        let local = onDevice || forArrows == .local
        guard local || cloud, drive.frontPID == pid, !Local.forbiddenApp(drive.appName),
            CGPreflightScreenCaptureAccess(), sight.error == nil
        else { throw Problem("Screen sharing or focus changed during observation.") }
        let value = expected?.value
        let arrowFocus: KeyboardTarget?
        if forArrows != nil, expected == nil {
            arrowFocus = try await drive.initialFocus(matching: nil)
        } else {
            arrowFocus = forArrows != nil ? expected?.keyboard : nil
        }
        let (current, frame, updated, editing, arrowRegion, webDocument) = try await Task.detached(priority: .userInitiated) {
            () throws -> (KeyboardTarget, CGRect?, AX.ObservedValue?, Bool, ArrowRegion?, WebDocument?) in
            // A bounds lookup or watched-value search may block. When the
            // window is already known, read live focus after those queries.
            if forArrows != nil {
                var owner: pid_t = 0
                guard let target = arrowFocus, let window = target.window, let field = target.field,
                      AXUIElementGetPid(field, &owner) == .success, owner == pid,
                      let info = AX.steeringField(field, in: window),
                      ArrowRegion.accepts(role: info.role, subrole: target.fieldSubrole,
                                          focused: info.focused,
                                          selection: { AXUIElementIsAttributeSettable(
                                            field, kAXSelectedTextAttribute as CFString, &$0)
                                          }),
                      let bounds = AX.steeringFrame(window), let area = AX.steeringFrame(field),
                      let region = ArrowRegion(role: info.role, window: bounds, field: area) else {
                    throw Problem("Focus an identifiable control outside an editor before using arrows.")
                }
                let live = KeyboardTarget.read(pid)
                guard target.permits(live), target.fieldSubrole == live.fieldSubrole else {
                    throw Problem("The document or focused control changed. Stopped steering.")
                }
                let needsPage = expected == nil || expected?.webDocument != nil || !live.document.identified
                let page = needsPage ? WebDocument.read(live, pid: pid) : nil
                if page != nil {
                    let rechecked = KeyboardTarget.read(pid)
                    guard live.permits(rechecked), live.fieldSubrole == rechecked.fieldSubrole else {
                        throw Problem("The document or focused control changed. Stopped steering.")
                    }
                }
                return (live, bounds, value, false, region, page)
            }
            if bindDocument || expected?.webDocument != nil {
                let target = KeyboardTarget.read(pid)
                let box = target.window.flatMap(AX.frame)
                let page = WebDocument.read(target, pid: pid)
                let editing = checkEditor && target.field.map(AX.textRole) == true
                let updated = try value?.refreshed(in: pid)
                guard target.document.identified || page != nil,
                      target.permits(KeyboardTarget.read(pid)) else {
                    throw Problem("Could not identify the focused document.")
                }
                return (target, box, updated, editing, nil, page)
            }
            if let expected, !checkEditor {
                let frame = AX.frame(expected.element)
                let updated = try value?.refreshed(in: pid)
                return (KeyboardTarget.read(pid), frame, updated, false, nil, nil)
            }
            let target = KeyboardTarget.read(pid)
            let bounds = target.window.flatMap(AX.frame)
            let editing = checkEditor && target.field.map(AX.textRole) == true
            let page: WebDocument?
            if captureWebDocument, expected == nil {
                page = WebDocument.read(target, pid: pid)
                guard target.permits(KeyboardTarget.read(pid)) else {
                    throw Problem("The focused document changed during observation.")
                }
            } else {
                page = nil
            }
            return (target, bounds, try value?.refreshed(in: pid), editing, nil, page)
        }.value
        try Task.checkCancellation()
        guard !current.secure, !IsSecureEventInputEnabled(), current.document != .invalid,
            let window = current.window, let frame,
            drive.frontPID == pid, drive.activePID == pid, local || cloud,
            CGPreflightScreenCaptureAccess(), sight.error == nil
        else { throw Problem("Window changed or secure input is active. Observation stopped.") }
        let actual = ObservedWindow(element: window, bounds: frame, keyboard: current, value: updated,
                                    editing: editing, arrowRegion: arrowRegion, webDocument: webDocument)
        guard expected?.matchesDocument(actual) != false else {
            throw Problem("The window or document changed. Give a new instruction for the current view.")
        }
        return actual
    }

    // Tab can deliver focus asynchronously. A new field needs two agreeing
    // reads and a new image of the original document before the model can act.
    private func focusAfterTab(from original: ObservedWindow, before: Frame, sent: Double,
                               frame: @MainActor () throws -> Frame) async throws
        -> (window: ObservedWindow, view: Frame, field: CGRect, area: CGRect) {
        let deadline = clockMS() + 520
        let unverified = Problem("Tab was sent, but the next control couldn’t be verified. Check focus before continuing.")
        var candidate: (window: ObservedWindow, field: CGRect, visible: CGRect, firstSeen: Double)?
        var checkedFrame = before.number
        let pid = drive.activePID
        if original.webDocument == nil {
            let native = await Task.detached(priority: .userInitiated) {
                guard let field = original.keyboard.field else { return false }
                return WebDocument.areas(from: field, in: original.element, pid: pid,
                                         deadline: clockMS() + 120)?.isEmpty == true
            }.value
            guard native else { throw unverified }
        }
        while clockMS() < deadline {
            try drive.checkInputDispatch()
            let live = try await watchWindow(original, checkEditor: true, bindDocument: true)
            let snapshot = try frame()
            guard drive.activePID == pid, clockMS() < deadline else { throw unverified }
            if original.matches(live) {
                guard candidate == nil else { throw unverified }
            } else {
                guard original.permitsFocusChange(to: live), let field = live.keyboard.field else { throw unverified }
                if let candidate {
                    guard candidate.window.matches(live), candidate.window.keyboard.fieldSubrole == live.keyboard.fieldSubrole
                    else { throw unverified }
                    if snapshot.number != checkedFrame, clockMS() - candidate.firstSeen >= 25 {
                        checkedFrame = snapshot.number
                        let area = candidate.visible
                        let moved = await Task.detached(priority: .userInitiated) {
                            snapshot.confirmsChange(from: before, after: sent, in: area)
                        }.value
                        if moved {
                            let verified = try await watchWindow(original, checkEditor: true, bindDocument: true)
                            guard clockMS() < deadline, live.matches(verified),
                                  live.keyboard.fieldSubrole == verified.keyboard.fieldSubrole else { throw unverified }
                            let final = try frame()
                            let fieldBounds = candidate.field
                            let persists = await Task.detached(priority: .userInitiated) {
                                AX.frame(field) == fieldBounds && final.retainsSurface(snapshot, area: area, exact: true)
                            }.value
                            try drive.checkInputDispatch()
                            guard persists, clockMS() < deadline, final.reference.sameImage(try frame()) else { throw unverified }
                            return (verified, final, fieldBounds, area)
                        }
                    }
                } else {
                    let window = live.element, page = live.webDocument
                    let fieldBounds = try await Task.detached(priority: .userInitiated) {
                        var owner: pid_t = 0
                        guard AXUIElementGetPid(field, &owner) == .success, owner == pid,
                              let bounds = AX.frame(field), Target.validTextBounds(bounds),
                              page != nil || WebDocument.areas(from: field, in: window, pid: pid,
                                                               deadline: clockMS() + 120)?.isEmpty == true
                        else { throw unverified }
                        return bounds
                    }.value
                    let visible = fieldBounds.insetBy(dx: -4, dy: -4).intersection(live.bounds).intersection(snapshot.rect)
                    guard Target.validTextBounds(visible) else { throw unverified }
                    candidate = (live, fieldBounds, visible, clockMS())
                }
            }
            try await delay(12)
        }
        throw unverified
    }

    // Require a change inside the focused control and a stable whole window.
    // Toolbar animation alone must never permit the next key. A heartbeat can confirm
    // persistence but cannot turn an old change into a post-key update.
    struct ArrowEvidence {
        struct Scope {
            let window: CGRect
            let crop: CGRect?
            let receiver: CGRect?

            init(window: CGRect, crop: CGRect? = nil, receiver: CGRect? = nil) {
                self.window = window
                self.crop = crop
                // A focused surface containing the crop can encompass the
                // whole page. A separate control still needs its own proof.
                if let crop, let receiver, !receiver.contains(crop) {
                    self.receiver = receiver
                } else {
                    self.receiver = nil
                }
            }

            func retains(_ prior: Frame, in current: Frame, exact: Bool = false) -> Bool {
                guard current.rect == window else { return false }
                if let crop {
                    return current.retainsSurface(prior, area: crop, exact: true, containedPixelsOnly: true) &&
                        retainsReceiver(prior, in: current)
                }
                return current.retainsSurface(prior, area: window, exact: exact)
            }

            func retainsReceiver(_ prior: Frame, in current: Frame) -> Bool {
                guard let receiver else { return true }
                return current.retainsSurface(prior, area: receiver, exact: true, containedPixelsOnly: true)
            }
        }

        struct Comparison {
            let scope: Scope
            private var retained: (prior: Frame.Reference, current: Frame.Reference, exact: Bool)?

            init(scope: Scope) { self.scope = scope }

            mutating func retains(_ prior: Frame, in current: Frame, exact: Bool = false) -> Bool {
                // Idle callbacks can refresh a presentation without changing
                // any pixels. The caller still checks focus, capture and time.
                if let retained, retained.exact == exact, retained.prior.sameImage(prior),
                   retained.current.sameImage(current) { return true }
                guard scope.retains(prior, in: current, exact: exact) else {
                    retained = nil
                    return false
                }
                retained = (prior.reference, current.reference, exact)
                return true
            }
        }

        // Remember when this immutable presentation was seen. A seed carries
        // no pixels, crop or proof that the receiving window is still valid.
        struct TimingSeed {
            private let frame: Frame.Reference
            let changeMS: Double
            private let seenMS: Double

            init(_ frame: Frame) {
                self.frame = frame.reference
                changeMS = frame.evidenceMS
                seenMS = frame.latestObservationMS
            }

            func settled(_ current: Frame, at now: Double) -> Bool {
                (0...520).contains(now - seenMS) && frame.sameImage(current) &&
                    current.latestObservationMS >= seenMS + 80
            }
        }

        let baseline: Frame?
        let sent: Double
        let area: CGRect
        let scope: Scope
        let allowEarlierStability: Bool
        let timingSeed: TimingSeed?
        let receiverReference: Frame?

        init(from baseline: Frame?, since sent: Double, in area: CGRect, window: CGRect,
             allowEarlierStability: Bool = true, beforeKey: Frame? = nil, timingSeed: TimingSeed? = nil,
             scope: Scope? = nil, receiverReference: Frame? = nil) {
            let scope = scope ?? Scope(window: window)
            self.baseline = baseline
            self.sent = sent
            self.area = area
            self.scope = scope
            self.allowEarlierStability = allowEarlierStability
            self.timingSeed = timingSeed
            self.receiverReference = receiverReference ?? baseline
            // Start continuity at the final input check, even if the window
            // was repainted during planning. Only the decision's original
            // presentation can authorize an alternate.
            if let baseline, let beforeKey, beforeKey.number > baseline.number,
               beforeKey.fresh(since: baseline.latestObservationMS, at: sent),
               scope.retains(baseline, in: beforeKey, exact: true) {
                last = (beforeKey.reference, beforeKey.number)
            }
        }

        private var inspected: Frame.Reference?
        private var first: Frame?
        private var last: (reference: Frame.Reference, number: Int)?
        private var unchangedSince: Double?
        private var hasUnchangedProof = true

        mutating func observe(_ next: Frame?, at now: Double) throws -> Frame? {
            // A new capture can take time to start. Never bridge a blank,
            // suspended or invalid stream once there is an observed image.
            let previous = last?.reference ?? baseline?.reference
            guard previous?.permits(next) != false, next == nil || next?.rect == scope.window else {
                throw Problem("The window capture changed or was interrupted. Check the result.")
            }
            guard let frame = next else { return nil }
            if let receiverReference, !scope.retainsReceiver(receiverReference, in: frame) {
                throw Problem("The separate focused control changed. Check the result before continuing.")
            }
            if let baseline, hasUnchangedProof {
                let previousNumber = last?.number ?? baseline.number
                // A distinct buffer can carry the same pixels. A skipped
                // presentation or any observed change ends this proof.
                if frame.number != previousNumber {
                    hasUnchangedProof = frame.number > previousNumber && frame.number - 1 == previousNumber &&
                        frame.evidenceMS > sent && scope.retains(baseline, in: frame, exact: true)
                }
            }
            last = (frame.reference, frame.number)
            guard frame.fresh(since: sent, at: now) else {
                first = nil
                inspected = nil
                unchangedSince = nil
                return nil
            }
            if baseline != nil {
                if hasUnchangedProof {
                    if unchangedSince == nil { unchangedSince = frame.latestObservationMS }
                    if let unchangedSince, frame.latestObservationMS - unchangedSince >= 250 {
                        return frame
                    }
                    return nil
                }
                unchangedSince = nil
                guard frame.evidenceMS > sent else { first = nil; inspected = nil; return nil }
            } else if timingSeed?.settled(frame, at: now) == true {
                return frame
            } else if allowEarlierStability, frame.latestObservationMS >= frame.ms + 80 {
                // Idle confirmations already establish a stable first view.
                return frame
            }
            // Polling and idle heartbeats can repeat an immutable image. Only
            // reuse its pixel comparisons within this one observation.
            if inspected?.sameImage(frame) != true {
                inspected = frame.reference
                if let baseline, !frame.confirmsChange(from: baseline, after: sent, in: area, requireSpread: true,
                                                       containedPixelsOnly: scope.crop != nil) {
                    first = nil
                    return nil
                }
                if first.map({ scope.retains($0, in: frame) }) != true { first = frame }
            }
            guard let first else { return nil }
            // A busy UI may first see the changed presentation together with
            // its idle confirmation. Credit only that same fresh post-key
            // image, never a heartbeat over earlier or unverified pixels.
            if baseline != nil, allowEarlierStability, frame.latestObservationMS >= frame.ms + 80,
               (0...520).contains(now - frame.ms), first.reference.sameImage(frame) { return frame }
            return frame.latestObservationMS >= first.latestObservationMS + 80 ? frame : nil
        }

        func observation(of frame: Frame) -> ArrowLoop.Observation {
            guard let baseline, unchangedSince != nil, hasUnchangedProof else { return .changed }
            return frame.number == baseline.number ? .unchanged : .redrawn
        }
    }

    private var trimming = false
    // Drawing and movie selection are mutually exclusive. Let the native
    // panel handle Command-D (Desktop) until selection or cancellation ends.
    private weak var filePanel: NSSavePanel? {
        didSet { onVoiceShortcutChange(voiceShortcutAvailable) }
    }

    var voiceShortcutAvailable: Bool { bar.panel.isVisible && filePanel == nil }

    func belongsToPicker(_ event: NSEvent) -> Bool {
        guard let filePanel else { return false }
        return PickerInput.owns(event, panel: filePanel)
    }

    // Do not expose paths from Cocoa or codec errors in the overlay or audit.
    private static func trimFailure(_ error: Error) -> Problem {
        switch error as? MovieTrim.Failure {
        case .destinationExists: Problem("Choose an unused filename for the new clip.")
        case .invalidRange: Problem("Keep the entire cut within continuous video.")
        case .changed: Problem("The source or destination changed. Choose both again.")
        case .unsupported: Problem("Choose a supported movie with one video track and at most one audio track.")
        case .missingAudio: Problem("Choose a movie with an audio track to change its volume.")
        case .audioGain: Problem("Could not verify amplification for this audio format. No movie was saved.")
        case .verification: Problem("The clip failed verification. No movie was saved.")
        case .publish: Problem("Could not save the clip. Check the destination folder.")
        default: Problem("Could not export. Check the local video and folder.")
        }
    }

    private func trimMovie(_ raw: String) {
        guard !pendingAction, !questions.finishing, preview == nil, !waiting, appOptions == 0 else {
            bar.ready("Finish the current command before trimming")
            return
        }
        guard let trim = TrimCommand(raw) else {
            bar.ready("Say ‘Keep from 1 to 3 seconds of this clip’ or type /trim 1 3")
            return
        }
        voice.discardCurrentSpeech()
        spoken = Utterance()
        overlay.dismissReply()
        invalidate()
        trimming = true
        let token = generation
        progress = TaskProgress(phase: "Choosing a movie", localOnly: true)
        task = Task {
            defer {
                // The panel's cancellation handler runs on a later MainActor
                // turn. Do not admit another command until both pickers are gone.
                voice.discardCurrentSpeech()
                spoken = Utterance()
                filePanel = nil
                trimming = false
                if token == generation {
                    questions.cancel()
                    task = nil
                }
            }
            do {
                let seconds = try await trim.run { phase, panel in
                    guard token == generation else { return }
                    filePanel = panel
                    questions.cancel()
                    progress?.phase = phase
                    bar.action(phase)
                }
                guard token == generation else { return }
                let saved = String(format: "Saved %.3f seconds to a new movie", seconds)
                bar.ready(saved)
                overlay.reply(saved)
                bar.feedback(.done)
            } catch {
                guard token == generation else { return }
                if error is CancellationError {
                    bar.ready("Trim canceled")
                    overlay.reply("Trim canceled")
                } else {
                    failure(Self.trimFailure(error))
                }
            }
        }
    }

    // Revoke old input even during review. A direction without a bound
    // receiver cannot replace a read-only observation.
    private func interruptForSteering(unbound: Bool = false) -> Bool {
        guard active else { return false }
        if let progress, progress.desktopPlan || progress.workArea != nil {
            guard !unbound || !progress.readOnlyPlan else { return false }
            // The old model reply or review must never run after a correction.
            // A sent event may still be settling, even before execute returns.
            let checkResult = issuedInput || drive.lastDispatch >= progress.start
            let uncertain = lastRemoteClick?.targetChanged == false ? lastRemoteClick : nil
            invalidate()
            lastRemoteClick = uncertain
            return checkResult
        }
        if progress?.arrowControl == true || directions != nil { invalidate() }
        return false
    }

    // The new request always needs a fresh window check and approval.
    private func steer(_ raw: String, source: String) {
        let checkResult = interruptForSteering()
        guard !pendingAction, !waiting, appOptions == 0, preview == nil else { return }
        // An unfinished utterance must not revive an abandoned goal, even
        // if its replacement is invalid or sharing is unavailable.
        voice.discardCurrentSpeech()
        spoken = Utterance()
        if checkResult {
            bar.ready("Work stopped • Check the result, then repeat the direction request")
            return
        }
        let request: ArrowLoop
        let approvalCeiling: Int?
        do {
            request = try ArrowLoop(raw, source: source)
            approvalCeiling = request.rule == nil && request.extended ? min(ModelUsage.requestLimit, requests + request.limit) : nil
            if request.rule == nil { try usage.checkRequest(approvedThrough: approvalCeiling) }
        } catch { bar.ready(error.localizedDescription); return }
        guard request.rule != nil || cloud && (request.limit == 1 || shareSequence) else {
            bar.ready("Check sharing first. Use /steer 1 for a single image.")
            return
        }
        guard lastRemoteClick?.targetChanged != false, !history.viewConversation else {
            bar.ready("Check the current target yourself before continuing")
            return
        }
        let pid = drive.frontPID
        guard pid > 0, pid != getpid(), drive.protectedPID == nil || drive.protectedPID == pid,
              drive.pausedUntil <= clockMS(), !drive.possibleStop() else { return }
        overlay.dismissReply()
        invalidate()
        drive.activePID = pid
        let token = generation
        issuedInput = false
        progress = TaskProgress(phase: "Checking window", localOnly: request.rule != nil, arrowControl: true)
        bar.action("Checking window")
        task = Task {
            var completed = false
            defer {
                if token == generation {
                    if completed { questions.completedAction() } else { questions.cancel() }
                    task = nil
                    drive.release()
                }
            }
            do {
                let result = try await controlArrows(request, token: token, pid: pid, approvedThrough: approvalCeiling)
                try Task.checkCancellation()
                guard token == generation else { return }
                completed = true
                switch result {
                case .limit(let n): bar.ready("Limit reached • \(n) visible changes")
                case .requestLimit(let n): bar.ready("Window request limit reached • \(n) visible changes")
                case .blocked(let n):
                    let reason = request.modelPolicy ? "Rule stopped" : request.rule == nil ? "Planner stopped" : "No remaining direction"
                    bar.ready("\(reason) • \(n) visible changes")
                case .plannerStopped(let n): bar.ready("Planner finished • Check \(n) visible changes")
                case .repeatedWithoutChange(let n): bar.ready("Repeated direction withheld • \(n) visible changes")
                }
            } catch {
                if token == generation, !Task.isCancelled {
                    failure(error is CancellationError ? Problem("Could not verify the window. Check the result.") : error)
                }
            }
        }
    }

    private func controlArrows(_ request: ArrowLoop, token: Int, pid: pid_t,
                               approvedThrough: Int?) async throws -> ArrowLoop.Outcome {
        let eye = sight, scope = drive.protectedRect, selected = windowID, app = drive.appName
        let usesModel = request.rule == nil
        let observationMode: ArrowObservation = usesModel ? .model : .local
        let changed = Problem("The approved window or its contents changed. Check the result.")
        guard let display = eye.latest?.rect, !app.isEmpty else { throw changed }
        let capture = QuestionCapture()
        let approval = ArrowLoop.Approval()
        func current(allowFinishing: Bool = false) throws {
            try Task.checkCancellation()
            guard approval.valid, token == generation, active || (allowFinishing && questions.finishing),
                  !waiting, appOptions == 0, !usesModel || cloud && (request.limit == 1 || shareSequence),
                  drive.activePID == pid, drive.appName == app, selected == windowID, selected == drive.protectedWindow,
                  scope == drive.protectedRect, selected == nil || drive.protectedPID == pid,
                  drive.pausedUntil <= clockMS(), !IsSecureEventInputEnabled(), CGPreflightScreenCaptureAccess(),
                  eye === sight, eye.error == nil, eye.latest?.rect == display, capture.source.error == nil
            else { throw changed }
            try drive.check()
        }
        try current()
        let initial = try await watchWindow(forArrows: observationMode)
        let box = initial.bounds
        guard initial.keyboard.document.identified || initial.webDocument != nil, let region = initial.arrowRegion,
              !initial.editing, scope?.contains(box) != false else {
            throw Problem("Focus a single identifiable document outside an editor, then try again.")
        }
        let selectedRegion: CGRect?
        if let requested = request.observedRegion {
            guard let area = requested.area(in: box), display.contains(area), scope?.contains(area) != false else {
                throw Problem("Keep the entire area to observe visible in the focused window.")
            }
            selectedRegion = area
        } else {
            selectedRegion = nil
        }
        let outcomeArea = selectedRegion ?? region.visible
        let imageScope = selectedRegion ?? scope
        let visualScope = ArrowEvidence.Scope(window: box, crop: selectedRegion, receiver: region.visible)
        let surface = try await QuestionSurface.read(owner: pid, bounds: box, display: display)
        guard selected == nil || selected == surface.id else { throw changed }
        // A selection coordinate is defined against the entire control view.
        let supportsSelection = selectedRegion == nil && usesModel && !request.modelPolicy && request.limit > 1 &&
            VisibleSelection.supports(region.role)
        func focus(allowFinishing: Bool = false) async throws {
            try current(allowFinishing: allowFinishing)
            guard try await QuestionSurface.read(owner: pid, bounds: box, display: display,
                                                bound: capture.surface) == surface else { throw changed }
            let live = try await watchWindow(initial, forArrows: observationMode)
            guard initial.matches(live), live.arrowRegion == region, !live.editing else { throw changed }
            try current(allowFinishing: allowFinishing)
        }

        try current()
        let outlined = selectedRegion ?? box
        let bounds = outlined.insetBy(dx: 1, dy: 1)
        let corners = [CGPoint(x: bounds.minX, y: bounds.minY), CGPoint(x: bounds.maxX, y: bounds.minY),
                       CGPoint(x: bounds.maxX, y: bounds.maxY), CGPoint(x: bounds.minX, y: bounds.maxY)]
        let outline = zip(corners, corners.dropFirst() + [corners[0]]).map { ($0, $1) }
        let preview = Bar.LinePreview(window: display, surface: box, paths: outline)
        let selectionNotice = supportsSelection
            ? "\nIn this control, FRIDAY can move the selection to a visible destination with one model reply. It checks each step against the window and the item the app reports selected."
            : ""
        let timeLimit = request.extended ? " for up to \(ArrowLoop.extendedSeconds) seconds" : ""
        let billing = usesModel && request.extended
            ? "\nThis review covers this run past the halfway request checkpoint. The app-wide request and cost limits still apply."
            : ""
        let pendingChange = selectedRegion == nil ? "the same window" : "the selected area"
        let strategy = request.modelPolicy ? """
        FRIDAY will show one proposed rule for a separate approval. After up to \(ArrowLoop.policyCheckpoint) keys or a screen question, the model can continue the approved rule or stop. If a key produces no visible change, the run ends.
        """ : """
        If the view stays exactly the same after a key, FRIDAY can use one alternate arrow from that reply.
        If \(pendingChange) changes while a reply is pending, FRIDAY can use the remaining requests to look again.\(selectionNotice)
        """
        let viewScope = request.observedRegion.map { "only the outlined \($0.label) of this window" }
            ?? "this entire window, including tabs and controls"
        let method = usesModel ? """
        Send up to \(request.limit) requests to DeepSeek via OpenRouter. Each includes your goal, this run's arrow history, any matching view numbers and one image of \(viewScope).\(billing)
        \(strategy)
        A screen question you ask during these moves can be included with an upcoming image. No additional image is sent.
        """ : "FRIDAY follows your direction rule on this Mac and checks the visible result of each key."
        let resultNotice = selectedRegion == nil ? "" : "\nFRIDAY sends keys to the original focused control and checks for a visible response inside the outline."
        let detail = """
        Use up to \(request.limit) arrow keys in \(app.debugDescription)\(timeLimit)?
        \(method)\(resultNotice)\(usesModel ? "\nFRIDAY can retry one incomplete decision within the same request limit." : "")
        Outlined area in screen points (x \(outlined.minX), y \(outlined.minY), \(outlined.width) × \(outlined.height)).
        Arrows can change selections and values. Stop may leave partial changes.
        Goal — \(request.goal.debugDescription)
        """
        progress?.phase = "Reviewing window"
        try await confirm(detail, preview: preview)
        try Task.checkCancellation()
        bar.reviewedRequestsThrough = approvedThrough
        defer { if token == generation { bar.reviewedRequestsThrough = nil } }
        let deadline = request.extended ? clockMS() + Double(ArrowLoop.extendedSeconds * 1000) : nil
        try await beforeDispatch { try await focus() }
        try ArrowLoop.checkDeadline(deadline)
        try await capture.bind(surface)
        try await focus()

        var baseline: Frame?
        var baselineCrop: QuestionImage?
        var encoded: Data?
        var observedChanges = 0
        var windowObservation: ArrowLoop.Observation = .changed
        var selection: SteeringSelection?
        func readSelection(matching expected: VisibleSelection? = nil, at index: Int? = nil,
                           verifying destination: Int? = nil) async throws -> VisibleSelection {
            let live = try await Task.detached(priority: .userInitiated) {
                try VisibleSelection.read(pid, verifying: destination)
            }.value
            try current()
            let id = Int(surface.id)
            guard live.window == box, live.control == region.field, live.role == region.role,
                  initial.keyboard.permits(live.focus), initial.keyboard.fieldSubrole == live.focus.fieldSubrole,
                  expected?.matches(live) != false, index == nil || live.index == index,
                  WindowPointer.owns(id, pid: pid, frame: box), WindowPointer.number(at: live.center(live.index)) == id,
                  destination.map({ WindowPointer.number(at: live.center($0)) == id }) != false
            else { throw VisibleSelection.changed }
            return live
        }
        // Follow the same capture stream and every sampled frame, even
        // when pixels match the baseline again after a transient change.
        var previous: Sight.Snapshot?
        func nextFrame() throws -> Frame? {
            let next = capture.source.snapshot
            if let previous {
                guard let next, next.follows(previous) else { throw changed }
            }
            previous = next
            return next?.frame
        }
        func validate() async throws {
            try await focus()
            try validateContents()
        }
        var beforeKey: Frame?
        var replanSeed: ArrowEvidence.TimingSeed?
        var keysSent = 0
        var comparison = ArrowEvidence.Comparison(scope: visualScope)
        func validateContents(sample: Bool = true, canRefresh: Bool = false, forInput: Bool = false) throws {
            try current()
            guard capture.surface == surface,
                  let baseline, let latest = try nextFrame(),
                  latest.fresh(since: baseline.latestObservationMS, at: clockMS()) else { throw changed }
            guard sample else { return }
            let equal: Bool
            if forInput, request.modelPolicy, keysSent == 0 {
                equal = visualScope.retains(baseline, in: latest, exact: true)
            } else {
                switch windowObservation {
                case .changed:
                    equal = canRefresh ? comparison.retains(baseline, in: latest) : visualScope.retains(baseline, in: latest)
                case .unchanged: equal = baseline.reference.sameImage(latest)
                case .redrawn:
                    equal = canRefresh ? comparison.retains(baseline, in: latest, exact: true)
                        : visualScope.retains(baseline, in: latest, exact: true)
                }
            }
            if !equal {
                // Incompatibility or noise can invalidate an old decision
                // without proving a distinct scene is ready to sample.
                if canRefresh, visualScope.retainsReceiver(baseline, in: latest),
                   latest.number > baseline.number, latest.evidenceMS >= baseline.latestObservationMS,
                   latest.confirmsChange(from: baseline, after: baseline.latestObservationMS, in: outcomeArea,
                                         requireSpread: true, containedPixelsOnly: selectedRegion != nil) {
                    replanSeed = ArrowEvidence.TimingSeed(latest)
                    throw ArrowLoop.Refresh(since: latest.evidenceMS)
                }
                throw changed
            }
            if forInput { beforeKey = latest }
        }
        typealias View = ArrowLoop.View<QuestionSurface, QuestionImage>
        func timing(_ phase: String, since start: Double) {
            guard audit.recording || debugEnabled || record != nil || tracing else { return }
            log("steer_timing", ["phase": phase, "turn": keysSent, "duration_ms": clockMS() - start])
        }
        func observe(_ since: Double, timingSeed: ArrowEvidence.TimingSeed? = nil,
                     receiverReference: Frame? = nil,
                     witnessReady: ((Frame?) throws -> Bool)? = nil) async throws -> View {
            var evidence = ArrowEvidence(from: baseline, since: since, in: outcomeArea, window: box,
                                         allowEarlierStability: witnessReady == nil, beforeKey: beforeKey,
                                         timingSeed: timingSeed, scope: visualScope, receiverReference: receiverReference)
            beforeKey = nil
            let start = clockMS()
            let move = selection?.next
            var selectedEvidence = SelectionEvidence()
            repeat {
                try current()
                try ArrowLoop.checkDeadline(deadline)
                let latest = try nextFrame()
                let ready = try witnessReady?(latest) ?? true
                let settled: Frame?
                if let selection, let move, let origin = baseline {
                    guard let latest else { throw changed }
                    if try selectedEvidence.settled(latest, from: origin, since: since, window: box,
                                                     source: selection.target.boxes[move.from],
                                                     destination: selection.target.boxes[move.to]) {
                        _ = try await readSelection(matching: selection.target, at: move.to)
                        guard let checked = try nextFrame(), checked.fresh(since: latest.latestObservationMS, at: clockMS()),
                              checked.retainsSurface(latest, area: box) else { throw changed }
                        settled = checked
                    } else {
                        settled = nil
                    }
                } else {
                    settled = try evidence.observe(latest, at: clockMS())
                }
                if let frame = settled, ready {
                    let observation = evidence.observation(of: frame)
                    let unchanged = observation != .changed
                    let crop: QuestionImage
                    if unchanged, let baselineCrop {
                        crop = baselineCrop
                    } else {
                        crop = try await QuestionImage.read(frame, window: box, scope: imageScope)
                        encoded = nil
                    }
                    try current()
                    let time = baseline == nil || unchanged ? frame.latestObservationMS : frame.evidenceMS
                    if baseline != nil, !unchanged { observedChanges += 1 }
                    baseline = frame
                    baselineCrop = crop
                    windowObservation = observation
                    if move != nil { selection?.completed += 1 }
                    timing(unchanged ? "unchanged" : keysSent == 0 ? "initial_view" : "settled_view", since: since)
                    return View(scope: surface, crop: crop, number: frame.number, evidenceMS: time, observation: observation)
                }
                try await delay(10)
            } while clockMS() - start < 950
            throw Problem("Could not verify a settled window update. Check the result before trying again.")
        }
        var images = ArrowLoop.Images()
        var deferredAnswer: (TaskProgress.ArrowQuestion, String?, Double)?
        func present(_ question: TaskProgress.ArrowQuestion, answer: String?, seconds: Double) throws {
            guard progress?.arrowQuestion == question else { return }
            try current()
            progress?.arrowQuestion = nil
            let stamp = String(format: "Snapshot at +%.1fs", seconds)
            let text = answer ?? "No reliable answer in this view."
            questions.ask({ "\(stamp) • \(text)" }, whileValid: {
                try await approval.monitor { try await focus(allowFinishing: true) }
            })
            questions.requested()
        }
        return try await request.run(approved: surface, deadline: deadline, observe: { try await observe($0) }, refresh: { since in
            let timingSeed = replanSeed?.changeMS == since ? replanSeed : nil
            replanSeed = nil
            try await self.beforeDispatch { try await focus() }
            try ArrowLoop.checkDeadline(deadline)
            let checked = clockMS()
            // The first stream can still acknowledge old pixels after a
            // focus change. Independently verify the settled image with a
            // capture started after proving the original window and document.
            let freshCapture = QuestionCapture()
            defer { freshCapture.source.stop() }
            let receiverReference = visualScope.receiver == nil ? nil : baseline
            baseline = nil
            baselineCrop = nil
            encoded = nil
            windowObservation = .changed
            // Settle only the approved primary during witness startup.
            // Read the crop after focus is rechecked and both are ready.
            var previousWitness: Sight.Snapshot?
            func readWitness() throws -> Sight.Snapshot? {
                let next = freshCapture.source.snapshot
                if let previousWitness {
                    guard let next, next.follows(previousWitness) else { throw changed }
                }
                previousWitness = next
                return next
            }
            var checkedAgain = Double.infinity
            async let settled: View = { @MainActor in
                try await observe(max(checked, since), timingSeed: timingSeed, receiverReference: receiverReference) { primary in
                    guard try readWitness() != nil, let primary else { return false }
                    return primary.latestObservationMS >= checkedAgain
                }
            }()
            try await freshCapture.bind(surface)
            try await focus()
            checkedAgain = clockMS()
            let view = try await settled
            guard let sample = try readWitness(), sample.capture.gaps == 0, sample.frame.evidenceMS >= checked,
                  sample.frame.fresh(since: checked, at: clockMS()) else { throw changed }
            let image = try await QuestionImage.read(sample.frame, window: box, scope: imageScope)
            guard image == view.crop else { throw changed }
            if let receiver = visualScope.receiver {
                guard let primary = baseline else { throw changed }
                let reviewedReceiver = try await QuestionImage.read(primary, window: box, scope: receiver)
                let witnessedReceiver = try await QuestionImage.read(sample.frame, window: box, scope: receiver)
                guard reviewedReceiver == witnessedReceiver else { throw changed }
            }
            try await validate()
            guard let latest = freshCapture.source.snapshot, latest.follows(sample),
                  latest.frame.fresh(since: checked, at: clockMS()),
                  selectedRegion == nil ? sample.frame.reference.sameImage(latest.frame) :
                    visualScope.retains(sample.frame, in: latest.frame, exact: true)
            else { throw changed }
            return view
        }, validate: { view in
            if usesModel, !request.modelPolicy, encoded == nil, selection == nil, keysSent < request.limit {
                let start = clockMS()
                encoded = try await view.crop.validatedJPEG(validate)
                timing("prepare_image_and_focus", since: start)
            } else {
                try await validate()
            }
            if progress?.completed != observedChanges {
                progress?.completed = observedChanges
                log("observed_change", ["op": "key"])
            }
        }, decide: { turn, crop in
            guard usesModel else { throw CancellationError() }
            let label: String
            switch turn.policyPhase {
            case .disabled: label = "Choosing arrow \(turn.arrowsSent.count + 1) of \(request.limit)"
            case .proposal: label = "Choosing a direction rule"
            case .checkpoint: label = "Checking progress"
            }
            progress?.phase = label
            bar.action(label)
            guard crop == baselineCrop else { throw changed }
            if encoded == nil { encoded = try await crop.validatedJPEG(validate) }
            guard let bytes = encoded else { throw changed }
            let checkStart = clockMS()
            // Pin the visible child identities before the model sees the
            // image. Identical pixels cannot authorize a replacement child.
            let offered = supportsSelection && turn.movesRemaining > 1 ? try? await readSelection() : nil
            try await beforeDispatch { try await validate() }
            timing("before_request", since: checkStart)
            let question = progress?.arrowQuestion
            let canSelect = offered != nil
            let prompt = try images.prompt(turn, image: bytes, question: question?.text, allowsSelection: canSelect)
            let seconds = max(0, (baseline?.latestObservationMS ?? clockMS()) - (progress?.start ?? clockMS())) / 1000
            try ArrowLoop.checkDeadline(deadline)
            try reserveRequest(approvedThrough: approvedThrough)
            let mode: Router.Mode = request.modelPolicy
                ? (question == nil ? .steerPolicy : .steerPolicyWithQuestion)
                : (question == nil ? .steer : .steerWithQuestion)
            comparison = ArrowEvidence.Comparison(scope: visualScope)
            let reply: ArrowLoop.Reply
            do {
                reply = try await approval.timedDecision(attempt: requests, turn: keysSent, bytes: bytes.count,
                                                         deadline: deadline, log: log) {
                    let stream = Router.stream(prompt: prompt, images: [bytes], fast: providerFast, mode: mode, deadlineMS: deadline)
                    let raw = try await approval.reading({
                        do { return try await TaskQuestions.answer(stream, charge: recordReceipt) }
                        catch is Router.IncompleteSteeringReply { throw ArrowLoop.RetryDecision() }
                    }, checking: { sample in
                        try validateContents(sample: sample, canRefresh: true)
                    }, refreshing: { [self] in
                        guard token == generation, active else { return }
                        progress?.phase = "View changed"
                        bar.action("View changed • Checking again")
                    }, obsoleteReadout: { raw in
                        guard let question, (try? ArrowLoop.checkDeadline(deadline)) != nil,
                              let old = try? ArrowLoop.Reply(raw, withQuestion: true, allowsSelection: canSelect,
                                                           policyPhase: turn.policyPhase),
                              old.rule == nil, let answer = old.answer else { return }
                        // Present only the timestamped answer. The original
                        // decision and any alternate still need a new view.
                        try? present(question, answer: answer, seconds: seconds)
                    }, revoked: { [self] in
                        guard token == generation, active else { return }
                        progress?.arrowQuestion = nil
                        questions.cancel()
                        progress?.phase = "Window changed"
                        bar.ready("Window changed • Give a new instruction", "PAUSED")
                    })
                    try ArrowLoop.checkDeadline(deadline)
                    do {
                        return try ArrowLoop.Reply(raw, withQuestion: question != nil, allowsSelection: canSelect,
                                                   policyPhase: turn.policyPhase)
                    } catch is Problem { throw ArrowLoop.RetryDecision() }
                }
            } catch let refresh as ArrowLoop.Refresh {
                // A transmitted question belongs to one view. Keep a
                // newer question and any verified readout already displayed.
                if let question, progress?.arrowQuestion == question {
                    progress?.arrowQuestion = nil
                    questions.cancel()
                }
                throw refresh
            } catch is ArrowLoop.RetryDecision {
                if let question, progress?.arrowQuestion == question {
                    progress?.arrowQuestion = nil
                    questions.cancel()
                }
                throw ArrowLoop.RetryDecision()
            } catch let error as URLError where error.code == .timedOut {
                try ArrowLoop.checkDeadline(deadline)
                throw error
            }
            if let question, progress?.arrowQuestion == question {
                if reply.rule != nil { deferredAnswer = (question, reply.answer, seconds) }
                else { try present(question, answer: reply.answer, seconds: seconds) }
            }
            if let destination = reply.destination {
                guard let target = offered else { throw changed }
                let point = CGPoint(x: box.minX + box.width * destination.x, y: box.minY + box.height * destination.y)
                let route = try SelectionRoute.path(to: point, boxes: target.boxes, from: target.index,
                                                    limit: min(12, turn.movesRemaining))
                guard let end = route.indices.last else { throw changed }
                _ = try await readSelection(matching: target, at: target.index, verifying: end)
                try await validate()
                guard let first = route.keys.first else { return try ArrowLoop.Reply("done", withQuestion: false) }
                selection = SteeringSelection(target: target, route: route)
                return try ArrowLoop.Reply(first.rawValue, withQuestion: false)
            }
            return reply
        }, press: { step, _ in
            guard history.permits(step), !Local.guardStep(step, goal: request.goal, label: "", app: app, remote: true)
            else { throw Problem("Use the focused control yourself.") }
            let dispatchStart = clockMS()
            let label = "Sending arrow \(keysSent + 1) of \(request.limit)"
            progress?.phase = label
            bar.action(label)
            try await drive.press(step.arg, target: initial.keyboard, verifySelection: {
                try await focus()
                try validateContents(forInput: selection == nil)
                if let selection, let move = selection.next {
                    guard move.key.rawValue == step.arg else { throw changed }
                    _ = try await readSelection(matching: selection.target, at: move.from, verifying: move.to)
                    try validateContents()
                }
                if request.modelPolicy, self.progress?.arrowQuestion != nil { throw ArrowLoop.PolicyCheckpoint() }
                try self.drive.checkInputDispatch()
            }, deadline: deadline)
            try Task.checkCancellation()
            let sent = drive.lastDispatch
            timing("dispatch", since: dispatchStart)
            keysSent += 1
            issuedInput = true
            log("action", ["op": "key", "remote": usesModel])
            return sent
        }, continueSelection: {
            if let selection, selection.next == nil { return "done" }
            if progress?.arrowQuestion != nil { selection = nil }
            return selection?.next?.key.rawValue
        }, approvePolicy: { [self] rule, view in
            try current()
            guard request.modelPolicy, keysSent == 0, let reviewed = baseline, view.scope == surface,
                  view.number == reviewed.number, view.crop == baselineCrop else { throw changed }
            let order = rule.order == .repeatKey ? "Repeat" : "Cycle in this order"
            let keys = rule.keys.joined(separator: " → ")
            let details = """
            Allow this direction rule in \(app.debugDescription) for up to \(request.limit) keys?
            \(order) — \(keys)
            FRIDAY checks each result and ends the run if the window stays the same. The model rechecks progress after up to \(ArrowLoop.policyCheckpoint) keys and can only continue this rule or stop.
            """
            progress?.phase = "Reviewing direction rule"
            try await confirm(details, preview: preview, deadline: deadline)
            try await beforeDispatch {
                try await focus()
                let checked = clockMS()
                repeat {
                    try ArrowLoop.checkDeadline(deadline)
                    try current()
                    if let latest = try nextFrame(), latest.fresh(since: checked, at: clockMS()) {
                        guard visualScope.retains(reviewed, in: latest, exact: true) else { throw changed }
                        return
                    }
                    try await delay(10)
                } while clockMS() - checked < 250
                throw changed
            }
            if let (question, answer, seconds) = deferredAnswer {
                deferredAnswer = nil
                try present(question, answer: answer, seconds: seconds)
            }
        }, canContinuePolicy: {
            progress?.arrowQuestion == nil
        }, canUseFallback: { progress?.arrowQuestion == nil }, needsPace: { sent in
            sent + Double(drive.pace.interval) > clockMS()
        }, pace: { sent in try await drive.waitForPace(since: sent, until: deadline ?? .infinity) })
    }

    /// Typed, idle, single snapshot. The question owns the ordinary Stop
    /// lifecycle but never enters the desktop planner or its history.
    private func askWindow(_ prompt: String?) {
        guard !pendingAction, !questions.finishing, !waiting, appOptions == 0, preview == nil else { return }
        guard let prompt else { bar.ready("Type /window followed by one short question"); return }
        guard cloud else { bar.ready("Connect FRIDAY to ask about a window"); return }
        let pid = drive.frontPID
        guard pid > 0, pid != getpid(), drive.protectedPID == nil || drive.protectedPID == pid,
              drive.pausedUntil <= clockMS(), !drive.possibleStop(), AXIsProcessTrusted(),
              CGPreflightScreenCaptureAccess(), sight.error == nil, sight.latest != nil
        else { bar.ready("Check the focused window and screen access"); return }
        voice.discardCurrentSpeech()
        spoken = Utterance()
        drive.activePID = pid
        let token = generation
        progress = TaskProgress(phase: "Reading one window", standaloneWindow: true)
        bar.action("One window • Read only")
        task = Task {
            defer {
                if token == generation {
                    let displayed = progress?.completed == 1
                    questions.cancel()
                    task = nil
                    bar.ready(displayed ? "Ready for your next instruction" : "No window answer • Check focus and try again")
                }
            }
            guard token == generation, !Task.isCancelled else { return }
            answerWhileWorking(.screen(prompt))
            if let read = questions.pending {
                await withTaskCancellationHandler { await read.value } onCancel: { read.cancel() }
            }
        }
    }

    private func answerWhileWorking(_ request: TaskQuestion) {
        guard !waiting, appOptions == 0 else { return }
        if !active, handoff != nil {
            // The prefix completed while the listener is finalizing the
            // rest. Preserve its verified target without taking a new image.
            questions.reportProgress("Waiting for the rest of your instruction")
            return
        }
        if !active, request == .status, questions.finishing {
            questions.reportProgress("Action finished • Waiting for screen answer")
            return
        }
        guard active, let progress else {
            if !active { questions.cancel(); bar.ready("No action is running") }
            return
        }
        if progress.arrowControl, !progress.localOnly, let question = TaskProgress.ArrowQuestion(request) {
            guard cloud else {
                questions.reportProgress("Connect FRIDAY for screen questions.")
                return
            }
            self.progress?.arrowQuestion = question
            questions.ask { "Question queued if another steering view is needed" }
            return
        }
        if let answer = progress.localAnswer(request, at: clockMS()) {
            log("local_question", ["status": request == .status])
            questions.reportProgress(answer)
            return
        }
        guard case .screen(let question) = request else {
            questions.ask { "Ask one short screen question without private details." }
            return
        }
        guard cloud else {
            questions.ask { "For screen sharing, choose Connect FRIDAY in Settings → OpenRouter." }
            return
        }
        do { try usage.checkRequest() }
        catch {
            let message = error.localizedDescription
            questions.ask { message }
            return
        }
        // Bind this one question to the current action and capture source.
        // The answer never enters history, the planner or execute().
        let token = generation, pid = drive.activePID, eye = sight, scope = drive.protectedRect
        guard let display = eye.latest?.rect else { questions.cancel(); return }
        let selected = windowID, protected = drive.protectedWindow
        let capture = QuestionCapture()
        var target: ObservedWindow?
        let frames = QuestionFrames()
        let watch = WatchRequest(question)
        let latestOnly = Guidance.latestOnly(question)
        let limit = TaskQuestions.imageLimit(question, allowSequence: shareSequence)
        // Enforce one still here too. The dispatch gate separately checks images.count.
        if progress.standaloneWindow && (watch != nil || limit != 1 || question.utf8.count > 2000) {
            questions.cancel()
            return
        }
        if limit == 0 {
            questions.ask { "For sequence sharing, choose Connect FRIDAY in Settings → OpenRouter." }
            return
        }
        func window() async throws -> CGRect {
            let observed: ObservedWindow
            if let target { observed = target }
            else { observed = try await beforeDispatch { try await watchWindow(captureWebDocument: true) } }
            let surface = try await QuestionSurface.read(owner: pid, bounds: observed.bounds, display: display,
                                                         bound: capture.surface)
            guard selected.map({ $0 == surface.id }) != false, protected.map({ $0 == surface.id }) != false
            else { throw CancellationError() }
            _ = try current()
            try await capture.bind(surface)
            // Stream startup can outlast a focus switch. Read the actual
            // document and field after the asynchronous ownership check.
            let verified = try await beforeDispatch { try await watchWindow(observed) }
            guard observed.matches(verified) else { throw CancellationError() }
            _ = try current()
            if target == nil { target = observed }
            return observed.bounds
        }
        func current() throws -> (frame: Frame?, dispatch: Double) {
            try Task.checkCancellation()
            guard active || questions.finishing, token == generation, !waiting, appOptions == 0, cloud,
                limit == 1 || shareSequence,
                eye === sight, eye.error == nil, eye.latest?.rect == display, drive.protectedRect == scope,
                windowID == selected, drive.protectedWindow == protected, capture.source.error == nil,
                drive.protectedPID == nil || drive.protectedPID == pid,
                pid > 0, pid != getpid(), drive.activePID == pid, drive.frontPID == pid,
                drive.pausedUntil <= clockMS(), AXIsProcessTrusted(), CGPreflightScreenCaptureAccess()
            else { throw CancellationError() }
            let latest = try capture.uninterruptedFrame()
            if watch != nil { try frames.observe(latest) }
            return (latest, drive.lastDispatch)
        }
        func send(_ prompt: String, _ images: [Data], _ captions: [String]) throws
            -> AsyncThrowingStream<Router.Update, Error> {
            guard try current().frame != nil, active, images.count == limit,
                  images.count == 1 || captions.count == images.count else { throw CancellationError() }
            #if TAKEOFF_TESTING
            if let replay = snapshotReplay {
                replay.authorized = replay.prompt == prompt && watch == nil && !shareSequence &&
                    images.count == 1 && !images[0].isEmpty && captions.isEmpty &&
                    windowID != nil && windowID == drive.protectedWindow && drive.protectedPID == pid &&
                    scope != nil && target != nil && eye === sight
            }
            #endif
            try reserveRequest()
            log("model_request", ["images": images.count, "bytes": images.reduce(0) { $0 + $1.count }, "question": true])
            let request = questions.requested(images: images.count)
            return Router.stream(prompt: prompt, images: images, fast: providerFast, captions: captions,
                                 mode: request.mode, deadlineMS: request.deadline)
        }
        let charge: (Double) -> Void = { [weak self] cost in
            self?.recordReceipt(cost)
        }
        guard let watch else {
            questions.inspect(question, scope: scope, startedAt: progress.start, window: window, current: current,
                              send: { try send($0, [$1], []) }, charge: charge)
            return
        }
        func validate() async throws {
            _ = try current()
            _ = try await window()
            _ = try current()
        }
        questions.askChecked({ [self] confirm in
            try await confirm()
            guard let initial = target else { throw CancellationError() }
            let evidence: (window: ObservedWindow, history: WatchedImages, last: Frame)
            do {
                evidence = try await observe(watch, latestOnly: latestOnly, readOnly: true, during: initial, frames: frames,
                                               questionCapture: capture)
            } catch let problem as Problem {
                return problem.why
            }
            target = evidence.window
            let last = try await QuestionImage.read(evidence.last, window: initial.bounds, scope: scope)
            let images = evidence.history.earlier + [try await last.jpeg()]
            let sampled = evidence.last.freshnessMS
            try await confirm()
            guard (0...520).contains(clockMS() - sampled) else { throw CancellationError() }
            let prompt = TaskQuestions.prompt(question, timeline: evidence.history.prompt)
            let captions = evidence.history.captions(changes: watch.count)
            let elapsed = String(format: "%.1f", max(0, sampled - progress.start) / 1000)
            let label = watch.timed ? "Observed \(watch.seconds)s" : "Change \(watch.count)"
            return try await TaskQuestions.readout(send(prompt, images, captions),
                                                   at: "\(label) at +\(elapsed)s", charge: charge)
        }, whileValid: validate)
    }

    /// Reuse one detector and one bounded history for foreground plans and
    /// read-only questions. A concurrent question keeps the current field
    /// and sends only cropped, focused-window images.
    private func observe(_ watch: WatchRequest, latestOnly: Bool, readOnly: Bool,
                         during initial: ObservedWindow? = nil, frames: QuestionFrames? = nil,
                         questionCapture: QuestionCapture? = nil,
                         planFrame: (@MainActor () throws -> Frame)? = nil) async throws
        -> (window: ObservedWindow, history: WatchedImages, last: Frame) {
        guard (initial == nil) == (questionCapture == nil), (frames == nil) == (initial == nil),
              (planFrame == nil) == (initial != nil)
        else { throw CancellationError() }
        let eye = sight
        let source = questionCapture?.source ?? eye
        var changes = 0
        var watched = WatchedImages(latestOnly: latestOnly, sequence: shareSequence)
        func latest() throws -> Frame? {
            if let questionCapture { return try questionCapture.uninterruptedFrame() }
            if let planFrame { return try planFrame() }
            return source.latest
        }
        func check(_ expected: ObservedWindow) async throws -> ObservedWindow {
            let now = try await watchWindow(expected)
            guard sight === eye, source.error == nil else { throw CancellationError() }
            if let planFrame { _ = try planFrame() }
            if let questionCapture {
                guard let display = eye.latest?.rect, let bound = questionCapture.surface,
                      try latest() != nil else { throw CancellationError() }
                let current = try await QuestionSurface.read(owner: drive.activePID, bounds: now.bounds, display: display,
                                                             bound: bound)
                guard bound == current else { throw CancellationError() }
            }
            if let initial {
                guard initial.keyboard.permits(now.keyboard), active, !waiting,
                      shareSequence || latestOnly else { throw CancellationError() }
            }
            return now
        }
        if watch.timed, !shareSequence && !latestOnly {
            throw Problem("For sequence sharing, choose Connect FRIDAY in Settings → OpenRouter.")
        }
        let need = watch.count
        var window = try await watchWindow(initial, captureWebDocument: initial == nil)
        // Do not reuse pixels from a previously focused window. Even an
        // idle stream must confirm the baseline after choosing the window.
        let start = clockMS()
        var reference: Frame
        if let frames {
            reference = try await frames.baseline { (try latest(), drive.lastDispatch) }
        } else if let planFrame {
            reference = try planFrame()
            while !reference.fresh(since: start, at: clockMS()) {
                guard clockMS() < start + 900 else { throw Problem("No fresh view of the window.") }
                try await delay(12)
                reference = try planFrame()
            }
        } else { throw CancellationError() }
        _ = try await check(window)
        func encoded(_ sample: Frame) async throws -> Data {
            if initial != nil {
                let crop = try await QuestionImage.read(sample, window: window.bounds, scope: drive.protectedRect)
                return try await crop.jpeg()
            }
            let width = watched.limit > 1 ? 864 : 1344
            let jpeg = await Task.detached(priority: .userInitiated) { sample.jpeg(width) }.value
            try Task.checkCancellation()
            guard let jpeg, cloud, drive.frontPID == drive.activePID else {
                throw Problem("Could not retain an observation safely.")
            }
            return jpeg
        }
        if watch.timed {
            let (history, last) = try await TaskQuestions.sample(watch, history: watched, first: reference, frames: frames,
                validate: {
                    let now = try await check(window)
                    guard sight === eye, window.matches(now), shareSequence || latestOnly else { throw CancellationError() }
                }, latest: latest, encode: encoded, progress: { index in
                    let status = "Watching • view \(index) of \(watch.views)"
                    if initial == nil {
                        progress?.phase = status
                        bar.ready(status, "WATCHING")
                    } else { overlay.question(status) }
                    log("timed_view", ["index": index])
                })
            return (window, history, last)
        }
        guard let region = watch.area(in: window.bounds, visibleIn: reference.rect) else {
            throw Problem("Specify one visible area of the focused window to watch.")
        }
        if let name = watch.valueName {
            let pid = drive.activePID
            window.value = try await Task.detached(priority: .userInitiated) {
                try AX.watchedValue(name, in: region, pid: pid)
            }.value
            _ = try await check(window)
            if window.value != nil { log("watch_value", ["frame": reference.number]) }
        }
        let area = window.value?.bounds ?? region
        let end = start + Double(watch.seconds) * 1000
        let anchored = window.value == nil && watch.anchored
        var location = WatchAnchor()
        while changes < need && clockMS() < end {
            // A bounded set of JPEGs lets the planner compare intermediate
            // observations without pinning extra ScreenCaptureKit buffers.
            let retain = watched.limit > 1 || (watched.limit == 1 && changes == need - 1)
            if retain { watched.add(try await encoded(reference)) }
            var detector = ChangeDetector()
            while clockMS() < end {
                try await delay(12)
                guard cloud, drive.frontPID == drive.activePID, sight.error == nil else {
                    throw Problem("Screen sharing or focus changed during observation.")
                }
                let candidate = try latest()
                try frames?.observe(candidate)
                guard let next = candidate, clockMS() < end,
                    detector.settled(next, from: reference, since: start, in: area)
                else { continue }
                let verified = try await check(window)
                if let reading = window.value?.reading, verified.value?.reading == reading {
                    // A caret or decoration can move without changing a value.
                    reference = next
                    detector = ChangeDetector()
                    continue
                }
                window.value = verified.value
                if anchored {
                    switch location.choose(next.footprint(from: reference, in: area), readOnly: readOnly) {
                    case .count: break
                    case .deferOther:
                        reference = next
                        detector = ChangeDetector()
                        continue
                    case .reselect:
                        if retain {
                            watched.discardProvisional()
                            watched.add(try await encoded(reference))
                        }
                        _ = try await check(window)
                        log("scene_reselected", ["frame": reference.number, "age_ms": clockMS() - reference.ms])
                    case .ambiguous:
                        throw Problem("Several parts of the window are changing. Narrow the request.")
                    }
                }
                changes += 1
                log("scene_change", ["frame": next.number, "count": changes])
                let status = "Observed change \(changes) of \(need)"
                if initial == nil { bar.ready(status, "WATCHING") }
                else { overlay.question(status) }
                reference = next
                break
            }
        }
        guard changes == need else {
            throw Problem("Observed \(changes) of \(need) changes. No input sent.")
        }
        return (window, watched, reference)
    }

    /// A separate, opt-in proposal can only move an existing AX selection.
    /// Unknown plans do not fall back to unverified keyboard batches.
    private func moveSelection(_ goal: String) async throws {
        try usage.checkRequest()
        let pid = drive.activePID, token = generation, eye = sight, scope = drive.protectedRect
        let selectedID = windowID, protectedID = drive.protectedWindow
        try drive.check()
        guard cloud, pid == drive.frontPID, !IsSecureEventInputEnabled(), CGPreflightScreenCaptureAccess()
            else { throw VisibleSelection.changed }
        let selected = try await Task.detached { try VisibleSelection.read(pid) }.value
        let failed = VisibleSelection.changed
        let id = WindowPointer.number(at: selected.center(selected.index))
        func current() throws {
            try Task.checkCancellation()
            guard token == generation, cloud, sight === eye, eye.error == nil,
                  pid == drive.activePID, pid == drive.frontPID, scope == drive.protectedRect,
                  scope?.contains(selected.window) != false, id > 0,
                  windowID == selectedID, drive.protectedWindow == protectedID,
                  windowID.map({ Int($0) == id }) != false,
                  drive.protectedWindow.map({ Int($0) == id }) != false,
                  !IsSecureEventInputEnabled(), CGPreflightScreenCaptureAccess() else { throw failed }
            try drive.check()
        }
        func inspect(_ expected: Int, since previous: Frame, verifying destination: Int? = nil) async throws -> Frame {
            let observed = try await Task.detached { try VisibleSelection.read(pid, verifying: destination) }.value
            try current()
            guard selected.matches(observed), observed.index == expected,
                  WindowPointer.owns(id, pid: pid, frame: selected.window),
                  WindowPointer.number(at: selected.center(expected)) == id,
                  destination.map({ WindowPointer.number(at: selected.center($0)) == id }) != false,
                  let now = eye.latest, now.fresh(since: previous.latestObservationMS, at: clockMS()),
                  now.retainsSurface(previous, area: selected.window) else { throw failed }
            return now
        }
        func snapshot(_ stream: Sight) async throws -> Frame {
            let start = clockMS()
            repeat {
                try current()
                if let frame = stream.latest, frame.rect.contains(selected.window),
                   QuestionImage.fresh(frame, since: start, at: clockMS()) { return frame }
                try await delay(10)
            } while clockMS() - start < 800
            throw failed
        }
        // A display crop might include another app. Require a pixel match
        // with a fresh, owner-bound window capture before sharing it.
        func visible() -> Bool {
            WindowPointer.owns(id, pid: pid, frame: selected.window) &&
                selected.boxes.indices.allSatisfy { WindowPointer.number(at: selected.center($0)) == id }
        }
        func verifiedCrop() async throws -> (Frame, Data) {
            try current()
            guard visible(), let window = CGWindowID(exactly: id) else { throw failed }
            let bound = Sight()
            defer { bound.stop() }
            try await bound.start(window: window, owner: pid)
            let isolated = try await snapshot(bound)
            let frame = try await snapshot(eye)
            let target = try await QuestionImage.read(isolated, window: selected.control, scope: scope)
            let display = try await QuestionImage.read(frame, window: selected.control, scope: scope)
            guard target.crop.size == display.crop.size, target.pixels == display.pixels else {
                throw Problem("Could not verify the entire selection area. Uncover the control and try again.")
            }
            return (frame, try await target.jpeg())
        }
        let (frame, bytes) = try await verifiedCrop()
        _ = try await beforeDispatch { try await inspect(selected.index, since: frame) }
        guard visible() else { throw failed }
        try reserveRequest()
        log("model_request", ["images": 1, "bytes": bytes.count])
        progress?.phase = "Planning arrow keys"
        bar.ready("Planning arrow keys", "DEEPSEEK")
        let prompt = "Current request: \(goal)\nFront app: \(drive.appName)\nNavigate one neighboring position per arrow within the visible surface. No confirmation or submission."
        let stream = Router.stream(prompt: prompt, images: [bytes], fast: providerFast, mode: .selection)
        let reply = try await TaskQuestions.answer(stream, charge: recordReceipt)
        let keys = try SelectionRoute.decode(reply)
        let path = try SelectionRoute.path(keys, boxes: selected.boxes, from: selected.index)
        for key in keys {
            let step = Step("key", key.rawValue)
            guard history.permits(step), !Local.guardStep(step, goal: goal, label: "", app: drive.appName, remote: true)
            else { throw Problem("Use the focused control yourself.") }
        }
        _ = try await inspect(selected.index, since: frame)
        let diagram = Bar.LinePreview(window: selected.window, surface: selected.control,
             paths: zip(path, path.dropFirst()).map { (selected.center($0), selected.center($1)) })
        let detail = """
        Move the selection in \(drive.appName.debugDescription)?
        Check the highlighted path and every key below. Stop can leave a partial selection.
        \(keys.map(\.rawValue).joined(separator: " → "))
        """
        progress?.phase = "Reviewing selection"
        try await confirm(detail, preview: diagram)
        var baseline = try await snapshot(eye)
        guard visible(), baseline.retainsSurface(frame, area: selected.window) else { throw failed }
        progress?.phase = "Moving selection"
        for (i, key) in keys.enumerated() {
            let from = path[i], to = path[i+1]
            bar.action("Moving selection \(i+1) of \(keys.count)")
            let origin = baseline
            try await drive.press(key.rawValue, target: selected.focus, verifySelection: {
                _ = try await inspect(from, since: origin, verifying: to)
                guard !self.drive.possibleStop() else { throw failed }
            })
            try Task.checkCancellation()
            issuedInput = true
            history.applied(Step("key", key.rawValue))
            log("action", ["op": "key", "remote": true])
            let sent = drive.lastDispatch
            var detector = SelectionEvidence()
            while true {
                try Task.checkCancellation()
                guard clockMS() - sent < 520, let next = eye.latest else {
                    throw Problem("Could not verify the selection after the key. Check the result.")
                }
                if try detector.settled(next, from: baseline, since: sent, window: selected.window,
                                        source: selected.boxes[from], destination: selected.boxes[to]) {
                    baseline = try await inspect(to, since: next)
                    break
                }
                try await delay(6)
            }
            progress?.completed += 1
            log("applied", ["op": "key"])
            log("selection_moved", ["duration_ms": clockMS() - sent])
            if i+1 < keys.count { try await drive.waitForPace(since: sent) }
        }
        overlay.reply("Moved the selection \(keys.count) steps. Check the destination.")
    }

    private func planInArea(_ request: WorkArea) async throws {
        try Local.checkSharing(request.goal)
        guard cloud else {
            throw Problem("Choose Connect FRIDAY to share the selected area.", setup: .openRouter)
        }
        guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else {
            throw Problem("Screen and control access are required for the selected area.")
        }
        let pid = drive.activePID
        let eye = sight
        guard let display = eye.latest?.rect, pid > 0, pid != getpid() else {
            throw Problem("Focus the window you want to work in.")
        }
        let capture = QuestionCapture()
        let selected = windowID
        let protected = drive.protectedWindow
        let protectedRect = drive.protectedRect
        let initial = try await beforeDispatch { try await watchWindow(bindDocument: true) }
        guard let scope = request.area(in: initial.bounds), display.contains(scope),
              protectedRect?.contains(scope) != false else {
            throw Problem("Keep the entire selected area visible in the focused window.")
        }
        func current() throws -> Sight.Snapshot? {
            try Task.checkCancellation()
            guard cloud, AXIsProcessTrusted(), CGPreflightScreenCaptureAccess(), !IsSecureEventInputEnabled(),
                  !drive.possibleStop(), eye === sight, eye.error == nil, eye.latest?.rect == display,
                  drive.activePID == pid, drive.frontPID == pid, drive.pausedUntil <= clockMS(),
                  windowID == selected, drive.protectedWindow == protected, drive.protectedRect == protectedRect,
                  capture.source.error == nil else {
                throw Problem("Screen or focus changed. Work in the selected area stopped.")
            }
            let live = capture.source.snapshot
            guard live.map({ $0.frame.rect == initial.bounds }) != false else {
                throw Problem("The observed window moved. No action sent.")
            }
            return live
        }
        func verifyWindow(_ expected: ObservedWindow) async throws -> ObservedWindow {
            let first = try await watchWindow(expected, bindDocument: true)
            let surface = try await QuestionSurface.read(owner: pid, bounds: first.bounds, display: display,
                                                          bound: capture.surface)
            guard selected.map({ $0 == surface.id }) != false, protected.map({ $0 == surface.id }) != false else {
                throw Problem("The selected window changed. No action sent.")
            }
            _ = try current()
            try await capture.bind(surface)
            let next = try await watchWindow(expected, bindDocument: true)
            guard first.matches(next) else { throw Problem("Focus changed. No action sent.") }
            _ = try current()
            return next
        }
        var previous: Sight.Snapshot?
        var clicks = 0
        let readOnly = request.readOnly
        let imageLimit = Guidance.oneImage(request.goal) ? 1 : 8
        for round in 0..<imageLimit {
            try usage.checkRequest()
            progress?.phase = "Reading the selected area"
            bar.ready("Reading the selected area", "WATCHING")
            let expected = try await beforeDispatch { try await verifyWindow(initial) }
            let since = clockMS()
            let baseline: Sight.Snapshot
            while true {
                let now = clockMS()
                guard now <= since + 900 else { throw Problem("Could not read a fresh image of the selected area.") }
                if let live = try current() {
                    guard previous.map(live.follows) != false else {
                        throw Problem("Window capture was interrupted. Check the result.")
                    }
                    if live.frame.fresh(since: since, at: now) {
                        baseline = live
                        break
                    }
                }
                try await delay(12)
            }
            previous = baseline
            let f = baseline.frame
            let cropped = try await QuestionImage.read(f, window: initial.bounds, scope: scope)
            guard let coordinates = cropped.screenArea(width: CVPixelBufferGetWidth(f.buffer),
                                                        height: CVPixelBufferGetHeight(f.buffer), within: scope),
                  scope.contains(coordinates) else { throw Problem("Could not crop the selected area.") }
            let image = try await cropped.validatedJPEG {
                let verified = try await beforeDispatch { try await verifyWindow(expected) }
                guard expected.matches(verified) else { throw Problem("Focus changed. No image shared.") }
            }
            guard let live = try current(), live.follows(baseline),
                  f.shareable(since: since, latest: live.frame, at: clockMS()),
                  live.frame.retainsSurface(f, area: coordinates, exact: true) else {
                // Wait for a stable area without spending a model request.
                continue
            }
            let prompt = """
                Selected area: \(request.label).
                Goal: \(request.goal)
                Clicks since this request began: \(clicks). A click does not prove the result.
                \(readOnly ? "Read only. Respond with SAY. Do not click." : "")
                """
            try reserveRequest()
            progress?.phase = "Waiting for a plan"
            bar.ready("Reading the selected area • Type or speak to steer", "DEEPSEEK")
            log("model_request", ["turn": round, "area": true, "images": 1, "bytes": image.count])
            var reply: [Step] = []
            for try await update in Router.stream(prompt: prompt, images: [image], fast: providerFast, mode: .pane) {
                try Task.checkCancellation()
                if let cost = update.cost { recordReceipt(cost) }
                if let step = update.step {
                    guard WorkArea.acceptsReply(step, at: reply.count) else {
                        throw Problem("Invalid action for the selected area. No action sent.")
                    }
                    reply.append(step)
                }
            }
            guard reply.count == 2, let step = reply.first else {
                throw Problem("Incomplete reply for the selected area. No action sent.")
            }
            let verifyReceiver: @MainActor () async throws -> Void = {
                let target = try await self.beforeDispatch { try await verifyWindow(expected) }
                guard expected.matches(target) else { throw Problem("Focus changed. No action sent.") }
            }
            try await verifyReceiver()
            let verifyPixels: @MainActor () throws -> Void = {
                guard let live = try current(), live.follows(baseline),
                      live.frame.fresh(since: since, at: clockMS()),
                      live.frame.retainsSurface(f, area: coordinates, exact: true) else {
                    throw Problem("The selected area changed. No action sent.")
                }
            }
            if step.op == "say" {
                try verifyPixels()
                try await execute(step, goal: request.goal, remote: true, watchedWindow: expected)
                return
            }
            guard !readOnly else { throw Problem("Guidance only. No click sent.") }
            if let live = try current(), live.follows(baseline),
               f.needsRefresh(for: step, checkInput: true, latest: live.frame, coordinateArea: coordinates) {
                continue
            }
            let point = f.point(step.nums[0], step.nums[1], in: coordinates)
            guard let surface = capture.surface, coordinates.contains(point) else {
                throw Problem("Target is outside the selected area. No click sent.")
            }
            try verifyPixels()
            try await execute(step, goal: request.goal, remote: true, watchedWindow: expected,
                              coordinateArea: coordinates, validatePointerReceiver: verifyReceiver, verifyPointer: {
                guard WindowPointer.number(at: point) == Int(surface.id) else {
                    throw Problem("The observed control is covered. No click sent.")
                }
                try verifyPixels()
            })
            guard lastRemoteClick?.targetChanged == true else {
                throw Problem("Could not verify the control response. Check the result before continuing.")
            }
            clicks += 1
        }
        throw Problem("Reached the selected area observation limit. Check the result before continuing.")
    }

    func plan(goal: String, prior: (json: String, count: Int), correctionOrigin: KeyboardTarget? = nil) async throws {
        try Task.checkCancellation()
        try Local.checkSharing(goal)
        let readOnly = Guidance.readOnly(goal)
        progress?.desktopPlan = true
        progress?.readOnlyPlan = readOnly
        progress?.phase = "Reading the screen"
        guard cloud else {
            throw Problem("Choose Connect FRIDAY in Settings → OpenRouter to share instructions and screen images.", setup: .openRouter)
        }
        try usage.checkRequest()
        guard goal.utf8.count <= 5000 else { throw Problem("Keep requests under 5,000 bytes.") }
        bar.ready("Reading the screen", "WATCHING")
        let captureSource = sight
        let revision = generation
        _ = try await frame()
        guard sight === captureSource, let identity = captureSource.snapshot?.capture else {
            throw Problem("No current screen observation.")
        }
        func capture() throws -> Sight.Snapshot {
            try Task.checkCancellation()
            guard revision == generation, sight === captureSource,
                  let now = captureSource.snapshot, now.capture == identity else {
                throw Problem("Screen capture was interrupted. Check the result before continuing.")
            }
            return now
        }
        drive.validatePlanCapture = { _ = try capture() }
        defer { if revision == generation { drive.validatePlanCapture = nil } }
        var executed = [String]()
        var priorFrame: (image: Data, number: Int, window: ObservedWindow)?
        let begin = clockMS()
        // A previous frame is useful for a comparison, but can mislead a
        // model when only the newest state is requested after a transition.
        let currentOnly = Guidance.latestOnly(goal)
        let hidePastClicks = Guidance.excludesHistory(goal)
        let explicitScroll = Local.explicitScroll(goal)
        var changes = 0
        var retries = 0
        var reformatPlan = false
        // Count requested transitions locally even while network inference would be pending.
        var watched = WatchedImages(latestOnly: currentOnly, sequence: shareSequence)
        var watchedWindow: ObservedWindow?
        // Re-observation and transport retries are still the same request.
        // A pointer move cannot authorize a change of window or field.
        var pendingSource: ObservedWindow?
        // The first-field check can expire after a write. Its document
        // scope survives until an explicit, verified app navigation.
        var continuationWindow: ObservedWindow?
        // Keep the verified field across streamed keystrokes and re-observation,
        // never across requests. Recheck its full identity before each edit.
        var boundEditor: AX.Editor?
        var lastObserved: Frame?
        var observedFocus: (field: CGRect, area: CGRect)?
        var clickView: (dispatch: Double, capture: Sight.Snapshot, window: ObservedWindow, area: CGRect)?
        if let watch = WatchRequest(goal) {
            let result = try await observe(watch, latestOnly: currentOnly, readOnly: readOnly,
                                           planFrame: { try capture().frame })
            watched = result.history
            watchedWindow = result.window
            lastObserved = result.last
            changes = watch.count
        }
        let oneImage = Guidance.oneImage(goal)
        for turn in 0..<12 {
            _ = try capture()
            if oneImage && turn > 0 {
                throw Problem("You limited this task to one image. Check the result before another request.")
            }
            progress?.phase = "Reading the screen"
            bar.ready("Reading the screen", "WATCHING")
            try usage.checkRequest()
            let eye = sight
            let verification = clickView
            guard cloud, CGPreflightScreenCaptureAccess() else {
                throw Problem("Screen access changed. Please check Settings.", setup: .screen)
            }
            let pid = drive.activePID
            guard pid == drive.frontPID else { throw Problem("The active app changed. Please try again.") }
            guard !Local.forbiddenApp(drive.appName) else { throw Problem("Take over in this protected app.") }
            guard !IsSecureEventInputEnabled() else { throw Problem("Fill in the secure field yourself.") }
            // Bind the image to the current document, including across encoding
            // and reviews. With screen-only access there is no verified target
            // to carry forward, and no authorization to post desktop input.
            let trusted = AXIsProcessTrusted()
            let expected = verification?.window ?? watchedWindow ?? pendingSource ?? continuationWindow
            guard trusted || expected == nil else {
                throw Problem("Control access changed.")
            }
            let source = trusted ? try await watchWindow(expected, checkEditor: true, captureWebDocument: true) : nil
            if turn == 0, let correctionOrigin, source.map({ correctionOrigin.permits($0.keyboard) }) != true {
                throw Problem("Focus changed. No correction sent.")
            }
            if let boundEditor, source.map({ boundEditor.keyboard.permits($0.keyboard) }) != true {
                throw Problem("The named field lost focus. Check the window before continuing.")
            }
            if let pendingSource, source.map(pendingSource.matches) != true {
                throw Problem("Focus changed before the next observation. Please try again.")
            }
            pendingSource = source
            continuationWindow = source
            let freshSince = lastObserved == nil ? clockMS() : begin
            let f: Frame
            if let lastObserved { f = lastObserved } else { f = try await frame(freshSince: freshSince) }
            guard ClickObservation.canReplan(using: f, after: verification?.dispatch),
                  verification.map({ $0.capture.frame.reference.permits(f) }) != false else {
                throw Problem("No fresh view of the click result. Check the window before continuing.")
            }
            // Retain the capture generation of the pixels sent to the planner.
            // A reply-time frame cannot replace the source of this proposal.
            let witnessed = try capture()
            let planCapture = f.reference.sameImage(witnessed.frame) ? witnessed : nil
            let image = await Task.detached(priority: .userInitiated) { f.jpeg() }.value
            guard let image else { throw Problem("Could not prepare the screen image.") }
            let editing = source?.editing == true
            // The local duplicate-click guard remains active either way.
            let misses = hidePastClicks ? (points: "", count: 0) : missedClicks.prompt(pid: pid, rect: f.rect)
            let feedback = lastRemoteClick.map {
                $0.targetChanged ? "Screen changed after click. Check the requested outcome." :
                    "No lasting target response after click. Do not retry that point or claim success. Use a different verified control or report the obstacle."
            } ?? ""
            let observation = watched.sampleTimes.isEmpty
                ? "Observed distinct changes during WATCH: \(changes)."
                : "Timed observation complete. Use the attached views. Do not wait for the same interval again."
            let pointerLimits: String
            if let source, !WindowPointer.aligned(source.bounds, at: CGPoint(x: source.bounds.midX, y: source.bounds.midY)) {
                pointerLimits = "This window does not support raw pointer movement, right clicks, double clicks or canvas drags. Use a native named control, keyboard navigation, or SCROLL with a point inside the pane when appropriate."
            } else { pointerLimits = "" }
            let prompt = """
                \(feedback)
                \(pointerLimits)
                \(explicitScroll.map { "The user specified one scroll of \($0.pixels) pixels. Use that exact signed distance." } ?? "")
                \(reformatPlan ? "The last response failed action parsing and sent no input. Re-read this view for the original request. Start each line with one listed action verb and its arguments. Finish with LOOK, WATCH or DONE. Do not add headings, formatting or prose outside SAY." : "")
                Keyboard focus describes which field receives typing. It is unrelated to macOS Focus or Do Not Disturb. Never infer those modes from keyboard focus or assume they prevent navigation.
                Preferences: \(preferences.prefix(1000))
                Only the current request authorises new actions. Never retry earlier failed actions in response to feedback. Use HIT for unique visible labels. Tabs, links and channels are controls inside the current app, not applications to OPEN.
                \(history.instructions(prior: prior.json, blocked: misses.points, editing: editing))
                Current request: \(goal)
                Front app: \(drive.appName). Steps issued this request (not proof of success): \(executed.suffix(18).joined(separator:" | ").suffix(2500))
                Real elapsed time on this request: \(Int(clockMS()-begin)) ms. \(observation) Check status text near buttons, not only button titles.
                If the local observer has already seen the requested count of changes, act on the current image immediately. Do not wait again.
                \(readOnly ? "Guidance only. Use SAY or visual annotations. No desktop input is authorized." : "")
                \(watched.prompt) Respond with actions only.
                """
            var pictures = [image]
            try await beforeDispatch {
                if let source {
                    let check = try await watchWindow(source)
                    guard source.matches(check) else { throw Problem("Focus changed. No image shared.") }
                    if let observedFocus, let field = check.keyboard.field {
                        let visible = await Task.detached(priority: .userInitiated) { AX.frame(field) == observedFocus.field }.value
                        guard visible else { throw Problem("The focused field moved. No image shared.") }
                    }
                }
            }
            if lastObserved != nil {
                guard shareSequence || watched.earlier.count <= 1 else {
                    throw Problem("Sharing preferences changed. Observation stopped.")
                }
                pictures = watched.earlier + pictures
            } else if let previous = priorFrame, let source, f.number != previous.number,
                      source.matches(previous.window), !currentOnly {
                pictures.insert(previous.image, at: 0)
            }
            priorFrame = currentOnly ? nil : source.map { (image, f.number, $0) }
            let outgoing = try capture()
            guard cloud, drive.frontPID == pid, drive.activePID == pid, trusted == AXIsProcessTrusted(),
                  CGPreflightScreenCaptureAccess(), !IsSecureEventInputEnabled(),
                  eye === sight, eye.error == nil, f.shareable(since: freshSince, latest: outgoing.frame, at: clockMS()),
                  verification.map({ outgoing.follows($0.capture) }) != false else {
                throw Problem("Screen or focus changed. Please try again.")
            }
            if let observedFocus, !f.reference.sameImage(outgoing.frame),
               !outgoing.frame.retainsSurface(f, area: observedFocus.area, exact: true) {
                throw Problem("The focused field changed before the new observation could be shared.")
            }
            try reserveRequest()
            observedFocus = nil
            let labels = lastObserved == nil ? [] : watched.captions(changes: changes)
            let updates = Router.stream(prompt: prompt, images: pictures, fast: providerFast, captions: labels)
            reformatPlan = false
            clickView = nil
            progress?.phase = "Waiting for a plan"
            log(
                "model_request",
                ["turn": turn, "images": pictures.count, "frame": f.number, "age_ms": f.ms.isFinite ? clockMS() - f.ms : -1,
                 "bytes": pictures.reduce(0) { $0 + $1.count }, "history_turns": prior.count, "blocked_points": misses.count,
                 "prompt_bytes": prompt.utf8.count])
            bar.ready("Reading the screen • Type or speak to steer", "DEEPSEEK")
            var refresh = false
            var complete = false
            var seen = false
            var lastDispatch: Double?
            var tabSent = false
            var tabOrigin: (window: ObservedWindow, before: Frame)?
            let start = clockMS()
            // Do not paint a reply to an old document over a new one. Once a
            // request has left the app, keep accepting its usage receipt even
            // if none of the answer or actions can be used.
            @discardableResult func validateSource(exact: Bool) async throws -> ObservedWindow? {
                var target: ObservedWindow?
                if let source {
                    let current = try await watchWindow(source)
                    target = current
                    let receiver = selectedTarget ?? boundEditor?.keyboard
                    guard !exact || (receiver?.permits(current.keyboard) ?? source.matches(current)) else {
                        throw Problem("Focus changed. Check the current window.")
                    }
                }
                let current = try capture()
                guard cloud, eye === sight, eye.error == nil, drive.activePID == pid, drive.frontPID == pid,
                      !IsSecureEventInputEnabled(), CGPreflightScreenCaptureAccess(),
                      trusted == AXIsProcessTrusted(), current.frame.fresh(since: -.infinity, at: clockMS())
                else { throw Problem("Screen or focus changed. Please try again.") }
                if let verification, lastDispatch == nil {
                    guard current.follows(verification.capture),
                          current.frame.retainsSurface(f, area: verification.area, exact: true) else {
                        throw Problem("The click result changed again. Check the current window.")
                    }
                }
                return target
            }
            var staleReply = false
            do {
                for try await update in updates {
                    try Task.checkCancellation()
                    if let provider = update.provider {
                        log("provider", ["name": provider, "ttft_ms": clockMS() - start])
                    }
                    if let cost = update.cost { recordReceipt(cost) }
                    guard !staleReply, !refresh, !complete else { continue }
                    do { _ = try capture() }
                    catch is Problem {
                        staleReply = true
                        overlay.dismissReply()
                        continue
                    }
                    if update.hasPreview {
                        guard readOnly, verification == nil else { continue }
                        do { try await validateSource(exact: pendingSource != nil) }
                        catch is Problem {
                            try Task.checkCancellation()
                            staleReply = true
                            overlay.dismissReply()
                            continue
                        }
                        // Read after validation so updates arriving during
                        // a slow focus check need no extra round trips.
                        guard let text = update.preview, !text.isEmpty else { continue }
                        overlay.reply(text)
                        if !seen {
                            log("preview", ["duration_ms": clockMS() - start])
                            seen = true
                        }
                    }
                    guard let proposed = update.step else { continue }
                    let a = try Local.applyExplicitScroll(proposed, request: explicitScroll)
                    if explicitScroll != nil, a.op == "scroll", executed.contains(where: { $0.hasPrefix("scroll ") }) {
                        throw Problem("The requested scroll already moved the pane. Check the result before scrolling again.")
                    }
                    if !seen {
                        log("first_plan", ["duration_ms": clockMS() - start])
                        seen = true
                    }
                    if tracing { log("planned", ["step": a.description]) }
                    if audit.recording { log("proposed", ["op": a.op]) }
                    if a.writes && readOnly {
                        throw Problem("Guidance mode prevents changes. Ask explicitly to act.")
                    }
                    if a.writes && source == nil {
                        throw Problem("No verified window for desktop control.", setup: .control)
                    }
                    var target: ObservedWindow?
                    if a.op != "look" && (a.op != "done" || verification != nil) {
                        target = try await validateSource(exact: pendingSource != nil || a.keyboard)
                    }
                    if a.positionedPointer, pendingSource == nil, let sent = lastDispatch,
                       (eye.latest?.latestObservationMS ?? -.infinity) <= sent {
                        // Give the running capture a short chance to catch up
                        // before spending a new request on an unchanged view.
                        let deadline = clockMS() + 80
                        repeat { try await delay(8) }
                        while clockMS() < deadline && (eye.latest?.latestObservationMS ?? -.infinity) <= sent
                        target = try await validateSource(exact: false)
                    }
                    let latest = eye.latest
                    if f.needsRefresh(for: a, checkInput: pendingSource != nil, latest: latest, after: lastDispatch) {
                        log("stale_frame", ["observed": f.number, "new": latest?.number ?? 0])
                        refresh = true
                        continue
                    }
                    switch a.op {
                    case "look": refresh = true
                    case "watch":
                        progress?.phase = "Watching for changes"
                        let deadline = clockMS() + Double(a.nums[0]) * 1000
                        while clockMS() < deadline {
                            try await delay(45)
                            let now = try capture().frame
                            if now.pixelChange(from: f) == true {
                                changes += 1
                                log("scene_change", ["frame": now.number])
                                break
                            }
                        }
                        refresh = true
                    case "done": complete = true
                    default:
                        let started = clockMS()
                        let verifyPointer: (@MainActor () throws -> Void)?
                        if a.positionedPointer, let latest {
                            verifyPointer = {
                                let current = try capture().frame
                                guard self.cloud, self.sight === eye,
                                      latest.reference.permits(current), current.fresh(since: -.infinity, at: clockMS()),
                                      f.retainsPointerTarget(for: a, in: current) else {
                                    throw Problem("The planned pointer target changed. No pointer action sent.")
                                }
                            }
                        } else {
                            verifyPointer = nil
                        }
                        var editorKey: PlannedEditorKey?
                        if a.op == "key", !KeyStroke.selectsAll(a.arg), windowID == nil,
                           pendingSource != nil, lastDispatch == nil, lastObserved == nil, let source,
                           source.editing, source.keyboard.document.identified || source.webDocument != nil {
                            editorKey = PlannedEditorKey(capture: planCapture)
                        }
                        let observeClick = ["click", "hit"].contains(a.op) && !oneImage
                        var clickWindow = observeClick ? target : nil
                        if let initial = clickWindow, !initial.keyboard.document.identified, initial.webDocument == nil {
                            let identified = try? await watchWindow(bindDocument: true)
                            try Task.checkCancellation()
                            clickWindow = identified.flatMap {
                                CFEqual($0.element, initial.element) && $0.bounds == initial.bounds &&
                                    initial.keyboard.permits($0.keyboard) ? $0 : nil
                            }
                        }
                        let beforeAction = clickWindow == nil ? nil : eye.snapshot
                        let recheckClick: (@MainActor () async throws -> Void)? = clickWindow.map { window in
                            { _ = try await self.watchWindow(window) }
                        }
                        let key = ["key", "hold"].contains(a.op) ? (try? KeyStroke(a.arg, layout: { nil })) : nil
                        if a.op == "key", key?.traversesFocus == true, !oneImage, watchedWindow == nil,
                           windowID == nil, drive.protectedWindow == nil, drive.protectedPID == nil,
                           let target, target.keyboard.document.identified || target.webDocument != nil {
                            tabOrigin = (target, try capture().frame)
                        }
                        let focused = try await execute(a, goal: goal, remote: true, watchedWindow: clickWindow ?? target,
                            boundEditor: a.keyboard ? boundEditor : nil, editorKey: editorKey,
                            validatePointerReceiver: recheckClick,
                            clickObservationWindow: clickWindow,
                            verifyPointer: verifyPointer)
                        if a.writes {
                            if !a.keyboard && a.op != "move" && a.op != "scroll" { boundEditor = focused }
                            lastDispatch = max(started, drive.lastDispatch)
                            if a.op != "move" { pendingSource = nil }
                            if a.navigates, drive.activePID != pid { continuationWindow = nil }
                        }
                        executed.append(a.description)
                        if key?.isTab == true {
                            tabSent = true
                            refresh = true
                        }
                        if a.op == "menu" { refresh = true }
                        if ["click", "hit"].contains(a.op), let outcome = lastRemoteClick {
                            guard outcome.targetChanged else {
                                throw Problem("The clicked control didn’t visibly change. Check the result before continuing.")
                            }
                            // A visual reaction only means the app changed. Discard the
                            // rest of this plan, including any prediction of success.
                            guard !oneImage else {
                                throw Problem("You limited this task to one image. Check the click result in the app.")
                            }
                            guard let clickWindow, let area = outcome.responseArea, let dispatch = lastDispatch,
                                  let beforeAction, let after = eye.snapshot,
                                  after.follows(beforeAction),
                                  ClickObservation.canReplan(using: after.frame, after: dispatch) else {
                                throw Problem("No fresh view of the click result. Check the window before continuing.")
                            }
                            clickView = (dispatch, after, clickWindow, area)
                            refresh = true
                        }
                    }
                }
            } catch {
                let format = error is Router.DesktopPlanFormat
                let code = (error as? URLError)?.code
                let network = code.map {
                    [.networkConnectionLost, .timedOut, .cannotConnectToHost, .notConnectedToInternet].contains($0)
                } == true
                guard !oneImage, !staleReply, executed.isEmpty, !issuedInput, retries == 0, format || network && !seen
                else { throw error }
                try Task.checkCancellation()
                try usage.checkRequest()
                retries += 1
                priorFrame = nil
                reformatPlan = format
                if format {
                    log("plan_format_retry", [:])
                    overlay.dismissReply()
                    bar.ready("Checking a fresh plan…", "DEEPSEEK")
                } else {
                    if let code { log("transport_retry", ["code": code.rawValue]) }
                    bar.ready("Retrying the current observation…", "DEEPSEEK")
                    try await delay(200)
                }
                continue
            }
            _ = try capture()
            guard !staleReply else { throw Problem("The screen or document changed. Ask again in the current window.") }
            if complete || !refresh {
                if lastRemoteClick?.targetChanged == false {
                    throw Problem("I couldn’t verify that the click changed its target. Check the result before retrying.")
                }
                return
            }
            // A transport retry keeps the same evidence. A successful turn
            // can request a new view, still restricted to the original window.
            watched = WatchedImages(latestOnly: true, sequence: false)
            lastObserved = nil
            if tabSent {
                guard let tabOrigin, let lastDispatch else {
                    throw Problem("Tab was sent. Check the focused control before continuing.")
                }
                progress?.phase = "Verifying keyboard focus"
                let next = try await focusAfterTab(from: tabOrigin.window, before: tabOrigin.before, sent: lastDispatch) {
                    try capture().frame
                }
                pendingSource = next.window
                continuationWindow = next.window
                boundEditor = nil
                priorFrame = nil
                lastObserved = next.view
                observedFocus = (next.field, next.area)
                continue
            }
            if let lastDispatch {
                // A static window can send one changed frame during input and then go idle.
                // Only compare each new frame once. An unchanged view cannot confirm progress.
                // Count the normal action pacing toward the compositor settle interval.
                let settle = lastDispatch + 52 - clockMS()
                if settle > 0 { try await delay(Int(settle.rounded(.up))) }
                let deadline = clockMS() + 300
                var checked = f.number
                var changed = false
                repeat {
                    let now = try capture().frame
                    if now.number != checked {
                        checked = now.number
                        changed = await Task.detached(priority: .userInitiated) {
                            now.confirmsChange(from: f, after: lastDispatch)
                        }.value
                        try Task.checkCancellation()
                        if changed { break }
                    }
                    try await delay(10)
                } while clockMS() < deadline
                guard changed else {
                    throw Problem("No visible update after the last action. Check the result before continuing.")
                }
            } else if try capture().frame.number == f.number {
                try await delay(120)
            }
        }
        throw Problem("Reached the 12-observation limit. Check the result before continuing.")
    }
    private var reviewApproved: Bool { allowed && !drive.possibleStop() }

    func confirm(_ description: String, preview: Bar.LinePreview? = nil, deadline: Double? = nil) async throws {
        try Task.checkCancellation()
        try ArrowLoop.checkDeadline(deadline)
        log("review_required", ["action": tracing ? description : ""])
        questions.cancel()
        waiting = true
        allowed = false
        defer {
            if !Task.isCancelled {
                bar.review(false)
                waiting = false
            }
        }
        bar.ready("Review this step", "HOLD")
        overlay.dismissReply()
        try bar.showReview(description, preview: preview)
        try await delay(2000)
        try Task.checkCancellation()
        try ArrowLoop.checkDeadline(deadline)
        bar.review(true)
        for _ in 0..<1200 {
            try Task.checkCancellation()
            try ArrowLoop.checkDeadline(deadline)
            guard bar.reviewVisible else { throw Problem("Review closed. No action taken.") }
            // Keep monitoring the review until speech confirms or
            // withdraws a possible Stop, even if approval just arrived.
            if reviewApproved {
                log("review_approved")
                allowed = false
                return
            }
            try await delay(25)
        }
        throw Problem("Review expired. No action taken.")
    }
    private func dismissApps() {
        guard appOptions > 0 else { return }
        appOptions = 0
        appRequest = nil
        appAnswer = nil
        bar.dismissApps()
    }

    private func choose(_ labels: [String], prompt: String, step: Step? = nil) async throws -> Int {
        guard !labels.isEmpty, labels.count <= 9, Set(labels).count == labels.count else {
            throw Problem("Several matches. Focus the intended window yourself.")
        }
        questions.cancel()
        log("choice_requested", ["count": labels.count])
        appRequest = step
        appOptions = labels.count
        defer { if !Task.isCancelled { dismissApps() } }
        bar.ready(prompt, "CHOOSE")
        try bar.showApps(labels)
        for _ in 0..<1200 {
            try Task.checkCancellation()
            guard drive.frontPID == drive.activePID else { throw Problem("Focus changed. Please try again.") }
            if let index = appAnswer { return index }
            try await delay(25)
        }
        throw Problem("Choice expired. No action taken.")
    }

    private func open(_ step: Step, remote: Bool, alternative: String?) async throws {
        guard drive.protectedPID == nil else { throw Problem("This app is outside the allowed scope.") }
        let original = drive.activePID
        let copies = try await AppResolver.candidates(step, alternative: alternative)
        try Task.checkCancellation()
        var index = 0
        if copies.count > 1 || alternative != nil {
            let prompt = alternative == nil ? "Which \(step.arg)? Choose a number." : "Check the app name. Choose or cancel."
            index = try await choose(copies.map(\.label), prompt: prompt, step: step)
        }
        bar.action(step.activity)
        let pid = try await AppNavigation(beforeInput: drive.checkInputDispatch).open(copies[index], from: original)
        try Task.checkCancellation()
        drive.activePID = pid
        if bar.panel.isVisible, NSScreen.screens.count > 1,
            let screen = DesktopWindow.focusedScreen(pid), screen.takeoffID != selectedScreen.takeoffID {
            guard !remote else { throw Problem("The app is on another display. Choose it in FRIDAY first.") }
            selectScreen(screen)
        }
    }

    private func navigate(_ request: DisplayRequest) async throws {
        guard drive.protectedPID == nil, windowID == nil else { throw Problem("Stay in the selected window.") }
        let screens = NSScreen.screens
        func screen(_ number: Int) throws -> NSScreen {
            guard number > 0, number <= screens.count else {
                throw Problem("Choose a display from 1 to \(screens.count).")
            }
            return screens[number - 1]
        }
        switch request {
        case .select(let number):
            selectScreen(try screen(number))
        case .windows(let number, let query):
            let target = try number.map { try screen($0).takeoffID }
            guard CGPreflightScreenCaptureAccess() else { throw Problem("Allow Screen Recording.", setup: .screen) }
            let windows = DesktopWindow.visible().filter { window in
                guard target == nil || target == window.display else { return false }
                guard let query else { return true }
                return ([window.name, window.title] + window.app.names).contains { $0.canonical == query }
            }
            guard !windows.isEmpty else { throw Problem("No matching visible window. Check the display or Space.") }
            var index = 0
            if query == nil || windows.count > 1 {
                while true {
                    let more = windows.count - index > 9
                    let page = windows.dropFirst(index).prefix(more ? 8 : 9)
                    var labels = page.enumerated().map { offset, window in
                        let n = screens.firstIndex { $0.takeoffID == window.display }.map { $0 + 1 } ?? 0
                        let title = window.title.isEmpty ? "Window \(index + offset + 1)" : window.title
                        return "Display \(n) · \(window.name) · \(title)"
                    }
                    // Quartz returns windows in front-to-back order, even for identical titles.
                    for group in Dictionary(grouping: labels.indices, by: { labels[$0] }).values where group.count > 1 {
                        for (offset, i) in group.enumerated() {
                            labels[i] += " · \(offset + 1) of \(group.count)"
                        }
                    }
                    if more { labels.append("More windows…") }
                    let selected = try await choose(labels, prompt: "Choose a window by number")
                    index += selected
                    if !more || selected != 8 { break }
                }
            }
            bar.action("Switching")
            let window = windows[index]
            let pid = try await window.focus(from: drive.activePID, navigation: AppNavigation(beforeInput: drive.checkInputDispatch))
            try Task.checkCancellation()
            guard let destination = NSScreen.screens.first(where: { $0.takeoffID == window.display }) else {
                throw Problem("Display disconnected.")
            }
            drive.activePID = pid
            selectScreen(destination)
        }
    }
    /// Wait for an in-flight post to settle, then keep a receipt for exactly
    /// what the receiving editor showed before the proposal and before review.
    private func proposeRevision(_ request: DraftRevision, of source: Draft?) async throws {
        guard cloud else {
            throw Problem("Choose Connect FRIDAY in Settings → OpenRouter to revise a draft.", setup: .openRouter)
        }
        try usage.checkRequest()
        let prior = source?.delivered ?? ""
        guard let source, source.pid == drive.activePID, source.target.window != nil, source.role == kAXTextAreaRole,
              let editor = source.editor, !Local.sensitiveInput(editor.label, field: true),
              sequence == nil, !Local.forbiddenApp(drive.appName), !prior.isEmpty,
              let cursor = source.insertion else {
            throw Problem("Return to a plain-text draft FRIDAY started in an empty editor.")
        }
        try source.target.requireDraftWindow()
        let prompt = try request.prompt(source.original)
        func verify() async throws {
            // The same AX node can be reused with a new label or subrole.
            // Match the original editor first, then its text and insertion point.
            _ = try await drive.focus(matching: source.target, editor: editor, progress: EditProgress(cursor))
            try Task.checkCancellation()
            guard cloud, drive.activePID == source.pid else {
                throw Problem("Draft or sharing changed. Nothing was replaced.")
            }
        }
        if source.inFlight { try await delay(45) }
        try await verify()
        let disclosure = """
            Share this instruction and FRIDAY’s entire planned draft with DeepSeek via OpenRouter?
            This can include text not yet typed. No screen image. A separate review is required before changing the editor.

            Instruction
            \(request.request.debugDescription)

            Draft
            \(source.original.debugDescription)
            """
        try await confirm(disclosure)
        try await beforeDispatch(verify)
        bar.ready("Revising draft", "DEEPSEEK")
        try reserveRequest()
        log("model_request", ["images": 0, "bytes": prompt.utf8.count])
        var reply = [Step]()
        for try await update in Router.stream(prompt: prompt, images: [], fast: providerFast, mode: .revision) {
            try Task.checkCancellation()
            if let cost = update.cost { recordReceipt(cost) }
            if let step = update.step { reply.append(step) }
        }
        let replacement = try DraftRevision.replacement(reply)
        try await verify()
        if replacement == prior {
            if source.inFlight { try await revise(source, replacement: prior, reviewed: prior) }
            overlay.reply("The proposed draft is unchanged.")
            return
        }
        let review = """
            Replace FRIDAY’s draft in \(drive.appName.debugDescription)?
            Current text
            \(prior.debugDescription)

            Proposed text
            \(replacement.debugDescription)
            """
        try await confirm(review)
        try await verify()
        try await revise(source, replacement: replacement, reviewed: prior)
    }

    private func revise(_ source: Draft, replacement: String, preserving heading: String = "",
                        reviewed: String? = nil) async throws {
        try source.target.requireDraftWindow()
        // Let any key event posted before the steering signal finish delivery.
        if reviewed == nil { try await delay(45) }
        try drive.check()
        let visible = await Task.detached { source.content() }.value
        try Task.checkCancellation()
        guard let visible, visible == source.delivered, let insertion = source.insertion,
              reviewed == nil || (reviewed == visible && cloud),
              draftBodyRange(in: visible, original: source.pendingSelection?.text ?? source.original, header: heading,
                             inFlight: source.inFlight, retained: source.retainedSuffix) != nil else {
            throw Problem("The heading or draft changed. Check the document before continuing.")
        }
        if visible == replacement && !source.inFlight { return }
        try drive.check()
        guard let entry = source.editor, entry.role == kAXTextAreaRole,
              !Local.sensitiveInput(entry.label, field: true) else {
            throw Problem("Check the draft’s original text area before continuing.")
        }
        let receiver = try await drive.focus(matching: source.target, editor: entry, progress: EditProgress(insertion))
        try drive.check()
        func finish(_ pending: Draft, _ actual: String, _ receipt: EditCursor) async throws {
            // Store the confirmed selection before another instruction can
            // interrupt the final focus check. Do not replay unchanged text.
            let complete = try await pending.completed(in: actual, at: receipt) { range in
                try await pending.select(range, in: actual, expecting: receipt, on: drive)
            }
            try drive.check()
            if !receipt.isAtEnd(of: actual) {
                guard let end = complete.insertion else { throw Problem("Could not verify the revised draft.") }
                draft = complete
                draft?.sentPrefix = actual
                _ = try await drive.focus(matching: receiver, editor: entry, progress: EditProgress(end))
                try Task.checkCancellation()
            }
            draft = complete
        }
        if visible == replacement {
            try await finish(source, visible, insertion)
            return
        }
        let change = DraftRevision.edit(visible: visible, replacement: replacement, preserving: heading)
        guard change.header.hasPrefix(heading), !change.body.isEmpty, change.text == replacement, change.text.utf8.count <= 5000,
              let range = change.range(in: visible) else {
            throw Problem("Could not verify the changed text. Nothing was replaced.")
        }
        let cursor = try await source.select(range, in: visible, expecting: insertion, on: drive)
        try drive.check()
        draft = Draft(pid: source.pid, original: change.text, target: source.target, editor: entry,
                      sentPrefix: change.header, retainedSuffix: change.suffix,
                      pendingSelection: (visible, cursor), localFormatting: source.localFormatting)
        log("revision_begin", ["preserved_utf16": change.header.utf16.count, "retained_utf16": change.suffix.utf16.count])
        try await drive.type(change.body, target: receiver, editor: entry, cursor: cursor, posted: {
            self.draft?.posted($0)
        })
        for _ in 0..<15 {
            try await delay(16)
            try drive.check()
            let actual = await Task.detached { source.content() }.value
            try Task.checkCancellation()
            if let actual, actual == change.text {
                guard let pending = draft, let receipt = pending.insertion else {
                    throw Problem("Could not verify the revised draft.")
                }
                _ = try await drive.focus(matching: receiver, editor: entry, progress: EditProgress(receipt))
                try drive.check()
                try await finish(pending, actual, receipt)
                history.observe("Revised draft verified")
                log("revision_verified", ["utf16": change.text.utf16.count])
                return
            }
        }
        throw Problem("The editor did not confirm the requested draft. Check the result.")
    }

    // Raw delivery stops the action before observeClick runs. Keep only the
    // same short-lived duplicate guard, never a claim that the click worked.
    private func directedReceipt(at point: CGPoint, pid: pid_t, protected: Bool,
                                 local: Bool = false) -> (@MainActor () -> Void)? {
        guard protected else { return nil }
        return { [self] in
            let receipt = ClickObservation(unconfirmedAt: point, pid: pid)
            if local { localMissedClicks.remember(receipt) }
            else { missedClicks.remember(receipt) }
        }
    }

    private func blocksLocalClick(_ step: Step, at point: CGPoint, pid: pid_t) -> Bool {
        ["hit", "click", "double", "right"].contains(step.op) &&
            localMissedClicks.recent(pid: pid).contains { $0.blocks(point, pid: pid) }
    }

    private func observeClick(_ point: CGPoint, pid: pid_t, before: Sight.Snapshot, target: CGRect? = nil,
                              verifyLocal: (@MainActor () async throws -> Void)? = nil) async throws -> ClickObservation {
        let sent = drive.lastDispatch
        let deadline = clockMS() + 450
        let stream = sight
        let baseline = before.frame
        var previous = before
        func snapshot() throws -> Sight.Snapshot {
            guard stream === sight, drive.frontPID == pid, let current = stream.snapshot,
                  current.follows(previous) else {
                throw Problem("The active app or screen changed after the click. Check the result.")
            }
            previous = current
            return current
        }
        var response = ClickObservation.Response()
        repeat {
            try await delay(16)
            let next = try snapshot().frame, now = clockMS()
            if let last = response.latest, last.reference.sameImage(next),
               last.latestObservationMS == next.latestObservationMS { continue }
            response = await Task.detached(priority: .userInitiated) { [response] in
                var current = response
                current.observe(next, before: baseline, point: point, sent: sent, now: now, target: target)
                return current
            }.value
            try Task.checkCancellation()
            if response.settled, response.current(try snapshot().frame, sent: sent, now: clockMS()) { break }
        } while clockMS() < deadline
        var evidence = await Task.detached(priority: .userInitiated) { [response] in
            ClickObservation(pid: pid, point: point, before: baseline, after: response.latest ?? baseline,
                             settled: response.settled, area: response.evidenceArea)
        }.value
        try Task.checkCancellation()
        if let verifyLocal, evidence.targetChanged { try await verifyLocal() }
        let current = try snapshot().frame
        // The stream can advance while the final comparison runs off the main actor.
        if evidence.targetChanged && !response.current(current, sent: sent, now: clockMS()) {
            evidence = ClickObservation(pid: pid, point: point, before: baseline, after: baseline)
        }
        if verifyLocal != nil { return evidence }
        lastRemoteClick = evidence
        missedClicks.remember(evidence)
        history.observe(evidence.targetChanged ? "Click target changed; verify destination" :
            evidence.screenChanged ? "No lasting target response after click" : "No visible change after click")
        log("click_observed", ["target_changed": evidence.targetChanged,
                               "screen_changed": evidence.screenChanged, "frame": response.latest?.number ?? baseline.number])
        return evidence
    }

    struct PlannedEditorKey {
        // The requirement survives a simultaneous change to the capture source.
        let capture: Sight.Snapshot?
    }

    private struct ReviewedField {
        let editor: AX.Editor
        let field: CGRect
        let surface: QuestionSurface
        let selection: NSRange?
        let webDocument: WebDocument?

        func matches(_ next: Self) -> Bool {
            surface == next.surface && field == next.field && editor.matches(next.editor)
                && webDocument == next.webDocument
        }
    }

    // A reviewed key must still address the original editor. Retain neither
    // typed contents nor a document URL.
    private func reviewedField(_ target: KeyboardTarget, pid: pid_t, display: CGRect,
                               named: AX.PointerTarget? = nil,
                               previous: ReviewedField? = nil) async -> ReviewedField? {
        guard target.document != .invalid, !target.secure,
              let window = target.window, let field = target.field else { return nil }
        let existing: QuestionSurface?
        if let previous {
            // The bound window is known on a recheck. Read its stacking
            // before the final Accessibility field and document check.
            guard let live = try? await QuestionSurface.read(owner: pid, bounds: previous.surface.bounds,
                       display: display), live == previous.surface else { return nil }
            existing = live
        } else {
            existing = nil
        }
        let expectedName = previous?.editor.named ?? named
        let readCaret = previous == nil || previous?.selection != nil
        let readPage = previous == nil || previous?.webDocument != nil || !target.document.identified
        let result = await Task.detached(priority: .userInitiated) {
            () -> (CGRect, CGRect, AX.Editor, NSRange?, WebDocument?)? in
            guard let bounds = AX.frame(window), (existing?.bounds ?? bounds) == bounds,
                  let box = AX.frame(field), bounds.contains(box),
                  AX.value(window, kAXModalAttribute) as? Bool == false,
                  AX.value(field, kAXFocusedAttribute) as? Bool == true,
                  AX.value(field, kAXEnabledAttribute) as? Bool == true,
                  let host = AX.value(field, kAXWindowAttribute), CFGetTypeID(host) == AXUIElementGetTypeID(),
                  CFEqual(host, window),
                  let editor = try? AX.Editor.read(target, named: expectedName, pid: pid),
                  AX.textRole(editor.role) else { return nil }
            let caret = readCaret ? SelectionValues.range(AX.value(field, kAXSelectedTextRangeAttribute)) : nil
            let webDocument = readPage ? WebDocument.read(target, pid: pid) : nil
            guard target.document.identified || webDocument != nil else { return nil }
            guard (try? target.verifyEditor(KeyboardTarget.read(pid))) != nil else { return nil }
            return (bounds, box, editor, caret, webDocument)
        }.value
        guard let (bounds, box, editor, caret, webDocument) = result, !Task.isCancelled else { return nil }
        let surface: QuestionSurface
        if let existing { surface = existing }
        else {
            guard let observed = try? await QuestionSurface.read(owner: pid, bounds: bounds, display: display)
            else { return nil }
            surface = observed
        }
        guard !Task.isCancelled, drive.activePID == pid, drive.frontPID == pid else { return nil }
        return ReviewedField(editor: editor, field: box, surface: surface, selection: caret, webDocument: webDocument)
    }

    @discardableResult
    func execute(_ step: Step, goal: String, remote: Bool, alternative: String? = nil,
                 watchedWindow: ObservedWindow? = nil, reference: Indication? = nil,
                 selectForEdit: Bool = false, arrowTarget: KeyboardTarget? = nil,
                 verifyGuidedArrow: Drive.SelectionCheck? = nil,
                 boundEditor: AX.Editor? = nil, standalone: Bool = false,
                 editorKey: PlannedEditorKey? = nil, coordinateArea: CGRect? = nil,
                 validatePointerReceiver: (@MainActor () async throws -> Void)? = nil,
                 clickObservationWindow: ObservedWindow? = nil,
                 verifyPointer: (@MainActor () throws -> Void)? = nil) async throws -> AX.Editor? {
        var focused: AX.Editor?
        // Only local parsing can produce a tab request. Retain its constraints during lookup,
        // then run the usual named-control visibility, review, ownership and delivery checks.
        let tab = step.op == "tab"
        let a = tab ? Step("hit", step.arg) : step
        try Task.checkCancellation()
        guard a.op != "stroke" else { throw Problem("Ask to draw on this canvas and review the strokes first.") }
        let pid = drive.activePID
        let app = drive.appName
        progress?.phase = a.activity
        if remote && !history.permits(a) {
            throw Problem("Viewing a conversation only allows navigation. No further input sent.")
        }
        if remote, lastRemoteClick?.targetChanged == false, ["type", "key", "hold"].contains(a.op) {
            throw Problem("The clicked control didn’t visibly change. Check the destination before typing.")
        }
        if remote, a.op == "say", lastRemoteClick?.targetChanged == false {
            // Don't show or remember a model's completion claim just before reporting the miss.
            throw Problem("I couldn’t verify that the click changed its target. Check the result before retrying.")
        }
        if ["hit", "indicate", "show"].contains(a.op) { bar.action("Finding") }
        else { bar.action(a.activity) }
        if remote && a.navigates &&
            (Local.inAppTarget(goal) || Local.inAppTarget(a.arg) || Local.menuTarget(a.arg) || Local.startsWithMenuRequest(goal)) {
            throw Problem("Choose the tab or control in the current app. No app was opened.")
        }
        if remote && a.writes {
            guard CGPreflightScreenCaptureAccess(), sight.error == nil, sight.latest != nil else {
                throw Problem("Screen access changed. No input sent.", setup: .screen)
            }
        }
        if a.op == "document" { throw Problem("Select the document in Finder first.") }
        if a.writes && !a.navigates { try drive.check() }
        let keyboard = a.keyboard
        var receiver = selectedTarget ?? arrowTarget ?? (keyboard && remote ? watchedWindow?.keyboard : nil)
        let receipt = keyboard ? selectionReceipt : nil
        if a.writes { selectedTarget = nil }
        let verifySelection: Drive.SelectionCheck? = receipt.map { receipt in
            { [self] in
                switch receipt {
                case .gesture(let proof, let stream):
                    try await proof.verify(on: drive)
                    guard stream === sight, sight.error == nil, !remote || cloud,
                          sight.latest?.fresh(since: -.infinity, at: clockMS()) == true else {
                        throw Problem("The screen changed. No further keys sent.")
                    }
                case .shortcut(let selection):
                    guard let selection else { throw Problem("Unverified selection. No further keys sent.") }
                    let state = try await Task.detached(priority: .userInitiated) { try selection.check() }.value
                    guard state == .confirmed else { throw Problem("Selection changed. No further keys sent.") }
                }
            }
        }
        var label = ""
        var entry: AX.Editor?
        var p = CGPoint.zero
        var q = CGPoint.zero
        var target: Target?
        var pointer: AX.PointerTarget?
        let guidance = a.op == "show" || a.op == "indicate"
        var guideWindow = watchedWindow
        var guideFrame: Frame?
        var ocrSource: Sight.Snapshot?
        var preciseWindow: AXUIElement?
        let eye = sight
        let area = drive.protectedRect
        if a.op == "hit" || guidance {
            // A failed or ambiguous new lookup must revoke the old "click it".
            if guidance {
                pointed = nil
                try await verifyGuidedArrow?()
                if guideWindow == nil && AXIsProcessTrusted() {
                    guideWindow = try await Task.detached(priority: .userInitiated) {
                        let focus = KeyboardTarget.read(pid)
                        guard arrowTarget?.permits(focus) != false,
                              let window = focus.window, let bounds = AX.frame(window) else {
                            throw Problem("Focus a window before asking for a highlight.")
                        }
                        return ObservedWindow(element: window, bounds: bounds, keyboard: focus)
                    }.value
                }
            }
            let deadline = clockMS() + (a.op == "hit" && !tab ? 4200 : 0)
            var match: Target?
            var lastOCR = 0.0
            var lastOCRImage: Frame.Reference?
            repeat {
                try Task.checkCancellation()
                guard drive.frontPID == pid else { throw Problem("Focus changed while finding the control.") }
                let f = try await frame(freshSince: guidance ? clockMS() : nil)
                // OCR sees the entire display. Keep guidance in the same
                // selected, focused window as the accessibility search.
                if guidance { guideFrame = f }
                let region = guidance ? f.rect.intersection(area ?? f.rect)
                    .intersection(guideWindow?.bounds ?? f.rect) : nil
                let scan = clockMS() - lastOCR > 420 && lastOCRImage?.sameImage(f) != true
                let source = scan && !guidance && !tab ? eye.snapshot : nil
                if scan {
                    lastOCR = clockMS()
                    lastOCRImage = f.reference
                }
                (match, preciseWindow) = try await Task.detached(priority: .userInitiated) { () throws -> (Target?, AXUIElement?) in
                    // Never fall back to an OCR click when the scan may
                    // have skipped a duplicate. Read-only marks can continue.
                    let controls = try guidance ? AX.labels(pid, rect: f.rect) : AX.controlLabels(pid, rect: f.rect)
                    if tab {
                        guard let window = AX.focused(pid).flatMap(AX.frame) else { return (nil, nil) }
                        return (try Target.tab(controls, named: a.arg, side: step.nums.first, window: window), nil)
                    }
                    if var ax = try Target.choose(controls, a.arg, within: region) {
                        ax.isControl = true
                        return (ax, nil)
                    }
                    if let region, let text = try AX.visiblePhrase(a.arg, pid: pid, scope: region) {
                        return (text, nil)
                    }
                    guard scan else { return (nil, nil) }
                    if let visible = try Target.choose(f.labels(), a.arg, within: region) { return (visible, nil) }
                    // Small canvas text can be missed by a fast display scan.
                    // Retry the exact name in the focused window's pixels.
                    guard !guidance, let window = AX.focused(pid), let bounds = AX.frame(window) else {
                        return (nil, nil)
                    }
                    try Task.checkCancellation()
                    let scope = f.rect.intersection(bounds).intersection(area ?? f.rect)
                    let visible = try Target.choose(f.labels(accurateIn: scope), a.arg, within: scope)
                    return (visible, visible == nil ? nil : window)
                }.value
                try Task.checkCancellation()
                if !guidance, !tab, let match, !match.isControl {
                    guard let source, f.reference.sameImage(source.frame), sight === eye else {
                        throw Problem("The label changed during lookup. No click sent.")
                    }
                    ocrSource = source
                }
                if match != nil || clockMS() >= deadline { break }
                bar.ready("Waiting for “\(a.arg)”…", "WATCHING")
                try await delay(90)
            } while true
            guard let found = match else { throw Problem("Couldn’t find “\(a.arg)” in the current window.") }
            if a.op == "indicate", let f = sight.latest {
                let center = found.center
                q = CGPoint(
                    x: center.x + (center.x + 125 < f.rect.maxX ? 112 : -112),
                    y: center.y + (center.y + 90 < f.rect.maxY ? 78 : -78))
            }
            p = found.center
            target = found
            label = found.name
        } else if a.nums.count >= 2 {
            let f = try await frame()
            p = f.point(a.nums[0], a.nums[1], in: coordinateArea)
            if a.nums.count == 4 { q = f.point(a.nums[2], a.nums[3], in: coordinateArea) }
            if let coordinateArea, !coordinateArea.contains(p) {
                throw Problem("Target is outside the selected area. No click sent.")
            }
        }
        if ["click", "hit", "double", "right", "drag"].contains(a.op) {
            let page = coordinateArea == nil ? nil : watchedWindow?.webDocument
            let namedButton = step.op == "hit" && reference == nil && target?.isControl == true &&
                target?.titledButton == true && target?.windowButton == nil ? target : nil
            let selected = try await Task.detached(priority: .userInitiated) { [p, op = a.op] in
                let hit = try AX.pointerTarget(at: p, pid: pid, namedButton: namedButton?.name)
                guard preciseWindow.map({ CFEqual($0, hit.window) }) != false else {
                    throw Problem("The focused window changed during lookup. No click sent.")
                }
                if hit.title != nil {
                    guard let namedButton, let window = hit.windowBounds,
                          hit.uniquelyRepresents(namedButton, among: try AX.controlLabels(pid, rect: window))
                    else { throw Problem("Couldn’t verify a unique button under the label. No click sent.") }
                }
                if let coordinateArea {
                    guard op == "click", coordinateArea.contains(hit.bounds),
                          !hit.label.trim.isEmpty, hit.pressable(),
                          !hit.textEntry, hit.windowButton == nil, !Local.risk(hit.label) else {
                        throw Problem("The selected area needs a visible, nonsensitive control the app can press.")
                    }
                }
                if let page, WebDocument.read(from: hit.element, in: hit.window, pid: pid) != page {
                    throw Problem("The target is not in the observed web document. No click sent.")
                }
                if op == "hit", hit.windowButton != nil, !hit.pressable() {
                    throw Problem("Window control changed. No click sent.")
                }
                return hit
            }.value
            try Task.checkCancellation()
            try verifyIndication(reference)
            if coordinateArea != nil {
                guard let watchedWindow, CFEqual(watchedWindow.element, selected.window) else {
                    throw Problem("The target is outside the observed window. No click sent.")
                }
            }
            guard reference?.control.matches(selected) != false else {
                throw Problem("The highlighted control changed. No click sent.")
            }
            pointer = selected
            // A same-labelled button must not replace an editor during lookup.
            if a.op == "hit", let target, target.isEditor, !selected.identifiesField(in: [target], at: p) {
                throw Problem("The named field changed. No click sent.")
            }
            let title = selected.label
            // An invalid role description must not turn a named window action
            // into an ordinary OCR hit on a control with an empty label.
            let icon = selected.role == kAXButtonRole && title.isEmpty && AX.WindowButton.supported(selected.subrole)
            if a.op == "hit", icon || target?.windowButton != nil || selected.windowButton != nil {
                guard let button = target?.windowButton, button.origin != nil, button == selected.windowButton,
                      button.accepts(a.arg.canonical), target?.rect == selected.bounds else {
                    throw Problem("Window control changed. No click sent.")
                }
            }
            if a.op == "hit", selected.textEntry ? !selected.named(a.arg)
                : (tab || !title.isEmpty) && title.canonical != a.arg.canonical {
                log("target_refused", ["source": "label_mismatch"])
                throw Problem("The requested control is covered or changed. No click sent.")
            }
            if !title.isEmpty { label = title }
            if a.op == "hit", let target, target.titledButton {
                var seen = false
                for index in 0...1 {
                    if index == 1 { try await delay(80) }
                    let pixels = try await frame()
                    seen = await Task.detached(priority: .userInitiated) { pixels.displays(target) }.value
                    try Task.checkCancellation()
                    if seen { break }
                }
                guard seen else { throw Problem("The button label is obscured or unreadable. No click sent.") }
            }
        }
        let named = boundEditor?.named ?? sequence?.namedField
        if a.op == "type" || (keyboard && named != nil) {
            let focus: KeyboardTarget
            if a.op == "type" && sequence == nil {
                focus = try await drive.initialFocus(matching: receiver)
            } else {
                focus = try await drive.focus(matching: receiver)
            }
            let field = try await Task.detached(priority: .userInitiated) {
                try AX.Editor.read(focus, named: named, pid: pid)
            }.value
            try Task.checkCancellation()
            guard boundEditor?.matches(field) != false else {
                throw Problem("The named editor changed. No further input sent.")
            }
            guard a.op != "type" || field.permits(a.arg) else {
                throw Problem("Use a multiline text area for line breaks or tabs. No text sent.")
            }
            receiver = focus
            entry = field
            label = field.label
        }
        try Task.checkCancellation()
        let monitored = tab || (remote && (a.op == "click" || a.op == "hit"))
        let localClick = !remote && standalone && step.op == "hit" && ocrSource != nil
            && reference == nil && sequence == nil && pointer?.textEntry == false
        let protectedClick = monitored || localClick || (remote && ["double", "right"].contains(a.op))
        if blocksLocalClick(a, at: p, pid: pid) {
            throw Problem("A click was already sent here. Check the result before repeating it.")
        }
        if protectedClick,
           (lastRemoteClick?.blocks(p, pid: pid) == true ||
            missedClicks.recent(pid: pid).contains(where: { $0.blocks(p, pid: pid) })) {
            log("click_blocked", ["x": p.x, "y": p.y])
            throw Problem("A click was already sent here. Check the result before repeating it.")
        }
        if a.writes && a.op != "move" { lastRemoteClick = nil }
        if remote && !history.permits(a, label: label) {
            throw Problem("That control can change the conversation. No click sent.")
        }
        // Repeated pixels cannot prove the user's intended object changed.
        let inferred = watchedWindow != nil && a.writes && WatchRequest(goal)?.anchored == true
        let textEntry = pointer?.textEntry == true || entry?.named != nil
        let selection = try await TextSelection.prepare(a.op, on: drive, target: pointer, from: p, to: q,
                                                         matching: receiver ?? watchedWindow?.keyboard)
        if selection == nil, let bounds = pointer?.windowBounds ?? watchedWindow?.bounds,
           !WindowPointer.aligned(bounds, at: p) {
            let impossible = Problem("This window cannot receive that pointer gesture. Use a native control or move it to the top-left of the main display.")
            if ["move", "double", "right", "drag"].contains(a.op) { throw impossible }
            if a.op == "click", let pointer {
                let unpressable = await Task.detached(priority: .userInitiated) { pointer.hasNoPressAction() }.value
                try Task.checkCancellation()
                if unpressable { throw impossible }
            }
        }
        var keyCheck = verifySelection
        if let verifyGuidedArrow {
            keyCheck = {
                try await verifySelection?()
                try await verifyGuidedArrow()
            }
        }
        if selection?.isRange == true || inferred || (remote && pointer?.windowButton != nil)
            || Local.guardStep(a, goal: goal, label: label, app: app, remote: remote, textEntry: textEntry) {
            if keyboard { receiver = try await drive.focus(matching: receiver, editor: entry) }
            try await verifySelection?()
            let reviewDisplay = screenRect(selectedScreen)
            let reviewDisplayID = selectedScreen.takeoffID
            let reviewCapture = sight
            var field: ReviewedField?
            var reviewFrame: Sight.Snapshot?
            let localKey = standalone && !remote && watchedWindow == nil && entry == nil
            if a.op == "key", windowID == nil, localKey || editorKey != nil {
                let initial = editorKey == nil ? reviewCapture.snapshot : editorKey?.capture
                if let initial, sight === eye, let receiver, initial.frame.rect == reviewDisplay {
                    field = await reviewedField(receiver, pid: pid, display: reviewDisplay, named: entry?.named)
                    try Task.checkCancellation()
                    guard sight === reviewCapture, windowID == nil, selectedScreen.takeoffID == reviewDisplayID,
                          let bound = reviewCapture.snapshot, bound.follows(initial), bound.frame.rect == reviewDisplay
                    else { throw Problem("The reviewed window changed. Please try again.") }
                    if editorKey != nil {
                        guard let candidate = field, let watchedWindow,
                              watchedWindow.bounds == candidate.surface.bounds,
                              watchedWindow.keyboard.permits(candidate.editor.keyboard),
                              watchedWindow.webDocument.map({ $0 == candidate.webDocument }) != false,
                              entry.map({ $0.matches(candidate.editor) }) != false,
                              bound.frame.retainsSurface(initial.frame, area: candidate.surface.bounds, exact: true)
                        else { throw Problem("Could not verify the planned editor. No key sent.") }
                    }
                    reviewFrame = bound
                }
            }
            guard editorKey == nil || reviewFrame != nil && field != nil
            else { throw Problem("Could not verify the planned editor. No key sent.") }
            let reviewedFrame = reviewFrame?.frame ?? sight.latest
            let reviewStarted = clockMS()
            let reviewedLabel = editorKey == nil ? label : field?.editor.label ?? label
            var description = a.reviewText(app: app, label: reviewedLabel)
            if let selection {
                let intent = selection.isRange ? "Select text in the focused editor." : "Place the insertion point."
                description = intent + "\n" + description
            }
            try await confirm(description)
            if let field, let receiver, let baseline = reviewFrame {
                var review = Frame.Review(window: field.surface.bounds, field: field.field, selection: field.selection)
                func reviewRefusal() -> Problem {
                    log("review_screen_changed")
                    return Problem("The reviewed window changed. Please try again.")
                }
                guard sight === reviewCapture, sight === eye, windowID == nil,
                      selectedScreen.takeoffID == reviewDisplayID,
                      let current = reviewCapture.snapshot, current.follows(baseline),
                      review.check(current.frame, against: baseline.frame, field: field.field,
                                   selection: field.selection, since: reviewStarted, now: clockMS()) != .reject
                else { throw reviewRefusal() }
                func verifyReviewWindow() async throws {
                    while !Task.isCancelled && review.withinBudget(at: clockMS()) {
                        guard sight === reviewCapture, sight === eye, windowID == nil,
                              selectedScreen.takeoffID == reviewDisplayID,
                              CGPreflightScreenCaptureAccess(), !remote || cloud,
                              let updated = await reviewedField(receiver, pid: pid, display: reviewDisplay, previous: field),
                              field.matches(updated), sight === reviewCapture, sight === eye, windowID == nil,
                              selectedScreen.takeoffID == reviewDisplayID, screenRect(selectedScreen) == reviewDisplay,
                              !remote || cloud, let current = reviewCapture.snapshot, current.follows(baseline) else { break }
                        let state = review.check(current.frame, against: baseline.frame, field: updated.field,
                                                 selection: updated.selection, since: reviewStarted, now: clockMS())
                        try Task.checkCancellation()
                        if state == .ready && review.withinBudget(at: clockMS()) { return }
                        guard state == .wait, review.withinBudget(at: clockMS() + 34) else { break }
                        try await delay(34)
                    }
                    try Task.checkCancellation()
                    throw reviewRefusal()
                }
                // Only the final delivery path can finish a visual wait and
                // must also prove the live surface, field and document.
                entry = field.editor
                keyCheck = {
                    try await verifySelection?()
                    try await verifyReviewWindow()
                }
            } else if coordinateArea != nil {
                try verifyPointer?()
            } else if let old = reviewedFrame, sight.latest?.changed(from: old) != false {
                log("review_screen_changed")
                throw Problem("The screen changed since review. Please try again.")
            }
            // Drive compares the reviewed element and window again after pointer travel.
        }
        // A review or target search can outlive the observed window.
        if a.writes, let watchedWindow {
            let check = try await watchWindow(watchedWindow)
            guard (!keyboard && selection == nil) || watchedWindow.matches(check) else { throw Problem("Keyboard focus changed.") }
            guard sight.latest?.fresh(since: -.infinity, at: clockMS()) == true else {
                throw Problem("The view is out of date. No input sent.")
            }
        }
        try await verifySelection?()
        try Task.checkCancellation()
        bar.action(a.activity)
        var details: [String: Any] = ["op": a.op, "frame": sight.latest?.number ?? 0, "remote": remote]
        if audit.recording && a.navigates { details["app"] = a.arg }
        log("action", details)
        switch a.op {
        case "review": break
        case "menu":
            guard windowID == nil, drive.protectedPID == nil else { throw Problem("Stay in the selected window.") }
            var menuScope: (KeyboardTarget, WebDocument?)?
            if remote {
                guard let watchedWindow,
                      watchedWindow.keyboard.document.identified || watchedWindow.webDocument != nil else {
                    throw Problem("Focus an identified document on the shared display before opening its menu.")
                }
                let current = try await watchWindow(watchedWindow)
                guard watchedWindow.matches(current) else { throw Problem("Focus changed. No menu opened.") }
                menuScope = (current.keyboard, current.webDocument)
            }
            _ = try await MacControl.menu(a.arg).run(drive, menuScope: menuScope)
            if remote, let watchedWindow { _ = try await watchWindow(watchedWindow) }
        case "open", "switch":
            do { try await open(a, remote: remote, alternative: alternative) }
            catch {
                // Never keep a failed launch as a pending instruction for the next utterance.
                if !Task.isCancelled {
                    history.discardCurrent()
                    if !remote, (error as? Problem)?.why.hasPrefix("App not found") == true {
                        failedLaunch = (pid, clockMS())
                    }
                }
                throw error
            }
        case "click" where selection != nil, "drag" where selection != nil:
            guard let selection else { throw Problem("No verified text position.") }
            let stream = sight
            let confirmed = try await selection.apply(on: drive) { [self] in
                try verifyPointer?()
                guard (!remote || cloud), stream === sight, sight.error == nil, let frame = sight.latest,
                      frame.fresh(since: -.infinity, at: clockMS()) else {
                    throw Problem("The view changed. No selection sent.")
                }
            }
            if remote {
                // A semantic selection is acknowledged by exact AX readback.
                // Pixel comparisons deliberately ignore blinking insertion carets.
                try Task.checkCancellation()
                guard cloud, stream === sight, sight.error == nil, drive.frontPID == pid,
                      sight.latest?.fresh(since: -.infinity, at: clockMS()) == true else {
                    throw Problem("The active app or screen changed after selection. Check the result.")
                }
                history.observe(selection.isRange ? "Text range verified" : "Insertion point verified")
            }
            selectedTarget = confirmed.keyboard
            selectionReceipt = .gesture(confirmed, stream)
        case "hit", "click", "double", "right", "move":
            if remote && watchedWindow == nil { throw Problem("No verified window for desktop control.") }
            if !remote, standalone, step.op == "hit", reference == nil, let pointer, let target,
               pointer.canFocusNamedEditor(target, named: a.arg, at: p),
               await Task.detached(priority: .userInitiated, operation: { pointer.hasNoPressAction() }).value {
                let scope = try await watchWindow(bindDocument: true, onDevice: true)
                guard CFEqual(scope.element, pointer.window), scope.bounds == pointer.windowBounds else {
                    throw Problem("The named field changed. No click sent.")
                }
                _ = try await drive.focus(matching: scope.keyboard)
                try await drive.focusEditor(pointer, at: p, from: scope.keyboard,
                                            withoutPress: true, page: scope.webDocument) { [self] in
                    guard sight === eye, eye.error == nil,
                          eye.latest?.fresh(since: -.infinity, at: clockMS()) == true else {
                        throw Problem("Screen access changed. Check focus before continuing.")
                    }
                }
                progress?.namedEditorFocused = true
                break
            }
            let proposed = remote ? try watchedWindow?.proposedEditor(step, at: pointer) : nil
            if step.op == "hit", sequence != nil || proposed != nil {
                guard let origin = remote ? watchedWindow?.keyboard : sequence?.focus,
                    let window = origin.window, let pointer, CFEqual(window, pointer.window),
                    !pointer.label.isEmpty, pointer.label.canonical == a.arg.canonical else {
                    throw Problem("The control or window changed. No click sent.")
                }
                _ = try await drive.focus(matching: origin)
                try Task.checkCancellation()
                if pointer.textEntry {
                    try await drive.focusEditor(pointer, at: p, from: origin) { [self] in
                        try verifyIndication(reference)
                        if remote {
                            guard cloud, sight === eye, eye.error == nil,
                                  eye.latest?.fresh(since: -.infinity, at: clockMS()) == true else {
                                throw Problem("Screen access changed. Check focus before continuing.")
                            }
                        }
                    }
                    try Task.checkCancellation()
                    if remote {
                        focused = proposed
                        history.observe("Named field focus verified")
                    } else {
                        sequence?.clicked = origin.targeting(pointer.element)
                        sequence?.namedField = pointer
                    }
                    break
                }
            }
            var before: Sight.Snapshot?
            let localObservation: ObservedWindow?
            if localClick, let pointer, let bounds = pointer.windowBounds, WindowPointer.aligned(bounds, at: p),
               let live = try? await watchWindow(bindDocument: true, onDevice: true),
               CFEqual(live.element, pointer.window), live.bounds == bounds {
                localObservation = live
            } else { localObservation = nil }
            try Task.checkCancellation()
            let recheckLocal: (@MainActor (Bool) async throws -> Void)? = localObservation.map { window in
                let number = WindowPointer.number(at: p)
                return { beforeInput in
                    let live = try await self.watchWindow(window, onDevice: true)
                    guard !beforeInput || window.matches(live) else {
                        throw Problem("Focus changed. No click sent.")
                    }
                    guard WindowPointer.number(at: p) == number,
                          WindowPointer.owns(number, pid: pid, frame: window.bounds) else {
                        throw Problem("The active window changed. Check the result before continuing.")
                    }
                }
            }
            let validateClick: (@MainActor () async throws -> Void)?
            if let recheckLocal { validateClick = { try await recheckLocal(true) } }
            else { validateClick = validatePointerReceiver }
            let observeDirected = localObservation != nil || (remote && monitored && coordinateArea == nil &&
                clickObservationWindow.map { window in
                    pointer.map { CFEqual(window.element, $0.window) && window.bounds == $0.windowBounds } == true
                } == true)
            let delivery = try await drive.click(p, op: a.op, expected: a.op == "hit" ? label : nil,
                                  target: pointer, named: a.op == "hit" ? target : nil,
                                  requireNative: coordinateArea != nil, observeDirected: observeDirected,
                                  validateReceiver: validateClick,
                                  afterDirected: directedReceipt(at: p, pid: pid, protected: localClick || (remote && protectedClick),
                                                                 local: localClick)) { [self] in
                try verifyIndication(reference)
                try verifyPointer?()
                if monitored || ocrSource != nil {
                    guard sight === eye, let current = sight.snapshot else {
                        throw Problem("Lost screen access. No click sent.", setup: .screen)
                    }
                    // A canvas can replace the label without changing its AX element.
                    if let source = ocrSource {
                        guard let target, current.follows(source),
                              source.frame.retainsOCRLabel(target.rect, in: current.frame) else {
                            throw Problem("The visible label changed. No click sent.")
                        }
                    }
                    if monitored || recheckLocal != nil { before = current }
                }
            }
            try Task.checkCancellation()
            if let before, let recheckLocal, delivery == .directed {
                let evidence = try await observeClick(p, pid: pid, before: before, target: pointer?.bounds,
                                                      verifyLocal: { try await recheckLocal(false) })
                guard evidence.targetChanged else {
                    throw Problem("Click sent without confirmation. Check the result before continuing.")
                }
                progress?.localClickObserved = true
            } else if let before, recheckLocal == nil {
                _ = try await observeClick(p, pid: pid, before: before, target: pointer?.bounds)
                if delivery == .directed {
                    guard observeDirected, let clickObservationWindow, lastRemoteClick?.targetChanged == true else {
                        throw Problem("Click sent without confirmation. Check the result before continuing.")
                    }
                    _ = try await watchWindow(clickObservationWindow)
                }
                if remote, let pointer, pointer.textEntry, lastRemoteClick?.targetChanged == true {
                    selectedTarget = watchedWindow?.keyboard.targeting(pointer.element)
                }
                if tab && lastRemoteClick?.targetChanged == false {
                    throw Problem("The tab didn’t visibly change. Check the selected tab before continuing.")
                }
            }
            if step.op == "hit", let pointer, let bound = sequence {
                sequence?.namedField = nil
                sequence?.clicked = bound.focus.targeting(pointer.element)
            }
        case "key", "hold":
            let selectAll = KeyStroke.selectsAll(a.arg)
            var selection: Draft.Selection?
            if selectAll {
                // A fresh local text replacement needs the same first-field
                // wait as typing. An established target is never rebound.
                let initial = try await selectForEdit
                    ? drive.initialFocus(matching: receiver) : drive.focus(matching: receiver)
                receiver = initial
                let named = entry?.named
                let expectedPage = remote ? watchedWindow?.webDocument : nil
                let preferWebShortcut = a.op == "key" && (a.nums.first ?? 0) == 0 && (!remote || expectedPage != nil)
                selection = try await Task.detached(priority: .userInitiated) {
                    try Draft.selectedEditor(pid, matching: initial, named: named, preferWebShortcut: preferWebShortcut,
                                             expectedPage: expectedPage)
                }.value
                try Task.checkCancellation()
                if selectForEdit && selection == nil {
                    throw Problem("Focus an editable field before replacing text. No keys sent.")
                }
            }
            try await drive.press(a.arg, ms: a.nums.first ?? 0, target: receiver, editor: entry ?? selection?.editor,
                                  selecting: selection, page: remote ? watchedWindow?.webDocument : nil,
                                  verifySelection: keyCheck, deadline: directions?.deadline)
            if let selection {
                let deadline = clockMS() + (selection.usesRangeSetter ? 64 : 160)
                while true {
                    try await delay(8)
                    try drive.check()
                    let state = try await Task.detached(priority: .userInitiated) { try selection.check() }.value
                    try drive.check()
                    if state == .confirmed { break }
                    guard clockMS() < deadline else {
                        throw Problem("Could not confirm Select All. No further keys sent.")
                    }
                }
                log("selection_verified")
            }
            if selectAll {
                selectedTarget = receiver
                selectionReceipt = .shortcut(selection)
            }
        case "type":
            guard let entry else { throw Problem("No verified keyboard destination.") }
            let destination = try await drive.focus(matching: receiver, editor: entry)
            let edit = try await Task.detached(priority: .userInitiated) {
                try Draft.expectation(pid: pid, target: destination, role: entry.role, text: a.arg)
            }.value
            try Task.checkCancellation()
            switch receipt {
            case .gesture(let proof, _): try proof.require(edit?.cursor)
            case .shortcut(let selection):
                guard let selection else { throw Problem("Could not verify the selected text. No text sent.") }
                try selection.require(edit?.cursor)
            case nil: break
            }
            let expected = edit?.draft
            let literal = ListChange.startsDraft(goal, step: a, expected: expected?.original, remote: remote)
            let created = entry.role == kAXTextAreaRole && edit?.cursor.startsEmpty == true &&
                (remote || Local.commands(goal) == [a]) && !Local.sensitiveInput(entry.label, field: true)
            draft = created ? expected : nil
            draft?.localFormatting = literal
            draft?.editor = entry
            draft?.sentPrefix = ""
            try await drive.type(a.arg, target: destination, editor: entry, cursor: edit?.cursor,
                                 page: remote ? watchedWindow?.webDocument : nil, verifySelection: verifySelection) {
                self.draft?.posted($0)
            }
            if let expected {
                let deadline = clockMS() + 360
                while true {
                    try drive.check()
                    let matched = await Task.detached(priority: .userInitiated) {
                        expected.content() == expected.original
                    }.value
                    try Task.checkCancellation()
                    if matched { break }
                    guard clockMS() < deadline else {
                        draft = nil
                        throw Problem("The editor did not confirm the text. Check it before trying again.")
                    }
                    try await delay(16)
                }
                if draft != nil {
                    guard let end = EditCursor(expected.original,
                                               selection: NSRange(location: expected.original.utf16.count, length: 0)) else {
                        throw Problem("Could not verify the completed draft.")
                    }
                    _ = try await drive.focus(matching: destination, editor: entry, progress: EditProgress(end),
                                              page: remote ? watchedWindow?.webDocument : nil)
                    try Task.checkCancellation()
                    draft?.sentPrefix = nil
                }
                log("edit_verified")
            }
        case "scroll":
            let side = remote ? Local.scrollSide(goal) : a.arg
            guard let pixels = a.nums.last, pixels != 0 else { throw Problem("Give a nonzero scroll distance.") }
            let location = a.positionedPointer ? p : nil
            let page = location == nil && goal.groups(#"\bscroll (?:up|down) \d"#) == nil && (!remote || !side.isEmpty)
            let scope = watchedWindow.map { ($0.keyboard, $0.bounds, $0.webDocument) }
            try await drive.scroll(pixels, at: location, side: side, page: page, observed: scope, prepare: verifyPointer)
            if remote || audit.recording { log("scroll_observed", ["target_changed": true]) }
        case "drag": try await drive.drag(p, q, target: pointer, prepare: verifyPointer)
        case "track": try await drive.track(a.arg, seconds: a.nums[0], sight: sight)
        case "wait":
            // An intentional delay cannot authorize the next edit in a different window.
            if let verifyGuidedArrow {
                try await verifyGuidedArrow()
                try await delay(a.nums[0])
                try await verifyGuidedArrow()
            } else if pid > 0, pid != getpid(), AXIsProcessTrusted() {
                let before = await Task.detached { KeyboardTarget.read(pid) }.value
                try await delay(a.nums[0])
                let after = await Task.detached { KeyboardTarget.read(pid) }.value
                guard drive.frontPID == pid, before.permits(after) else {
                    throw Problem("Focus changed. Stopped before sending more input.")
                }
            } else {
                try await delay(a.nums[0])
            }
        case "style": overlay.style(a.arg)
        case "resize": overlay.resize(a.arg)
        case "show", "indicate":
            // A label by itself cannot prove what “click it” refers to.
            pointed = nil
            guard drive.frontPID == pid, drive.activePID == pid else {
                throw Problem("Focus changed while finding the control.")
            }
            var highlighted: AX.PointerTarget?
            if target?.isControl == true, DesktopAccess.current().control {
                let current = await Task.detached(priority: .userInitiated) { [p] in
                    try? AX.pointerTarget(at: p, pid: pid)
                }.value
                try Task.checkCancellation()
                if let current, !current.label.isEmpty, current.label.canonical == a.arg.canonical {
                    highlighted = current
                }
            }
            try await verifyGuidedArrow?()
            if let expected = guideWindow {
                let stable = await Task.detached(priority: .userInitiated) {
                    AX.frame(expected.element) == expected.bounds && expected.keyboard.permits(KeyboardTarget.read(pid))
                }.value
                guard stable else { throw Problem("The window changed before highlighting.") }
            }
            try Task.checkCancellation()
            guard drive.frontPID == pid, drive.activePID == pid, drive.protectedRect == area,
                  eye === sight, eye.error == nil, let guideFrame, let target, let now = eye.latest,
                  now.fresh(since: -.infinity, at: clockMS()), !now.changed(from: guideFrame, area: target.rect)
            else { throw Problem("The target changed before highlighting.") }
            if a.op == "indicate" { overlay.mark("arrow", q, p, "") }
            else { overlay.mark("circle", p, nil, "", target.rect) }
            if let highlighted, let cue = overlay.visibleCue { pointed = (pid, highlighted, cue) }
        case "circle", "note", "box", "arrow":
            pointed = nil
            overlay.mark(a.op, p, q, a.arg)
        case "say":
            overlay.reply(a.arg)
            if audit.recording { log("reply", ["value": a.arg]) }
        case "clear":
            pointed = nil
            questions.cancel()
            overlay.clear()
        default: throw Problem("Unsupported step.")
        }
        try Task.checkCancellation()
        if a.writes { issuedInput = true }
        history.applied(a)
        progress?.completed += 1
        log("applied", ["op": a.op, "marks": overlay.count])
        if a.writes && a.op != "track" { try await drive.waitForPace() }
        return focused
    }
}

private extension Step {
    var activity: String {
        switch op {
        case "open": "Opening"
        case "menu": "Opening menu"
        case "switch": "Switching"
        case "hit", "click", "double", "right": "Clicking"
        case "key", "hold": "Pressing"
        case "type": "Typing"
        case "move": "Moving"
        case "drag": "Dragging"
        case "scroll": "Scrolling"
        case "track": "Tracking"
        case "wait": "Waiting"
        case "show", "indicate": "Finding"
        case "box", "note", "circle", "arrow": "Marking"
        case "say": "Answering"
        default: "Working"
        }
    }
}
