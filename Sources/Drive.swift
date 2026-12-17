import Carbon
import Cocoa

let inputTag: Int64 = 0x54_414b_454f_4646

/// Process-scoped delivery keeps every pointer event off the system mouse stream.
struct AppInput {
    let pid: pid_t
    private let source: CGEventSource?
    private let deliver: (CGEvent, pid_t) -> Void
    init(pid: pid_t, source: CGEventSource?,
         deliver: @escaping (CGEvent, pid_t) -> Void = { event, pid in event.postToPid(pid) }) {
        self.pid = pid
        self.source = source
        self.deliver = deliver
    }
    func send(_ e: CGEvent?, afterPost: (() -> Void)? = nil) {
        guard pid > 0, let e else { return }
        e.setIntegerValueField(.eventSourceUserData, value: inputTag)
        deliver(e, pid)
        afterPost?()
    }
    func key(_ k: KeyStroke, _ down: Bool, _ text: String? = nil) {
        let e = CGEvent(keyboardEventSource: source, virtualKey: k.code, keyDown: down)
        e?.flags = k.flags
        if let text {
            let u = Array(text.utf16)
            e?.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u)
        }
        // Explicit delivery prevents the assistant's nonactivating panel from receiving its own typing.
        send(e)
    }
}

/// A process-targeted NSEvent must agree in both the global Quartz and
/// receiving window's top-left coordinate spaces. The public bridge cannot
/// independently set both points. Never approximate an offset or move a window.
@MainActor final class WindowPointer {
    let receiver: NSRunningApplication
    let window: AXUIElement
    let id: Int
    let frame: CGRect
    let number: Int

    static func aligned(_ bounds: CGRect, at point: CGPoint) -> Bool {
        !bounds.isInfinite && !bounds.isEmpty && bounds.contains(point)
            && bounds.origin == .zero && point.x.isFinite && point.y.isFinite
    }

    static func number(at point: CGPoint) -> Int {
        guard let display = NSScreen.screens.first else { return 0 }
        let location = CGPoint(x: point.x, y: display.frame.maxY - point.y)
        // Skip only our own click-through decorations. A bar or foreign
        // window over this point makes it ineligible for direct input.
        var below = 0
        for _ in 0..<5 {
            let hit = NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: below)
            guard hit > 0 else { return 0 }
            guard let local = NSApp.window(withWindowNumber: hit), local.ignoresMouseEvents else { return hit }
            below = hit
        }
        return 0
    }

    init(pid: pid_t, target: AX.PointerTarget, point: CGPoint) throws {
        guard let receiver = NSRunningApplication(processIdentifier: pid), let bounds = target.windowBounds,
              Self.aligned(bounds, at: point) else {
            throw Problem("Cannot safely aim in this window. Complete this gesture yourself, then give the next instruction.")
        }
        self.receiver = receiver
        self.window = target.window
        frame = bounds
        id = Self.number(at: point)
        number = Int.random(in: 1...32767)
        try checkSurface(point)
    }

    func checkDrag(_ p: CGPoint, matching expected: AX.PointerTarget? = nil) async throws {
        let pid = receiver.processIdentifier
        let needsCapture = expected != nil
        let target = try await Task.detached(priority: .userInitiated) {
            let target = try AX.pointerTarget(at: p, pid: pid)
            // A screen-access query may stall. Keep Stop responsive while
            // it runs, then recheck ownership and cancellation before input.
            if needsCapture && !CGPreflightScreenCaptureAccess() {
                throw Problem("Drawing capture stopped.")
            }
            return target
        }.value
        try Task.checkCancellation()
        guard CFEqual(window, target.window), target.windowBounds == frame,
              expected?.matches(target) != false else { throw Problem("Drag target changed.") }
        try checkSurface(p)
    }

    func checkSurface(_ p: CGPoint) throws {
        let pid = receiver.processIdentifier
        guard !receiver.isTerminated, Self.aligned(frame, at: p), id > 0,
            Self.number(at: p) == id, Self.owns(id, pid: pid, frame: frame) else {
            throw Problem("Pointer window changed. Stopped.")
        }
    }

    static func owns(_ id: Int, pid: pid_t, frame: CGRect) -> Bool {
        guard let wid = CGWindowID(exactly: id), wid > 0,
            let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, wid) as? [[String: Any]],
            list.count == 1, let row = list.first, row[kCGWindowNumber as String] as? Int == id,
            row[kCGWindowOwnerPID as String] as? pid_t == pid, row[kCGWindowIsOnscreen as String] as? Bool == true,
            let bounds = row[kCGWindowBounds as String] as? NSDictionary else { return false }
        return CGRect(dictionaryRepresentation: bounds) == frame
    }

    func event(_ type: NSEvent.EventType, at p: CGPoint, count: Int = 1) throws -> CGEvent {
        try Self.event(type, at: p, count: count, frame: frame, id: id, number: number)
    }

    static func event(_ type: NSEvent.EventType, at p: CGPoint, count: Int,
                      frame: CGRect, id: Int, number: Int) throws -> CGEvent {
        let down = type == .leftMouseDown || type == .rightMouseDown || type == .leftMouseDragged
        guard id > 0, (1...32767).contains(number), Self.aligned(frame, at: p), let screen = NSScreen.screens.first,
            let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: p.x, y: screen.frame.maxY - p.y),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: id,
                context: nil, eventNumber: number, clickCount: count, pressure: down ? 1 : 0),
            event.windowNumber == id, let raw = event.cgEvent, abs(raw.location.x - p.x) < 0.001,
            abs(raw.location.y - p.y) < 0.001 else {
            throw Problem("Cannot verify pointer coordinates. Stopped.")
        }
        // Assigning raw.location here can destroy the original window mapping.
        if type == .rightMouseDown || type == .rightMouseUp {
            raw.setIntegerValueField(.mouseEventButtonNumber, value: 1)
        }
        return raw
    }
}

extension AX.Editor {
    // Check the field's identity in the same AX request as the final cursor.
    // Reading the label separately after focus could miss a document change;
    // reading it only before focus could miss a relabelled field.
    private static let identityAttributes = [kAXRoleAttribute, kAXSubroleAttribute,
                                             kAXTitleAttribute, kAXDescriptionAttribute]
    func matchesIdentity(_ values: ArraySlice<AnyObject>) -> Bool {
        guard values.count == Self.identityAttributes.count else { return false }
        var parts = [String?]()
        var failed = false
        for (key, value) in zip(Self.identityAttributes, values) {
            if let text = value as? String { parts.append(text) }
            else if value is NSNull { parts.append(nil) }
            else {
                var status = AXError.success
                guard CFGetTypeID(value) == AXValueGetTypeID() else { return false }
                let error = value as! AXValue
                guard AXValueGetType(error) == .axError, AXValueGetValue(error, .axError, &status) else { return false }
                if key == kAXDescriptionAttribute, status == .failure, AX.textRole(role), named == nil, label.isEmpty {
                    failed = true
                } else if status != .attributeUnsupported && status != .noValue { return false }
                parts.append(nil)
            }
        }
        guard failed == descriptionFailed, parts[0] == role, parts[1] == subrole,
              subrole != kAXSecureTextFieldSubrole else { return false }
        if role == kAXStaticTextRole { return label.isEmpty }
        return label == (parts.dropFirst(2).compactMap { $0 }.first { !$0.trim.isEmpty } ?? "")
    }

    static func cursor(_ field: AXUIElement, verifying editor: AX.Editor? = nil) throws -> EditCursor? {
        var values: CFArray?
        var names = [kAXValueAttribute, kAXSelectedTextRangeAttribute]
        if editor != nil { names += identityAttributes }
        let result = AXUIElementCopyMultipleAttributeValues(field, names as CFArray, [], &values)
        guard result == .success, let pair = values as? [AnyObject], pair.count == names.count else {
            throw Problem("The editor did not respond. Check the text before continuing.")
        }
        if let editor, !editor.matchesIdentity(pair.dropFirst(2)) {
            throw Problem("The editor changed. Stopped before sending more input.")
        }
        guard let text = pair[0] as? String, text.utf8.count <= 5000,
              CFGetTypeID(pair[1]) == AXValueGetTypeID() else { return nil }
        let ref = pair[1] as! AXValue
        guard AXValueGetType(ref) != .axError else { return nil }
        var selected = CFRange()
        guard AXValueGetValue(ref, .cfRange, &selected),
              let cursor = EditCursor(text, selection: NSRange(location: selected.location, length: selected.length))
        else { throw Problem("Could not verify the insertion point. Check the selection.") }
        return cursor
    }

    func verifiedCursor(_ field: AXUIElement, pid: pid_t) throws -> EditCursor {
        try keyboard.verifiedCursor(focus: { KeyboardTarget.read(pid) }) {
            try Self.cursor(field, verifying: self)
        }
    }
}

@MainActor final class Drive {
    var pace = Pace.balanced

    // Follow a change of pace during a pause without restarting the wait.
    // Recheck at most one fast interval later and preserve any outer limit.
    func waitForPace(since sent: Double = clockMS(), until deadline: Double = .infinity,
                     interval: (Pace) -> Int = { $0.interval }) async throws {
        while true {
            try Task.checkCancellation()
            let remaining = min(deadline, sent + Double(interval(pace))) - clockMS()
            guard remaining > 0 else { return }
            try await delay(Int(min(remaining, Double(Pace.fast.interval)).rounded(.up)))
        }
    }

    var protectedPID: pid_t?
    var protectedWindow: CGWindowID?
    var protectedRect: CGRect?
    var displayBounds: CGRect?
    var activePID: pid_t = 0 {
        didSet { if oldValue != activePID { resetPointer() } }
    }
    var onPointer: (CGPoint, Bool) -> Void = { _, _ in }
    var log: (String, [String: Any]) -> Void = { _, _ in }
    var possibleStop: () -> Bool = { false }
    var validatePlanCapture: (() throws -> Void)?
    var pausedUntil: Double = 0
    private var dragState: (pointer: WindowPointer, point: CGPoint, up: CGEvent)?
    private struct HeldKey {
        let receiver: NSRunningApplication
        let key: KeyStroke
        let timer: Task<Void, Error>?
        let id = UUID()
    }
    private var held: HeldKey?
    private let source = CGEventSource(stateID: .privateState)
    private(set) var lastDispatch = -Double.infinity
    func recordSelectionDispatch() { lastDispatch = clockMS() }
    private func nextEvent() -> AppInput {
        lastDispatch = clockMS()
        return AppInput(pid: activePID, source: source)
    }
    private(set) var lastMove: CGPoint?
    func resetPointer() { lastMove = nil }
    var frontPID: pid_t { NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0 }
    var appName: String { NSRunningApplication(processIdentifier: activePID)?.localizedName ?? "" }
    func check(_ point: CGPoint? = nil) throws {
        try Task.checkCancellation()
        guard CGPreflightPostEventAccess() else {
            throw Problem("Allow Accessibility in Privacy & Security.", setup: .control)
        }
        try checkContext(point)
    }
    // Overlay-only work and observation never post events. Recheck the target,
    // ownership, cancellation and takeover here without a second post preflight.
    // Each input still performs a full check immediately before dispatch.
    private func checkContext(_ point: CGPoint? = nil) throws {
        try Task.checkCancellation()
        guard AXIsProcessTrusted() else {
            throw Problem("Allow Accessibility in Privacy & Security.", setup: .control)
        }
        guard activePID > 0, activePID != getpid(), frontPID == activePID,
            protectedPID == nil || activePID == protectedPID
        else { throw Problem("Focus changed. Stopped before sending more input.") }
        if Local.forbiddenApp(appName) { throw Problem("Take over in this protected app.") }
        if let p = point, let r = protectedRect, !r.insetBy(dx: 1, dy: 1).contains(p) {
            throw Problem("Pointer outside the selected window.")
        }
        if let p = point, let displayBounds, !displayBounds.contains(p) {
            throw Problem("Point inside the selected display.")
        }
        if clockMS() < pausedUntil { throw Problem("You took control. Ready for your next instruction.") }
    }
    func handoff() {
        pausedUntil = clockMS() + 450
        release()
    }
    func release() {
        if let drag = dragState {
            dragState = nil
            // Balance only the original recipient at the last delivered point,
            // even if a newly accepted command selected a different process.
            if !drag.pointer.receiver.isTerminated {
                lastDispatch = clockMS()
                AppInput(pid: drag.pointer.receiver.processIdentifier, source: source).send(drag.up)
            }
        }
        if let held { releaseKey(held) }
    }
    private func releaseKey(_ press: HeldKey) {
        guard held?.id == press.id else { return }
        held = nil
        press.timer?.cancel()
        guard !press.receiver.isTerminated else { return }
        lastDispatch = clockMS()
        AppInput(pid: press.receiver.processIdentifier, source: source).key(press.key, false)
    }
    private enum Delivery: Error { case pending }
    func focus(matching target: KeyboardTarget? = nil, editor: AX.Editor? = nil,
               progress: EditProgress? = nil, page: WebDocument? = nil) async throws -> KeyboardTarget {
        try check()
        let pid = activePID
        let measure = displayBounds != nil
        let (current, bounds) = try await Task.detached(priority: .userInitiated) {
            let pageFocus = page.map { _ in KeyboardTarget.read(pid) }
            if let page, let pageFocus, WebDocument.read(pageFocus, pid: pid) != page {
                throw Problem("The web document changed. No further keys sent.")
            }
            if let editor {
                let next = try AX.Editor.read(editor.keyboard, named: editor.named, pid: pid)
                guard editor.matches(next) else { throw Problem("The editor changed. Stopped before sending more keys.") }
            }
            let current = KeyboardTarget.read(pid)
            if let pageFocus, !pageFocus.permits(current) || pageFocus.fieldSubrole != current.fieldSubrole {
                throw Problem("The web document changed. No further keys sent.")
            }
            if let reason = editor?.keyboard.mismatch(current) { throw Problem(reason.rawValue) }
            // A control can change while reading its label. Check the subrole
            // already returned by the later live focus read before posting.
            if let editor, current.fieldSubrole != editor.subrole {
                throw Problem("The editor changed. Stopped before sending more keys.")
            }
            if let progress {
                guard let editor, let field = current.field else {
                    throw Problem("The editor changed. Stopped before sending more keys.")
                }
                let state = try AX.Editor.cursor(field)
                // Recheck the document after the slower metadata and hit tests.
                guard try editor.matches(AX.Editor.read(current, named: editor.named, pid: pid)) else {
                    throw Problem("The editor changed. Stopped before sending more keys.")
                }
                try current.verifyEditor(KeyboardTarget.read(pid))
                switch try progress.receipt(state, recheck: { try editor.verifiedCursor(field, pid: pid) }) {
                case .ready: break
                case .pending: throw Delivery.pending
                case .changed: throw Problem("Text or selection changed. Check the editor before continuing.")
                }
            }
            return (current, measure ? current.window.flatMap(AX.frame) : nil)
        }.value
        try check(editor?.named?.center)
        guard pid == activePID else {
            throw Problem("Target changed while checking focus.")
        }
        if let field = editor?.named, let protectedWindow,
           WindowPointer.number(at: field.center) != Int(protectedWindow) {
            throw Problem("The selected window changed.")
        }
        if let displayBounds {
            guard let bounds,
                let index = DisplayRequest.owner(of: bounds, in: NSScreen.screens.map(screenRect)),
                screenRect(NSScreen.screens[index]) == displayBounds else {
                throw Problem("Choose the display with the focused window before typing.")
            }
        }
        guard !current.secure, !IsSecureEventInputEnabled() else { throw Problem("Secure input is active. Finish this step yourself.") }
        if let reason = (target ?? current).mismatch(current) { throw Problem(reason.rawValue) }
        return current
    }
    /// The first AX request in a new process can expose the window before
    /// its focused element. Wait only for a first edit or steering request.
    /// Never delay, replace or relax an established keyboard destination.
    func initialFocus(matching target: KeyboardTarget?) async throws -> KeyboardTarget {
        let pid = activePID
        let first = try await focus(matching: target)
        guard target == nil, first.field == nil, first.window != nil else { return first }
        let deadline = clockMS() + 180
        // Some applications expose their content tree only once an AX
        // client reads the application role. This never writes an attribute.
        await Task.detached(priority: .userInitiated) {
            let root = AXUIElementCreateApplication(pid)
            if AXUIElementSetMessagingTimeout(root, 0.08) == .success {
                _ = AX.value(root, kAXRoleAttribute)
            }
        }.value
        try Task.checkCancellation()
        while clockMS() < deadline {
            try await delay(16)
            guard clockMS() < deadline, pid == activePID else { break }
            let next = try await focus()
            guard pid == activePID, first.sameUnresolvedWindow(as: next), clockMS() <= deadline else { break }
            if next.field != nil { return next }
        }
        throw Problem("No focused control appeared in the same window. No input sent.")
    }

    // A named editable field has a semantic destination.
    // Focus that object directly, without guessing a caret position. Never
    // dispatch a click as a fallback after a focus request.
    func focusEditor(_ field: AX.PointerTarget, at p: CGPoint, from previous: KeyboardTarget,
                     withoutPress: Bool = false, page: WebDocument? = nil,
                     validate: @escaping @MainActor () throws -> Void) async throws {
        let pid = activePID
        let changed = Problem("The named field changed or cannot receive text. No keys sent.")
        guard let window = previous.window, CFEqual(window, field.window),
              let bounds = field.windowBounds, !previous.secure else { throw changed }
        let destination = previous.targeting(field.element)
        let alreadyFocused = previous.permits(destination)
        func current() throws {
            try check(p)
            try validate()
            guard activePID == pid, !IsSecureEventInputEnabled(),
                  protectedWindow.map({ Int($0) == WindowPointer.number(at: p) }) != false else { throw changed }
        }
        try current()
        try await move(p)
        let request = Task.detached(priority: .userInitiated) {
            let names = try AX.controlLabels(pid, rect: bounds)
            var writable: DarwinBoolean = false
            guard field.identifiesField(in: names, at: p),
                  AX.acceptsText(field.element),
                  !withoutPress || field.hasNoPressAction(),
                  alreadyFocused || (AXUIElementIsAttributeSettable(field.element,
                        kAXFocusedAttribute as CFString, &writable) == .success && writable.boolValue),
                  page.map({ WebDocument.read(previous, pid: pid) == $0 &&
                      WebDocument.read(destination, pid: pid) == $0 }) != false,
                  previous.permits(KeyboardTarget.read(pid)),
                  field.matches(try AX.pointerTarget(at: p, pid: pid))
            else { throw changed }
            try await MainActor.run {
                try current()
                if !alreadyFocused {
                    try self.checkInputDispatch()
                    self.lastDispatch = clockMS()
                }
            }
            try Task.checkCancellation()
            if !alreadyFocused {
                guard AXUIElementSetAttributeValue(field.element, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
                else { throw changed }
            }
        }
        try await withTaskCancellationHandler {
            try await request.value
        } onCancel: { request.cancel() }
        let deadline = clockMS() + 240
        repeat {
            try current()
            let now = try await focus()
            if destination.permits(now) {
                let hit = try await Task.detached(priority: .userInitiated) {
                    let hit = try AX.pointerTarget(at: p, pid: pid)
                    if let page, WebDocument.read(now, pid: pid) != page { throw changed }
                    guard !withoutPress || destination.permits(KeyboardTarget.read(pid)) else { throw changed }
                    return hit
                }.value
                try current()
                guard field.matches(hit) else { throw changed }
                onPointer(p, true)
                log("editor_focused", ["already": alreadyFocused])
                return
            }
            guard previous.permits(now) else { throw changed }
            try await delay(12)
        } while clockMS() < deadline
        throw changed
    }
    // Check immediately before an input, launch or activation. Never gate
    // releases, and never replay a partial gesture or an old focus choice.
    func checkInputDispatch() throws {
        try Task.checkCancellation()
        guard !possibleStop() else {
            throw Problem("Paused for a possible Stop. Check the result before continuing.")
        }
        try validatePlanCapture?()
    }

    // Hold new key-downs and tracking presses while speech is resolving
    // a probable Stop. Always let releases through. Callers must reacquire
    // the target after a withdrawn reading.
    func waitForStopDecision(tracking: Bool = false) async throws {
        try Task.checkCancellation()
        guard possibleStop() else { return }
        let start = clockMS()
        log(tracking ? "tracking_pause" : "key_pause", [:])
        repeat {
            guard clockMS() - start < 500 else {
                throw Problem("Paused for a possible Stop. Check the target before continuing.")
            }
            try await delay(5)
        } while possibleStop()
        try Task.checkCancellation()
        log(tracking ? "tracking_resume" : "key_resume", ["pause_ms": clockMS() - start])
    }

    typealias SelectionCheck = @MainActor () async throws -> Void

    // A late positive read can trigger one full verification of the
    // same editor. Never extend a pending receipt or accept a regression.
    struct EditCheck {
        private var previous: EditProgress.Receipt?
        private var deadline: Double
        init(at now: Double) { deadline = now + 180 }
        mutating func resume(at now: Double) {
            if previous != .pending { deadline = now + 180 }
        }

        mutating func pending(at now: Double) -> Bool {
            guard previous != .ready, now < deadline else { return false }
            previous = .pending
            return true
        }
        mutating func fresh(at now: Double, target: KeyboardTarget?, editor: KeyboardTarget?,
                            stopping: Bool = false) throws -> Bool {
            defer { previous = .ready }
            if now < deadline { return !stopping }
            guard previous == nil, let target, target.field != nil, target.window != nil,
                  target.document != .unsupported, let editor, target.permits(editor) else {
                throw Problem("Text verification timed out. Check the editor before continuing.")
            }
            resume(at: now)
            return false
        }
    }

    private func beforeKey(_ target: KeyboardTarget?, editor: AX.Editor?,
                           progress: EditProgress? = nil, page: WebDocument? = nil,
                           verifySelection: SelectionCheck? = nil) async throws -> KeyboardTarget {
        var read = EditCheck(at: clockMS())
        while true {
            if possibleStop() {
                try await waitForStopDecision()
                read.resume(at: clockMS())
            }
            do {
                var next = try await focus(matching: target, editor: editor, progress: progress,
                                           page: verifySelection == nil ? page : nil)
                if let verifySelection {
                    try await verifySelection()
                    if let page {
                        next = try await focus(matching: next, editor: editor, progress: progress, page: page)
                    } else { try check() }
                }
                try Task.checkCancellation()
                if progress != nil {
                    guard try read.fresh(at: clockMS(), target: target, editor: editor?.keyboard,
                                         stopping: possibleStop()) else { continue }
                } else if possibleStop() { continue }
                return next
            } catch Delivery.pending {
                guard read.pending(at: clockMS()) else {
                    throw Problem("Waiting for the previous text timed out. Check the editor before continuing.")
                }
                try await delay(2)
            }
        }
    }

    func press(_ spec: String, ms: Int = 0, target: KeyboardTarget?, editor: AX.Editor? = nil,
               selecting: Draft.Selection? = nil, page: WebDocument? = nil, verifySelection: SelectionCheck? = nil,
               deadline: Double? = nil) async throws {
        let selectionCheck: SelectionCheck?
        if let selecting, selecting.page != nil {
            selectionCheck = {
                try await Task.detached(priority: .userInitiated) { try selecting.verifyBeforeDispatch() }.value
                try await verifySelection?()
            }
        } else { selectionCheck = verifySelection }
        _ = try await beforeKey(target, editor: editor, progress: selecting.map { EditProgress($0.before, exact: true) },
                                page: page, verifySelection: selectionCheck)
        guard held == nil, let receiver = NSRunningApplication(processIdentifier: activePID),
              !receiver.isTerminated else { throw Problem("Keyboard target unavailable.") }
        if let selecting {
            guard KeyStroke.selectsAll(spec), selecting.pid == activePID else {
                throw Problem("Selection target changed. No keys sent.")
            }
        }
        if let selecting, selecting.usesRangeSetter, ms == 0 {
            // Choose one delivery path. A restored caret is indistinguishable
            // from an ignored shortcut, so never send a second selection.
            try await selecting.apply(on: self, deadline: deadline)
            return
        }
        // Only a physical shortcut needs an unambiguous layout mapping.
        let k = try KeyStroke(spec)
        if let deadline, clockMS() >= deadline {
            throw Problem("Direction expired while checking focus. Give a fresh instruction.")
        }
        try checkInputDispatch()
        let timer = ms > 0 ? Task { try await delay(ms) } : nil
        let press = HeldKey(receiver: receiver, key: k, timer: timer)
        nextEvent().key(k, true)
        held = press
        defer { releaseKey(press) }
        if let timer {
            // An early release must wake the action even if the recognizer
            // later withdraws its Stop. Never finish the rest of a cut-short hold.
            await withTaskCancellationHandler {
                _ = await timer.result
            } onCancel: { timer.cancel() }
            try Task.checkCancellation()
            guard held?.id == press.id else { throw Problem("Key hold interrupted. Check the result.") }
        }
    }
    func type(_ value: String, target: KeyboardTarget, editor: AX.Editor, cursor: EditCursor?,
              page: WebDocument? = nil, verifySelection: SelectionCheck? = nil, posted: ((String) -> Void)? = nil) async throws {
        guard value.utf8.count <= 5000, !value.isEmpty else {
            throw Problem("Type up to 5,000 bytes per action.")
        }
        guard editor.keyboard.permits(target), editor.permits(value) else {
            throw Problem("Use a multiline text area for line breaks or tabs. No text sent.")
        }
        let k = KeyStroke.text
        var remaining = value[...]
        var receiver = target
        var progress = cursor.map { EditProgress($0) }
        var firstSelection = verifySelection
        while !remaining.isEmpty {
            receiver = try await beforeKey(receiver, editor: editor, progress: progress, page: page, verifySelection: firstSelection)
            firstSelection = nil
            let chunk = pace.takeText(&remaining)
            // Recheck after the focus await. Keep the down/up pair
            // uninterrupted so cancellation cannot leave a held key.
            try checkInputDispatch()
            nextEvent().key(k, true, chunk)
            nextEvent().key(k, false, chunk)
            log("text_chunk", ["utf16": chunk.utf16.count])
            progress?.posted(chunk)
            posted?(chunk)
            if !remaining.isEmpty {
                // With verified text and caret, begin the next focus check
                // sooner. An unacknowledged edit still blocks the next post.
                try await waitForPace { current in
                    current == .fast && progress != nil ? 4 : [75, 22, 7][current.rawValue]
                }
            }
        }
    }
    typealias Stroke = (surface: AX.PointerTarget, sight: Sight, trail: StrokeEvidence)

    func move(_ p: CGPoint, drag: Bool = false, stroke: Stroke? = nil,
              validate: @MainActor () throws -> Void = {}) async throws {
        try check(p)
        // Animate only our overlay. The user's cursor may be on another display.
        let start = drag ? (dragState?.point ?? p) : (lastMove ?? CGPoint(x: p.x + 18, y: p.y + 25))
        let duration = drag ? max(180, pace.motion * 2) : pace.motion
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // Still redraw a stationary overlay once. Never collapse a held drag.
        let steps = !drag && (reduced || lastMove == p) ? 1 : max(1, duration / 10)
        for i in 1...steps {
            try checkContext(p)
            let t = Double(i) / Double(steps)
            let k = t * t * (3 - 2 * t)
            let here = CGPoint(x: start.x + (p.x - start.x) * k, y: start.y + (p.y - start.y) * k)
            if drag {
                try checkInputDispatch()
                try check(here)
                guard let gesture = dragState?.pointer, gesture.receiver.processIdentifier == activePID
                else { throw Problem("Drag interrupted.") }
                try await gesture.checkDrag(here, matching: stroke?.surface)
                guard dragState?.pointer === gesture, activePID == gesture.receiver.processIdentifier else {
                    throw Problem("Drag interrupted.")
                }
                let step = try gesture.event(.leftMouseDragged, at: here)
                let up = try gesture.event(.leftMouseUp, at: here)
                try validate()
                try checkContext(here)
                try checkInputDispatch()
                // A takeover during delivery must release this point once.
                dragState = (gesture, here, up)
                nextEvent().send(step)
                guard dragState?.pointer === gesture else { throw Problem("Drag interrupted.") }
                if i == steps, let stroke {
                    // Balance the last dispatch before UI work or another
                    // permission query can separate the drag and release.
                    stroke.trail.dispatched(k, at: lastDispatch)
                    lastMove = here
                    release()
                    return
                }
            }
            let presented = clockMS()
            onPointer(here, false)
            if let stroke {
                let sent = lastDispatch
                stroke.trail.dispatched(k, at: sent)
                repeat {
                    try checkInputDispatch()
                    try checkContext(here)
                    guard let pointer = dragState?.pointer, pointer.receiver.processIdentifier == activePID,
                          stroke.sight.error == nil, clockMS() - sent < 220 else {
                        throw Problem("Stroke interrupted. Check the drawing before continuing.")
                    }
                    _ = try stroke.trail.observe(stroke.sight.latest)
                    if stroke.trail.waiting { try await delay(5) }
                } while stroke.trail.waiting
            }
            if i < steps {
                // A visual checkpoint already consumes part of this interval.
                // Keep one suspension per step and never catch up in a burst.
                try await delay(max(1, duration / steps - Int(clockMS() - presented)))
            }
        }
        lastMove = p
    }
    private func pointer(pid: pid_t, target: AX.PointerTarget, point: CGPoint) throws -> WindowPointer {
        let route = try WindowPointer(pid: pid, target: target, point: point)
        if let protectedWindow, Int(protectedWindow) != route.id {
            throw Problem("The selected window changed. No input sent.")
        }
        return route
    }
    @discardableResult
    func click(_ p: CGPoint, op: String = "click", expected: String? = nil,
               target: AX.PointerTarget? = nil, named: Target? = nil,
               requireNative: Bool = false, observeDirected: Bool = false,
               validateReceiver: (@MainActor () async throws -> Void)? = nil,
               afterDirected: (@MainActor () -> Void)? = nil,
               prepare: (@MainActor () throws -> Void)? = nil) async throws -> Press {
        try check(p)
        let pid = activePID
        var selected = target
        if selected == nil, op != "move" {
            selected = try await Task.detached(priority: .userInitiated) {
                try AX.pointerTarget(at: p, pid: pid)
            }.value
        }
        let titleWindow: Int?
        if let selected, selected.title != nil {
            let id = WindowPointer.number(at: p)
            try checkTitleWindow(id, at: p, pid: pid, target: selected)
            titleWindow = id
        } else {
            titleWindow = nil
        }
        try await move(p)
        return try await pressPointer(p, op: op, expected: expected, target: selected, named: named,
                                   titleWindow: titleWindow, requireNative: requireNative,
                                   observeDirected: observeDirected, validateReceiver: validateReceiver,
                                   afterDirected: afterDirected, prepare: prepare)
    }
    private func checkTitleWindow(_ id: Int, at p: CGPoint, pid: pid_t, target: AX.PointerTarget) throws {
        guard let bounds = target.windowBounds, id > 0,
              protectedWindow.map({ Int($0) == id }) != false,
              protectedRect?.contains(target.bounds) != false, displayBounds?.contains(target.bounds) != false,
              WindowPointer.number(at: p) == id, WindowPointer.owns(id, pid: pid, frame: bounds)
        else { throw Problem("The named button’s window changed. No click sent.") }
    }

    enum Press { case stale, native, directed }
    private func pressPointer(_ p: CGPoint, op: String, expected: String? = nil,
                              target: AX.PointerTarget? = nil, named: Target? = nil, window: TrackingWindow? = nil,
                              titleWindow: Int? = nil, requireNative: Bool = false,
                              observeDirected: Bool = false,
                              validateReceiver: (@MainActor () async throws -> Void)? = nil,
                              afterDirected: (@MainActor () -> Void)? = nil,
                              prepare: (@MainActor () throws -> Void)? = nil,
                              valid: @escaping @MainActor () -> Bool = { true }) async throws -> Press {
        try checkContext(p)
        let pid = activePID
        let (current, usePress) = try await Task.detached(priority: .userInitiated) {
            let name = titleWindow == nil ? nil : expected
            let current = try AX.pointerTarget(at: p, pid: pid, namedButton: name)
            if let window, !window.matches(pid) {
                throw Problem("Target window changed during tracking.")
            }
            guard target?.matches(current) != false else {
                throw Problem("Control changed during motion. No click sent.")
            }
            return (current, ["click", "hit", "track"].contains(op) && current.pressable())
        }.value
        if let expected, !current.label.isEmpty, current.label.canonical != expected.canonical {
            throw Problem("Control changed during motion. No click sent.")
        }
        if requireNative, op != "click" || target == nil || !usePress || current.textEntry
            || current.windowButton != nil || Local.risk(current.label) {
            throw Problem("This action requires a verified native control. No click sent.")
        }
        if titleWindow != nil, !usePress {
            throw Problem("The named button can no longer be pressed. No click sent.")
        }
        if op == "track" && Local.risk(current.label) {
            throw Problem("Sensitive target. Click it yourself to continue.")
        }
        try await validateReceiver?()
        try checkContext(p)
        guard activePID == pid else { throw Problem("Target changed during motion.") }
        guard valid() else { return .stale }
        if op == "hit", let button = current.windowButton {
            guard usePress, target?.windowButton == button, expected?.canonical == button.name else {
                throw Problem("Window control changed. No click sent.")
            }
        }
        if op == "move" {
            let surface = try pointer(pid: pid, target: current, point: p)
            let move = try surface.event(.mouseMoved, at: p, count: 0)
            try check(p)
            try checkInputDispatch()
            try prepare?()
            nextEvent().send(move)
            return .directed
        }
        // Never switch routes after a press could have reached the receiver.
        let select = !usePress && op == "hit" && target != nil && expected == current.label &&
            named?.selectableRole == current.role && current.windowBounds?.origin != .zero
        if usePress || select {
            let button = current.element
            // Keep the short hit-test timeout. Native button actions can take longer to acknowledge.
            guard AXUIElementSetMessagingTimeout(button, 0.42) == .success else {
                throw Problem("Button unavailable. No press sent.")
            }
            let press = Task.detached(priority: .userInitiated) { () throws -> AXError? in
                if select, let named {
                    try current.checkSelection(named, at: p, pid: pid)
                }
                if titleWindow != nil {
                    guard let fresh = try? AX.pointerTarget(at: p, pid: pid, namedButton: expected),
                          current.matches(fresh), fresh.pressable()
                    else { throw Problem("The named button changed before pressing. No click sent.") }
                }
                let proceed = try await MainActor.run {
                    try self.check(p)
                    guard self.activePID == pid else { throw Problem("Target changed under the pointer.") }
                    if let titleWindow { try self.checkTitleWindow(titleWindow, at: p, pid: pid, target: current) }
                    if select, let id = self.protectedWindow, Int(id) != WindowPointer.number(at: p) {
                        throw Problem("The selected window changed. No selection sent.")
                    }
                    guard valid() else { return false }
                    try self.checkInputDispatch()
                    try prepare?()
                    self.lastDispatch = clockMS()
                    return true
                }
                guard proceed else { return nil }
                try Task.checkCancellation()
                let result = AX.Activation(element: button, select: select).perform()
                if select, result == .success {
                    try Task.checkCancellation()
                    guard AX.value(button, kAXSelectedAttribute) as? Bool == true, current.checkContainer(after: true),
                          let hit = try? AX.pointerTarget(at: p, pid: pid), current.matches(hit) else {
                        throw Problem("Couldn’t confirm the selected item. Check the result.")
                    }
                }
                return result
            }
            let result = try await withTaskCancellationHandler {
                try await press.value
            } onCancel: { press.cancel() }
            try Task.checkCancellation()
            guard let result else { return .stale }
            guard result == .success else {
                throw Problem("The app didn’t confirm the press. Check the control before retrying.")
            }
            if select {
                try check(p)
                guard activePID == pid else { throw Problem("Check the selection in the original window.") }
            }
            onPointer(p, true)
            log("click", select ? ["source": "selected_item"] : [:])
            return .native
        }
        let right = op == "right"
        let surface = try pointer(pid: pid, target: current, point: p)
        for i in 1...(op == "double" ? 2 : 1) {
            if i > 1 { try surface.checkSurface(p) }
            let down = try surface.event(right ? .rightMouseDown : .leftMouseDown, at: p, count: i)
            let up = try surface.event(right ? .rightMouseUp : .leftMouseUp, at: p, count: i)
            try check(p)
            guard valid() else { return .stale }
            try checkInputDispatch()
            if i == 1 { try prepare?() }
            nextEvent().send(down)
            // The first pair may take effect even if a double-click is interrupted.
            nextEvent().send(up) { if i == 1 { afterDirected?() } }
            if op == "double" && i == 1 {
                try await delay(45)
                let fresh = try await Task.detached(priority: .userInitiated) {
                    try AX.pointerTarget(at: p, pid: pid)
                }.value
                guard activePID == pid, current.matches(fresh) else {
                    throw Problem("Control changed after the first click. Stopped.")
                }
            }
        }
        onPointer(p, true)
        // A process event monitor can receive input that no view handles.
        // Tracking can check a subsequent visual response separately.
        if op == "track" || (observeDirected && ["click", "hit"].contains(op)) { return .directed }
        log("pointer_unconfirmed", [:])
        throw Problem("Click sent without confirmation. Check the result before continuing.")
    }

    // Only a stroke with verified visual evidence can return normally.
    // Return those exact pixels so a later redraw cannot replace the proof.
    @discardableResult
    func drag(_ a: CGPoint, _ b: CGPoint, target: AX.PointerTarget? = nil, strokeIn sight: Sight? = nil,
              windowID: Int? = nil, reference: Frame? = nil,
              prepare: (@MainActor () throws -> Void)? = nil,
              validate: @MainActor () throws -> Void = {}) async throws -> Frame {
        try await move(a)
        try check(a)
        try check(b)
        let pid = activePID
        let (start, end) = try await Task.detached(priority: .userInitiated) {
            try (AX.pointerTarget(at: a, pid: pid), AX.pointerTarget(at: b, pid: pid))
        }.value
        try check(a)
        guard activePID == pid, CFEqual(start.window, end.window),
            start.windowBounds == end.windowBounds, target?.matches(start) != false else {
            throw Problem("Drag target changed. No drag sent.")
        }
        let gesture = try pointer(pid: pid, target: start, point: a)
        try gesture.checkSurface(b)
        var stroke: Stroke?
        if let sight {
            try start.requireDrawingArea()
            guard target != nil, start.matches(end), gesture.id == windowID,
                  CGPreflightScreenCaptureAccess(), sight.error == nil, let frame = sight.latest, let reference,
                  frame.retainsSurface(reference, area: start.bounds.intersection(gesture.frame)) else {
                throw Problem("Choose one unchanged, visible drawing surface. No stroke sent.")
            }
            try validate()
            try gesture.checkSurface(a)
            let scope = start.bounds.intersection(gesture.frame).intersection(protectedRect ?? frame.rect)
            stroke = (start, sight, try StrokeEvidence(frame, from: a, to: b, inside: scope))
        }
        let down = try gesture.event(.leftMouseDown, at: a)
        let up = try gesture.event(.leftMouseUp, at: a)
        try check(a)
        try checkInputDispatch()
        try prepare?()
        dragState = (gesture, a, up)
        defer { if dragState?.pointer === gesture { release() } }
        nextEvent().send(down)
        guard dragState?.pointer === gesture else { throw Problem("Drag interrupted.") }
        try await delay(30)
        try await move(b, drag: true, stroke: stroke, validate: validate)
        try check(b)
        if stroke == nil {
            guard dragState?.pointer === gesture else { throw Problem("Drag interrupted.") }
            release()
        } else if dragState != nil {
            throw Problem("Stroke interrupted.")
        }
        onPointer(b, true)
        if let stroke {
            let released = lastDispatch
            repeat {
                try checkContext(b)
                guard activePID == pid, stroke.sight.error == nil else { throw Problem("Drawing surface changed.") }
                try gesture.checkSurface(b)
                if try stroke.trail.observe(stroke.sight.latest, released: released) {
                    try await gesture.checkDrag(b, matching: start)
                    try checkContext(b)
                    guard activePID == pid, stroke.sight.error == nil,
                          let settled = stroke.sight.latest,
                          try stroke.trail.observe(settled, released: released) else { break }
                    try validate()
                    log("stroke_observed", [:])
                    return settled
                }
                try await delay(9)
            } while clockMS() - released < 420
        }
        log("pointer_unconfirmed", [:])
        throw Problem("Drag sent without confirmation. Check the result before continuing.")
    }
    func scroll(_ n: Int, at location: CGPoint? = nil, side: String = "", page: Bool = false,
                observed: (keyboard: KeyboardTarget, bounds: CGRect, page: WebDocument?)? = nil,
                prepare: (@MainActor () throws -> Void)? = nil) async throws {
        try check()
        let pid = activePID
        let focus: KeyboardTarget
        let bounds: CGRect
        if let observed {
            focus = observed.keyboard
            bounds = observed.bounds
        } else {
            let reading = await Task.detached(priority: .userInitiated) {
                let target = KeyboardTarget.read(pid)
                return (target, target.window.flatMap(AX.frame))
            }.value
            guard let window = reading.1 else { throw Problem("Focus a window before scrolling.") }
            focus = reading.0
            bounds = window
        }
        let point: CGPoint
        let windowArea = protectedRect.map { bounds.intersection($0) } ?? bounds
        let visible = displayBounds.map { windowArea.intersection($0) } ?? windowArea
        guard !visible.isEmpty else { throw Problem("Choose the display with the focused window.") }
        if let location { point = location }
        else if side.isEmpty, let lastMove { point = lastMove }
        else {
            point = ScrollRegion.point(in: visible, side: side, prior: lastMove)
        }
        try check(point)
        guard n != 0 else { return }
        let changed = Problem("Scroll target changed. No scroll sent.")
        guard activePID == pid, visible.contains(point), !focus.secure else { throw changed }
        let pane = try await Task.detached(priority: .userInitiated) {
            let pane = try AX.scrollPane(at: point, pid: pid)
            guard AX.frame(pane.window) == bounds, pane.matchesReceiver(focus, current: KeyboardTarget.read(pid))
            else { throw changed }
            return pane
        }.value
        try check(point)
        guard activePID == pid else { throw changed }
        if !side.isEmpty && !ScrollRegion.matches(pane.viewport, side: side, in: bounds) {
            throw Problem("I couldn’t verify the requested side pane. Point inside the pane first.")
        }
        let distance = page ? max(1, Int(pane.viewport.height * 0.84)) * n.signum() : n
        let target = pane.destination(for: distance)
        guard target != pane.current else { throw Problem(n > 0 ? "Already at the top." : "Already at the bottom.") }
        onPointer(point, false)
        let operation = Task.detached(priority: .userInitiated) {
            let fresh = try AX.scrollPane(at: point, pid: pid)
            let live = KeyboardTarget.read(pid)
            guard pane.matches(fresh), AX.frame(fresh.window) == bounds, fresh.matchesReceiver(focus, current: live) else {
                throw changed
            }
            if let observed {
                let hit = WebDocument.scope(from: fresh.hit, in: fresh.window, pid: pid)
                guard observed.page.map({ hit.document == $0 && WebDocument.read(live, pid: pid) == $0 }) ?? !hit.inWeb,
                      fresh.matchesPage(observed.page, pid: pid),
                      fresh.matchesReceiver(focus, current: KeyboardTarget.read(pid)) else { throw changed }
            }
            try await MainActor.run {
                try self.check(point)
                guard self.activePID == pid else { throw changed }
                if let id = self.protectedWindow {
                    guard WindowPointer.number(at: point) == Int(id),
                          WindowPointer.owns(Int(id), pid: pid, frame: bounds) else { throw changed }
                }
                try self.checkInputDispatch()
                try prepare?()
                self.lastDispatch = clockMS()
            }
            try Task.checkCancellation()
            // One write only. An uncertain acknowledgement must never trigger another gesture.
            let uncertain = Problem("Scroll not confirmed. Check the pane before retrying.")
            guard AXUIElementSetAttributeValue(fresh.bar, kAXValueAttribute as CFString,
                                              NSNumber(value: target)) == .success else { throw uncertain }
            for _ in 0..<6 {
                try Task.checkCancellation()
                guard let window = AX.focused(pid), CFEqual(window, pane.window),
                    let value = AX.value(fresh.bar, kAXValueAttribute) as? Double,
                    (pane.low...pane.high).contains(value) else { throw uncertain }
                if let viewport = AX.frame(fresh.area), let document = AX.frame(fresh.content),
                   pane.confirms(target: target, value: value, viewport: viewport, document: document) {
                    let live = KeyboardTarget.read(pid)
                    guard AX.frame(pane.window) == bounds,
                          let bar = AX.value(fresh.area, kAXVerticalScrollBarAttribute), CFEqual(bar, fresh.bar),
                          let items = AX.value(fresh.area, kAXContentsAttribute) as? [AXUIElement],
                          items.count == 1, CFEqual(items[0], fresh.content),
                          live.window.map({ CFEqual($0, pane.window) }) == true, !live.secure,
                          focus.document.permits(live.document),
                          observed.map({ fresh.matchesPage($0.page, pid: pid) }) != false,
                          observed?.page.map({ WebDocument.read(live, pid: pid) == $0 }) != false
                    else { throw uncertain }
                    return
                }
                try await delay(16)
            }
            throw uncertain
        }
        try await withTaskCancellationHandler {
            try await operation.value
        } onCancel: { operation.cancel() }
        try check(point)
        guard activePID == pid else { throw Problem("Focus changed. Check the pane before retrying.") }
        log("scroll_verified", [:])
    }
    func track(_ color: String, seconds: Int, sight: Sight) async throws {
        try check()
        let pid = activePID
        guard let window = await Task.detached(priority: .userInitiated, operation: {
            TrackingWindow(pid)
        }).value else {
            throw Problem("Focus a single window to follow the target.")
        }
        let bounds = protectedRect?.intersection(window.bounds) ?? window.bounds
        guard !bounds.isEmpty else { throw Problem("The selected window moved.") }
        var frameNum = 0
        var previous: CGPoint?
        var hits = 0
        let until = clockMS() + Double(seconds) * 1000
        let interval = 1000.0 / 30
        var original: Frame.Swatch?
        var recent: (frame: Frame.Reference, point: CGPoint)?
        func locate(_ sample: Frame) async throws -> CGPoint? {
            try Task.checkCancellation()
            // A directed press already located the next target while checking
            // its response. Reuse only that image, without retaining its buffer.
            if let prior = recent {
                if prior.frame.sameImage(sample) {
                    recent = (sample.reference, prior.point)
                    return prior.point
                }
                guard prior.frame.permits(sample) else {
                    throw Problem("The screen changed during tracking. Check the window before continuing.")
                }
            }
            let scan = Task.detached(priority: .userInitiated) {
                sample.swatch(color: color, inside: bounds)
            }
            let found = await withTaskCancellationHandler {
                await scan.value
            } onCancel: { scan.cancel() }
            try Task.checkCancellation()
            guard let found else { return nil }
            if let original {
                guard found.resembles(original) else {
                    throw Problem("The moving target changed appearance. Check the window before continuing.")
                }
            } else {
                original = found
            }
            recent = (sample.reference, found.center)
            return found.center
        }
        func newPosition(_ p: CGPoint) -> Bool {
            previous.map { hypot($0.x - p.x, $0.y - p.y) > 6 } ?? true
        }
        var deferred = false
        var resumed = -Double.infinity
        while clockMS() < until {
            if deferred || possibleStop() {
                try await waitForStopDecision(tracking: true)
                resumed = clockMS()
                guard resumed < until else { break }
                deferred = false
                frameNum = 0
            }
            try checkContext()
            if let reason = sight.error { throw Problem(reason) }
            // Free the first capture surface before animation and feedback.
            let p: CGPoint
            do {
                guard let frame = sight.latest, frame.number != frameNum,
                      frame.latestObservationMS >= resumed else {
                    try await delay(4)
                    continue
                }
                frameNum = frame.number
                guard let found = try await locate(frame), newPosition(found) else { continue }
                p = found
            }
            // A fresher capture may have invalidated the last dispatch after
            // travel. Do not replay the animation at an unchanged destination.
            if lastMove != p { try await move(p) }
            try checkContext(p)
            guard clockMS() < until else { break }
            // Refresh the aim after the pointer animation. A late capture may
            // already be one frame behind, even when it just reached the queue.
            // Reserve two milliseconds for dispatch. Idle confirmation can
            // refresh unchanged pixels without creating a new observation.
            let limit = min(until, clockMS() + interval)
            while let old = sight.latest, clockMS() + 2 - old.freshnessMS >= interval, clockMS() < limit {
                try await delay(2)
            }
            guard activePID == pid, let sample = sight.latest, sight.error == nil else {
                throw Problem("Target window or screen capture changed during tracking.")
            }
            let updated = try await locate(sample)
            frameNum = sample.number
            guard let aim = updated, newPosition(aim) else { continue }
            let evidence = sample.reference
            let posted = try await pressPointer(aim, op: "track", window: window, valid: { [self] in
                // A partial may arrive during motion or the AX lookup. Drop
                // this aim and hit-test again after a new screen observation.
                guard !possibleStop() else { deferred = true; return false }
                let latest = sight.latest
                let now = clockMS()
                return activePID == pid && now < until && sight.error == nil &&
                    evidence.permitsTracking(latest, since: resumed, at: now, maximumAge: interval - 2)
            })
            guard posted != .stale else {
                frameNum = 0
                if !deferred { try await delay(2) }
                continue
            }
            lastMove = aim
            let sent = lastDispatch
            // Native activation alone is not sufficient for repeated input.
            // Require a post-dispatch image in which the target has moved.
            var responded = false
            var checked = frameNum
            repeat {
                try checkContext(aim)
                guard activePID == pid, sight.error == nil else {
                    throw Problem("Target window or screen capture changed. Stopped.")
                }
                if let next = sight.latest, next.number != checked {
                    checked = next.number
                    if next.confirmsDeparture(from: sample, after: sent, at: aim, color: color) {
                        // A raw event has no native acknowledgement. A color pulse
                        // or a disappearing target alone cannot justify a repeat.
                        if posted == .directed {
                            guard let fresh = try await locate(next), hypot(fresh.x - aim.x, fresh.y - aim.y) > 6
                            else { continue }
                            try Task.checkCancellation()
                            log("target_relocated", ["frame": next.number])
                        }
                        responded = true
                        break
                    }
                }
                try await delay(4)
            } while clockMS() < sent + 350
            guard responded else {
                log("tracking_unconfirmed", ["changes": hits])
                throw Problem("No visible response at the target. Check the window before retrying.")
            }
            hits += 1
            previous = aim
            if seconds == 1 { break }
            try await waitForPace(since: sent, until: until)
        }
        log("tracking_end", ["clicks": hits])
        if hits == 0 { throw Problem("No single \(color) target found in the active window.") }
    }
    private struct TrackingWindow: @unchecked Sendable {
        let element: AXUIElement
        let bounds: CGRect
        init?(_ pid: pid_t) {
            guard let window = AX.focused(pid), let rect = AX.frame(window) else { return nil }
            element = window
            bounds = rect
        }
        func matches(_ pid: pid_t) -> Bool {
            guard let current = AX.focused(pid) else { return false }
            return CFEqual(element, current) && AX.frame(current) == bounds
        }
    }
}


enum ScrollRegion {
    static func point(in bounds: CGRect, side: String, prior: CGPoint?) -> CGPoint {
        let fraction: CGFloat = side == "left" ? 0.12 : side == "right" ? 0.88 : 0.5
        if let prior, bounds.contains(prior), side.isEmpty || (side == "left" && prior.x < bounds.minX + bounds.width * 0.25)
            || (side == "right" && prior.x > bounds.maxX - bounds.width * 0.25) { return prior }
        return CGPoint(x: bounds.minX + bounds.width * fraction, y: bounds.midY)
    }

    static func matches(_ pane: CGRect, side: String, in frame: CGRect) -> Bool {
        guard !pane.isEmpty, !frame.isEmpty, frame.contains(pane) else { return false }
        switch side {
        case "left": return pane.midX < frame.midX && pane.maxX < frame.maxX
        case "right": return pane.midX > frame.midX && pane.minX > frame.minX
        default: return false
        }
    }
}
