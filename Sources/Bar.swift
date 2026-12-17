import Cocoa

@MainActor final class ControlPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
/// Text selection and controls keep their normal behaviour. The rest of the glass is a drag handle.
@MainActor private final class BarSurface: NSView {
    var expand: () -> Void = {}
    var started: () -> Void = {}
    var moved: () -> Void = {}
    var dropped: (CGPoint) -> Void = { _ in }
    private var offset = CGPoint.zero
    private var dragging = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if hit is NSButton || hit is NSTextView || (hit as? NSTextField)?.isEditable == true { return hit }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        offset = event.locationInWindow
        dragging = false
    }
    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        let cursor = window.convertPoint(toScreen: event.locationInWindow)
        let origin = CGPoint(x: cursor.x - offset.x, y: cursor.y - offset.y)
        if !dragging && hypot(origin.x - window.frame.minX, origin.y - window.frame.minY) < 3 { return }
        if !dragging { started() }
        dragging = true
        var position = origin
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) }),
           let ceiling = BarLayout(screen: screen).cameraCeiling {
            position.y = min(position.y, ceiling - window.frame.height)
        }
        window.setFrameOrigin(position)
        moved()
    }
    override func mouseUp(with event: NSEvent) {
        if !dragging && event.clickCount == 2 { expand() }
        if dragging, let window { dropped(window.convertPoint(toScreen: event.locationInWindow)) }
        dragging = false
    }
}
// Stop already supplies its own visible acknowledgement. Deliver an
// accessibility press directly to its normal target without playing a
// synthetic click before the task can be cancelled.
@MainActor private final class StopButton: NSButton {
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, !isHiddenOrHasHiddenAncestor, window != nil,
              let action, let target else { return false }
        return sendAction(action, to: target)
    }
}

@MainActor final class Bar: NSObject, NSTextFieldDelegate {
    let panel = ControlPanel(
        contentRect: NSRect(origin: .zero, size: BarSize.small.size), styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered, defer: false)
    enum Destination {
        case microphone, screen, control, retry, openRouter
    }
    var onResolve: (Destination) -> Void = { _ in }
    private var destination: Destination?
    let resolve = NSButton()
    let field = NSTextField()
    let status = NSTextField(labelWithString: "Ready")
    let mode = NSTextField(labelWithString: "LOCAL")
    let usageHint = NSTextField(labelWithString: "")
    private var noticeExpiry: Task<Void, Never>?
    var modelEnabled = false {
        didSet {
            updateShortcutHelp()
            updateControls()
        }
    }
    var onContinueUsage: (ModelUsage) -> Void = { _ in }
    var reviewedRequestsThrough: Int? {
        didSet {
            guard oldValue != reviewedRequestsThrough else { return }
            updateShortcutHelp()
            updateControls()
        }
    }
    private var usageCheckpoint: ModelUsage.Checkpoint? { usage.pendingCheckpoint(approvedThrough: reviewedRequestsThrough) }
    private var callsPaused: Bool { modelEnabled && usageCheckpoint != nil }
    var usage = ModelUsage() {
        didSet {
            if usageCheckpoint != oldValue.pendingCheckpoint(approvedThrough: reviewedRequestsThrough)
                || usage.exhausted != oldValue.exhausted {
                updateShortcutHelp()
                updateControls()
            }
            guard usage.tenths > oldValue.tenths else { return }
            noticeExpiry?.cancel()
            noticeExpiry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                self?.noticeExpiry = nil
                self?.updateControls()
            }
            updateControls()
        }
    }
    let stop: NSButton = StopButton()
    let mic = NSButton(), gear = NSButton(), keyboard = NSButton()
    private(set) var approve = NSButton()
    private weak var pendingApproval: NSButton?
    let rim = ActivityRim()
    private let symbol = NSImageView()
    private(set) var preferredSize = BarSize.small
    private(set) var size = BarSize.small
    private var transient: BarPhase?
    private var reset: Task<Void, Never>?
    private var message = "Ready"
    private var setupTitle = ""
    private var activity = "Working"
    private var composing = false
    var onResize: (BarSize) -> Void = { _ in }
    private let icon = NSImageView(frame: NSRect(x: 10, y: 16, width: 33, height: 33))
    // Top centre relative to the display. Temporary expansion can clamp the
    // visible frame, but only an actual drag or redock changes this preference.
    private var freeAnchors = [UInt32: CGPoint]()
    private(set) var selectedDisplay: NSScreen?
    private var isWorking = false
    private var finishingQuestion = false
    private var preparing = false
    private var isListening = false
    private var state = "LOCAL"
    var onDragStart: () -> Void = {}
    var onMove: () -> Void = {}
    private let testBadge = NSImageView()
    var testActive = false { didSet { testBadge.isHidden = !testActive } }
    var onTest: () -> Void = {}
    var onFlag: () -> Void = {}
    var onReveal: () -> Void = {}
    var onWindows: () -> Void = {}
    // The receiver can cancel work before AppKit clears and resigns the field.
    // Only confirmed submissions reach this callback. App choices have no editor.
    var onSubmit: (String, () -> Void) -> Void = { _, finish in finish() }
    var onMic: () -> Void = {}, onStop: () -> Void = {},
        onGear: () -> Void = {}, onClose: () -> Void = {}, onApprove: () -> Void = {}
    var onScreen: (NSScreen) -> Void = { _ in }
    var isEditing: Bool { panel.isKeyWindow && field.currentEditor() != nil }
    override init() {
        super.init()
        panel.level = .statusBar
        panel.animationBehavior = .none
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.title = "FRIDAY"
        let glass = NSGlassEffectView(frame: panel.contentView!.bounds)
        glass.cornerRadius = 22
        glass.style = .regular
        let v = BarSurface(frame: glass.bounds)
        v.autoresizingMask = [.width, .height]
        v.expand = { [weak self] in self?.toggleTyping() }
        v.started = { [weak self] in self?.onDragStart() }
        v.moved = { [weak self] in self?.onMove() }
        v.dropped = { [weak self] point in self?.snap(at: point) }
        glass.contentView = v
        panel.contentView = glass
        v.addSubview(symbol)
        rim.frame = v.bounds
        rim.autoresizingMask = [.width, .height]
        rim.setAccessibilityElement(false)
        rim.setAccessibilityRole(.levelIndicator)
        rim.setAccessibilityLabel("Microphone input")
        v.addSubview(rim)
        icon.image = NSApp.applicationIconImage
        icon.toolTip = "Drag to move. Double-click to toggle typing."
        icon.setAccessibilityLabel("FRIDAY")
        v.addSubview(icon)
        testBadge.image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "Test logging active")
        testBadge.contentTintColor = .systemRed
        testBadge.wantsLayer = true
        testBadge.layer?.backgroundColor = NSColor.white.cgColor
        testBadge.layer?.cornerRadius = 6
        testBadge.toolTip = "Test session active • Commands and replies are saved on this Mac"
        testBadge.isHidden = true
        v.addSubview(testBadge)
        field.frame = NSRect(x: 47, y: 30, width: 244, height: 23)
        field.font = .systemFont(ofSize: 15, weight: .medium)
        field.isBordered = false
        field.focusRingType = .none
        field.drawsBackground = false
        field.textColor = .labelColor
        field.placeholderString = "Ask FRIDAY…"
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.lineBreakMode = .byClipping
        field.target = self
        field.action = #selector(send)
        field.delegate = self
        field.setAccessibilityLabel("Ask FRIDAY")
        v.addSubview(field)
        func make(
            _ b: NSButton, _ name: String, _ label: String, _ x: CGFloat, _ y: CGFloat, _ action: Selector,
            _ color: NSColor = .labelColor
        ) {
            b.image = NSImage(systemSymbolName: name, accessibilityDescription: label)?
                .withSymbolConfiguration(.init(pointSize: b === gear ? 15 : 18, weight: .medium))
            b.toolTip = label
            b.setAccessibilityLabel(label)
            b.target = self
            b.action = action
            b.contentTintColor = color
            b.frame = NSRect(x: x, y: y, width: 30, height: 30)
            b.isBordered = false
            b.imageScaling = .scaleProportionallyDown
            v.addSubview(b)
        }
        make(keyboard, "keyboard", "Type a command", 0, 0, #selector(toggleTyping))
        make(mic, "mic", "Start listening  ⌘D", 0, 0, #selector(microphone))
        make(stop, "stop.circle.fill", "Stop task and listening  Esc Esc", 0, 0, #selector(halt), .systemRed)
        // Act on contact so a held Stop click never prolongs an action.
        stop.sendAction(on: .leftMouseDown)
        make(gear, "ellipsis", "Size, displays and settings", 0, 0, #selector(more), .secondaryLabelColor)
        status.frame = NSRect(x: 47, y: 7, width: 258, height: 17)
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        status.maximumNumberOfLines = 1
        v.addSubview(status)
        usageHint.font = .systemFont(ofSize: 10, weight: .medium)
        usageHint.textColor = .secondaryLabelColor
        usageHint.maximumNumberOfLines = 1
        usageHint.isHidden = true
        v.addSubview(usageHint)
        mode.frame = NSRect(x: 319, y: 7, width: 96, height: 17)
        mode.font = .systemFont(ofSize: 11, weight: .semibold)
        mode.textColor = .labelColor
        mode.alignment = .right
        v.addSubview(mode)
        resolve.frame = NSRect(x: 289, y: 2, width: 135, height: 25)
        resolve.bezelStyle = .rounded
        resolve.font = .systemFont(ofSize: 12, weight: .medium)
        resolve.target = self
        resolve.action = #selector(resolveSetup)
        resolve.isHidden = true
        v.addSubview(resolve)
        approve.frame = NSRect(x: 318, y: 2, width: 105, height: 25)
        v.addSubview(approve)
        approve.isHidden = true
        updateControls()
    }
    // A child panel keeps the same nonactivating contract as the bar, even on a button click.
    let appPicker = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)

    func showApps(_ labels: [String]) throws {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: labels.count * 34 + 20))
        for (index, label) in labels.enumerated() {
            let button = NSButton(title: "\(index + 1)   \(label)", target: self, action: #selector(chooseApp))
            button.tag = index + 1
            button.toolTip = label
            button.alignment = .left
            button.cell?.lineBreakMode = .byTruncatingMiddle
            button.frame = NSRect(x: 10, y: view.bounds.height - 42 - CGFloat(index * 34), width: 400, height: 30)
            view.addSubview(button)
        }
        guard let screen = panel.screen ?? selectedDisplay ?? NSScreen.screens.first else {
            throw Problem("Show the FRIDAY bar to choose an app.")
        }
        let layout = layout(on: screen)
        let frame = CGRect(origin: layout.choices(size: view.frame.size, bar: panel.frame), size: view.frame.size)
        guard layout.visible.contains(frame), frame.maxY <= (layout.cameraCeiling ?? layout.visible.maxY),
              !panel.frame.intersects(frame) else {
            throw Problem("Move the bar to an edge and try again. No room to show the choices safely.")
        }
        present(view, on: screen)
    }

    // The full action stays attached to the bar until the user decides.
    // A plain, read-only text view wraps long runs and scrolls without taking focus.
    private weak var reviewContent: NSScrollView?
    static func reviewView(_ text: String, limit: CGSize) -> NSScrollView {
        let scroll = NSScrollView(frame: NSRect(origin: .zero, size: limit))
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.scrollerStyle = .legacy
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let size = scroll.contentSize
        let body = NSTextView(frame: NSRect(origin: .zero, size: size))
        body.isRichText = false
        body.isEditable = false
        body.isSelectable = false
        body.drawsBackground = false
        body.font = .systemFont(ofSize: 14, weight: .medium)
        body.textColor = .labelColor
        body.textContainerInset = CGSize(width: 12, height: 12)
        body.isHorizontallyResizable = false
        body.isVerticallyResizable = true
        body.minSize = .zero
        body.maxSize = CGSize(width: size.width, height: .greatestFiniteMagnitude)
        body.textContainer?.widthTracksTextView = true
        body.string = text
        body.setAccessibilityLabel("Review this step before continuing")
        scroll.documentView = body
        if let layout = body.layoutManager, let container = body.textContainer {
            layout.ensureLayout(for: container)
            let needed = ceil(layout.usedRect(for: container).maxY + 2 * body.textContainerInset.height)
            let height = min(limit.height, max(54, needed))
            scroll.setFrameSize(CGSize(width: limit.width, height: height))
            scroll.tile()
            body.minSize = CGSize(width: 0, height: height)
            body.setFrameSize(CGSize(width: scroll.contentSize.width, height: max(height, needed)))
            layout.ensureLayout(for: container)
            body.sizeToFit()
        }
        body.scrollToBeginningOfDocument(nil)
        return scroll
    }

    // Draw only the proposed geometry. No capture or app content enters
    // the review artwork. Keep window-relative coordinates and aspect ratio.
    struct LinePreview {
        let window: CGRect
        let surface: CGRect
        let paths: [(CGPoint, CGPoint)]

        func transform(in size: CGSize) -> CGAffineTransform {
            let scale = min((size.width - 8) / window.width, (size.height - 8) / window.height)
            return CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                tx: size.width / 2 - window.midX * scale, ty: size.height / 2 - window.midY * scale)
        }
        func image(_ size: CGSize) -> NSImage {
            NSImage(size: size, flipped: true) { box in
                let transform = transform(in: box.size)
                let outline = NSBezierPath(roundedRect: window.applying(transform), xRadius: 5, yRadius: 5)
                NSColor(srgbRed: 0.16, green: 0.17, blue: 0.28, alpha: 1).setFill()
                outline.fill()
                NSColor.white.setFill()
                surface.applying(transform).fill()
                let drawing = NSBezierPath()
                for (start, end) in paths {
                    drawing.move(to: start.applying(transform))
                    drawing.line(to: end.applying(transform))
                }
                drawing.lineCapStyle = .round
                drawing.lineWidth = 2.1
                TakeoffPalette.action.setStroke()
                drawing.stroke()
                return true
            }
        }
    }

    static func reviewLayout(_ detail: String, preview: LinePreview?, limit: CGSize) throws
        -> (container: NSView, text: NSScrollView) {
        guard let preview else {
            let text = reviewView(detail, limit: limit)
            return (text, text)
        }
        let height = min(154, floor(limit.height * 0.47))
        guard height >= 80, limit.width >= 180, !preview.window.isEmpty, !preview.surface.isEmpty,
            preview.window.contains(preview.surface), !preview.paths.isEmpty,
            preview.paths.allSatisfy({ preview.surface.contains($0.0) && preview.surface.contains($0.1) }) else {
            throw Problem("Cannot show the proposed path. No action taken.")
        }
        let text = reviewView(detail, limit: CGSize(width: limit.width, height: limit.height - height))
        let view = NSView(frame: CGRect(x: 0, y: 0, width: limit.width, height: text.frame.height + height))
        let diagram = NSImageView(frame: CGRect(x: 0, y: text.frame.height, width: limit.width, height: height))
        diagram.image = preview.image(diagram.frame.size)
        diagram.setAccessibilityLabel("Proposed path in the selected area. Action details follow.")
        view.addSubview(diagram)
        view.addSubview(text)
        return (view, text)
    }

    func showReview(_ detail: String, preview: LinePreview? = nil) throws {
        guard panel.isVisible, !appPicker.isVisible, let screen = panel.screen ?? selectedDisplay else {
            throw Problem("Show the FRIDAY bar to review this step. No action taken.")
        }
        let bounds = screen.visibleFrame
        let room = self.layout(on: screen).reviewRoom(bar: panel.frame)
        guard room >= 54 else { throw Problem("No room to review this step. No action taken.") }
        let limit = CGSize(width: min(460, bounds.width), height: min(preview == nil ? 300 : 386, room))
        let layout = try Self.reviewLayout(detail, preview: preview, limit: limit)
        reviewContent = layout.text
        present(layout.container, on: screen)
    }

    var reviewVisible: Bool {
        panel.isVisible && appPicker.isVisible && reviewContent?.window === appPicker
    }

    private func present(_ view: NSView, on screen: NSScreen) {
        let origin = layout(on: screen).choices(size: view.frame.size, bar: panel.frame)
        appPicker.setFrame(NSRect(origin: origin, size: view.frame.size), display: false)
        let glass = NSGlassEffectView(frame: view.bounds)
        glass.cornerRadius = 18
        glass.contentView = view
        appPicker.contentView = glass
        appPicker.isOpaque = false
        appPicker.backgroundColor = .clear
        appPicker.hidesOnDeactivate = false
        appPicker.becomesKeyOnlyIfNeeded = true
        panel.addChildWindow(appPicker, ordered: .above)
        appPicker.orderFrontRegardless()
        updateControls()
    }

    @objc private func chooseApp(_ sender: NSButton) {
        guard appPicker.isVisible, sender.window === appPicker else { return }
        onSubmit(String(sender.tag)) {}
    }

    func dismissApps() {
        panel.removeChildWindow(appPicker)
        appPicker.orderOut(nil)
        appPicker.contentView = nil
        updateControls()
    }

    func ready(_ message: String, _ state: String = "LOCAL") {
        destination = nil
        resolve.isHidden = true
        self.state = state
        self.message = message
        if state == "ACTIVE" || state == "PAUSED" || state == "HEARING" || state == "HOLD" {
            clearFeedback()
        }
        updateControls()
    }

    func action(_ name: String) {
        activity = name
        ready(name, "ACTIVE")
    }

    private func clearFeedback() {
        reset?.cancel()
        reset = nil
        transient = nil
    }

    func feedback(_ result: BarPhase?) {
        clearFeedback()
        transient = result
        updateControls()
        guard result != nil else { return }
        reset = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1250)) } catch { return }
            self?.transient = nil
            self?.updateControls()
        }
    }

    func offer(_ action: Destination, title: String) {
        guard approve.isHidden else { return }
        destination = action
        setupTitle = title
        resolve.setAccessibilityLabel(title)
        resolve.isHidden = false
        updateControls()
    }

    var canRefreshDesktopSetup: Bool {
        state == "SETUP" && (destination == .screen || destination == .control)
            && phase == .idle && !finishingQuestion
    }

    func setup(_ access: DesktopAccess, stopped: Bool) {
        let prefix = stopped ? "Stopped • " : ""
        if access.complete {
            ready(prefix + "Screen capture unavailable", "SETUP")
            offer(.retry, title: "Retry capture")
        } else {
            let remaining: String
            if !access.screen { remaining = "Allow Screen Recording" }
            else if !access.accessibility { remaining = "Allow Accessibility" }
            else { remaining = "Check keyboard and mouse access" }
            ready(prefix + remaining, "SETUP")
            offer(access.screen ? .control : .screen, title: "Set up · " + (access.screen || access.control ? "1/2" : "0/2"))
        }
    }

    @objc func resolveSetup() {
        if let destination, approve.isHidden { onResolve(destination) }
    }

    var showShortcutUnavailable = false { didSet { updateShortcutHelp() } }
    var voiceShortcutUnavailable = false { didSet { updateShortcutHelp() } }
    var shortcutWarning: String? {
        var issues: [String] = []
        if showShortcutUnavailable { issues.append("Show or hide shortcut unavailable. Choose another in Settings.") }
        if voiceShortcutUnavailable { issues.append("Command–D unavailable in other apps. Use the microphone button.") }
        return issues.isEmpty ? nil : issues.joined(separator: " ")
    }

    // Keep conflicts discoverable across setup, capture and ordinary status updates.
    private func updateShortcutHelp() {
        let usageHelp = modelEnabled && usage.exhausted ? "OpenRouter limit reached. Local commands still work."
            : callsPaused ? "OpenRouter paused. Review usage in this menu." : nil
        let warnings = [shortcutWarning, usageHelp].compactMap { $0 }
        let issue = warnings.isEmpty ? nil : warnings.joined(separator: " ")
        gear.toolTip = issue ?? "Size, displays and settings"
        gear.setAccessibilityHelp(issue)
        gear.contentTintColor = issue == nil ? .secondaryLabelColor : .systemOrange
        mic.toolTip = (isListening ? "Mute microphone" : "Start listening") + (voiceShortcutUnavailable ? "" : "  ⌘D")
    }

    func listening(_ yes: Bool) {
        guard yes != isListening else { return }
        isListening = yes
        clearFeedback()
        mic.image = NSImage(systemSymbolName: yes ? "mic.fill" : "mic",
                            accessibilityDescription: yes ? "Mute" : "Listen")?
            .withSymbolConfiguration(.init(pointSize: 19, weight: .medium))
        mic.contentTintColor = yes ? TakeoffPalette.voice : .labelColor
        updateShortcutHelp()
        mic.setAccessibilityValue(yes ? "Listening" : "Off")
        mic.setAccessibilityLabel(yes ? "Mute microphone" : "Start listening")
        updateControls()
    }

    func mutedForUsage() {
        if ["MIC ON", "HEARING", "START"].contains(state) { ready("Microphone off") }
    }

    func startingMic(_ value: Bool) {
        preparing = value
        updateControls()
    }

    func working(_ active: Bool, finishingQuestion: Bool = false) {
        isWorking = active
        self.finishingQuestion = finishingQuestion
        updateControls()
    }

    private var phase: BarPhase {
        if let transient { return transient }
        if isWorking || preparing || !approve.isHidden || appPicker.isVisible { return .working }
        return isListening ? .listening : .idle
    }

    private func updateControls() {
        resolve.isHidden = destination == nil || (transient != nil && preferredSize != .large && !composing)
        let expanded = composing || !approve.isHidden || state == "HOLD"
            || state == "CHOOSE" || appPicker.isVisible
        let needsSetup = !resolve.isHidden && preferredSize == .mini
        let next: BarSize = expanded ? .large : (needsSetup ? .small : preferredSize)
        if next != size {
            size = next
            panel.setContentSize(next.size)
            if let screen = selectedDisplay {
                restorePosition(on: screen)
                return  // place also lays out the resized controls.
            }
        }
        let large = size == .large, mini = size == .mini
        let width = size.size.width, height = size.size.height
        let cy: CGFloat = large ? 47 : height / 2
        let phase = self.phase
        rim.show(phase, listening: isListening)
        let busy = isWorking || finishingQuestion || preparing || !approve.isHidden || appPicker.isVisible
        stop.isHidden = !busy
        let first = width - 39
        gear.frame.origin = CGPoint(x: first, y: cy - 15)
        stop.frame.origin = CGPoint(x: first - 32, y: cy - 15)
        // A second click during Done or Stopped must not start the mic.
        let reserveStop = busy || transient != nil
        mic.frame.origin = CGPoint(x: first - (reserveStop ? 64 : 32), y: cy - 15)
        keyboard.isHidden = mini || (large && preferredSize == .large) || (large && expanded && !composing)
        keyboard.frame.origin = CGPoint(x: mic.frame.minX - 32, y: cy - 15)
        let keyTitle = large ? "Collapse typing" : "Type a command"
        keyboard.toolTip = keyTitle
        keyboard.setAccessibilityLabel(keyTitle)
        keyboard.image = NSImage(systemSymbolName: large ? "chevron.up" : "keyboard", accessibilityDescription: keyTitle)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
        let right = (keyboard.isHidden ? mic : keyboard).frame.minX - 4
        icon.frame = NSRect(x: 8, y: (height - 32) / 2, width: 32, height: 32)
        testBadge.frame = NSRect(x: 28, y: icon.frame.maxY - 10, width: 12, height: 12)
        field.isHidden = !large
        field.frame = NSRect(x: 45, y: 35, width: max(20, right - 45), height: 23)
        field.placeholderString = "Type and press Return"
        let needsAccess = !resolve.isHidden
        let reviewing = !approve.isHidden
        if needsAccess {
            resolve.title = large ? setupTitle : destination == .retry ? "Retry" : "Set up"
            resolve.toolTip = message
            resolve.frame = large ? NSRect(x: width - 146, y: 5, width: 135, height: 25) :
                NSRect(x: 43, y: cy - 13, width: min(93, right - 43), height: 26)
        }
        approve.frame.origin = CGPoint(x: width - 116, y: 5)
        let limit = needsAccess ? resolve.frame.minX - 5 : reviewing ? approve.frame.minX - 5 : width - 93
        let title: String
        let glyph: String
        switch phase {
        case .listening: (title, glyph) = ("Listening", "mic.fill")
        case .working:
            if preparing && !isWorking { (title, glyph) = ("Starting", "hourglass") }
            else if state == "HOLD" { (title, glyph) = ("Review", "hand.raised.fill") }
            else if state == "CHOOSE" { (title, glyph) = ("Choose", "list.bullet") }
            else if ["DEEPSEEK", "WATCHING"].contains(state) { (title, glyph) = ("Viewing", "eye.fill") }
            else { (title, glyph) = (activity, "cursorarrow.rays") }
        case .done: (title, glyph) = ("Done", "checkmark.circle.fill")
        case .stopped: (title, glyph) = ("Stopped", "stop.circle")
        case .idle:
            if state == "PAUSED" || needsAccess { (title, glyph) = ("Paused", "exclamationmark.triangle") }
            else if state == "START" { (title, glyph) = ("Starting", "hourglass") }
            else { (title, glyph) = ("Ready", "checkmark") }
        }
        let showSymbol = (mini && (phase == .working || state == "PAUSED")) || phase == .done || phase == .stopped
        icon.isHidden = mini && showSymbol
        symbol.isHidden = !showSymbol
        symbol.frame = NSRect(x: mini ? 17 : 42, y: large ? 9 : cy - 8, width: 16, height: 16)
        symbol.image = NSImage(systemSymbolName: glyph, accessibilityDescription: title)
        symbol.contentTintColor = phase.tint
        symbol.toolTip = title
        status.isHidden = mini || (!large && needsAccess && transient == nil)
        let x: CGFloat = showSymbol ? 62 : 44
        status.frame = NSRect(x: x, y: large ? 8 : cy - 9, width: max(1, (large ? limit : right) - x), height: 18)
        status.font = .systemFont(ofSize: large ? 12 : 13, weight: large ? .regular : .medium)
        let detail = state == "HEARING" || state == "CHOOSE" || state == "HOLD" || needsAccess || state == "PAUSED"
        status.stringValue = large && transient == nil && (detail || phase == .idle) ? message : title
        if state == "PAUSED" && !large { status.stringValue = "Paused" }
        status.textColor = .labelColor
        status.toolTip = message
        status.setAccessibilityLabel(title + " · " + message)
        // Keep review, setup and transient states unobstructed. Mini
        // keeps the details in its menu and leaves the buttons in place.
        let notice = (noticeExpiry != nil || callsPaused) && !detail && !reviewing && transient == nil
        usageHint.isHidden = !notice || mini || large
        if notice {
            let hint = callsPaused ? "Calls paused" : usage.notice
            let summary = (callsPaused ? "OpenRouter paused · " : "") + "This launch · " + usage.requestSummary + " · " + usage.costSummary
            if large {
                status.stringValue = callsPaused ? hint + " · " + status.stringValue : status.stringValue + " · " + hint
                status.toolTip = summary
            } else if !mini {
                status.frame.origin.y += 6
                usageHint.stringValue = hint
                usageHint.toolTip = summary
                usageHint.frame = NSRect(x: x, y: cy - 16, width: right - x, height: 13)
            }
            status.setAccessibilityLabel(title + " · " + summary)
        }
        mode.isHidden = !large || needsAccess || reviewing
        mode.frame = NSRect(x: width - 93, y: 9, width: 78, height: 16)
        if isListening { mode.stringValue = "Mic on" }
        else if let screen = selectedDisplay, let index = NSScreen.screens.firstIndex(of: screen) {
            mode.stringValue = "Display \(index + 1)"
        } else { mode.stringValue = "On device" }
        mode.textColor = isListening ? TakeoffPalette.voice : .secondaryLabelColor
        panel.setAccessibilityLabel("FRIDAY, " + title)
    }

    func level(_ n: Double) { rim.sample(n) }

    func resize(_ value: BarSize) {
        if isEditing { panel.makeFirstResponder(nil); panel.resignKey() }
        preferredSize = value
        composing = false
        updateControls()
        onResize(value)
    }

    @objc func toggleTyping() {
        if size == .large {
            if preferredSize == .large { resize(.small) }
            else { resize(preferredSize) }
        } else { focus() }
    }
    func review(_ yes: Bool) {
        // A delayed AppKit action must identify the proposal it started on.
        if yes && approve.isHidden {
            guard let host = approve.superview else { return }
            let next = NSButton(title: "Allow once", target: self, action: #selector(allowOnce(_:)))
            next.bezelStyle = .rounded
            next.frame = approve.frame
            host.replaceSubview(approve, with: next)
            approve = next
            pendingApproval = next
        }
        if !yes { pendingApproval = nil }
        approve.isHidden = !yes
        if !yes && reviewContent != nil {
            reviewContent = nil
            dismissApps()
        }
        if yes { destination = nil; resolve.isHidden = true; clearFeedback() }
        updateControls()
    }
    func focus() {
        composing = true
        updateControls()
        panel.makeKey()
        panel.makeFirstResponder(field)
    }
    private func layout(on screen: NSScreen) -> BarLayout {
        BarLayout(screen: screen)
    }

    private func displayID(_ screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    private func place(_ screen: NSScreen, free: CGPoint?, remember: Bool) {
        let layout = layout(on: screen)
        let placement = layout.placement(size: panel.frame.size, free: free)
        panel.setFrameOrigin(placement.origin)
        selectedDisplay = screen
        if remember {
            freeAnchors[displayID(screen)] = placement.docked ? nil :
                CGPoint(x: panel.frame.midX - screen.frame.minX, y: panel.frame.maxY - screen.frame.minY)
        }
        if appPicker.isVisible {
            appPicker.setFrameOrigin(layout.choices(size: appPicker.frame.size, bar: panel.frame))
        }
        updateControls()
        onMove()
    }

    private func restorePosition(on screen: NSScreen) {
        let origin = freeAnchors[displayID(screen)].map {
            CGPoint(x: screen.frame.minX + $0.x - panel.frame.width / 2,
                    y: screen.frame.minY + $0.y - panel.frame.height)
        }
        place(screen, free: origin, remember: false)
    }

    func show(_ screen: NSScreen) {
        restorePosition(on: screen)
        panel.orderFrontRegardless()
    }

    func snap(at cursor: CGPoint) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) })
                ?? panel.screen ?? selectedDisplay else { return }
        let changed = selectedDisplay.map(displayID) != displayID(screen)
        place(screen, free: panel.frame.origin, remember: true)
        if changed { onScreen(screen) }
    }

    @objc func redock() {
        if let screen = selectedDisplay ?? panel.screen { place(screen, free: nil, remember: true) }
    }

    @objc private func chooseScreen(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UInt32,
              let screen = NSScreen.screens.first(where: { displayID($0) == id }) else { return }
        show(screen)
        onScreen(screen)
    }

    private var canContinue: Bool {
        callsPaused && !isWorking && !finishingQuestion && !preparing && !isListening
            && approve.isHidden && !appPicker.isVisible
    }

    @objc func continueUsage(_ sender: NSMenuItem) {
        guard canContinue, let shown = sender.representedObject as? ModelUsage, shown == usage else { return }
        onContinueUsage(shown)
    }

    func options() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ symbol: String, _ action: Selector) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            return item
        }
        _ = add("Type a Command…", "keyboard", #selector(typeCommand))
        for option in BarSize.allCases {
            let item = add(option.title, ["smallcircle.filled.circle", "capsule", "rectangle.expand.vertical"][option.rawValue], #selector(chooseSize))
            item.tag = option.rawValue
            item.state = option == preferredSize ? .on : .off
        }
        menu.addItem(.separator())
        for (index, screen) in NSScreen.screens.enumerated() {
            let item = add("Display \(index + 1) · \(screen.localizedName)", "display", #selector(chooseScreen))
            item.representedObject = displayID(screen)
            item.state = selectedDisplay.map(displayID) == displayID(screen) ? .on : .off
        }
        _ = add("Choose Window…", "macwindow.on.rectangle", #selector(windows))
        _ = add("Return to Top Centre", "arrow.up.to.line", #selector(redock))
        menu.addItem(.separator())
        if testActive { _ = add("Mark a Problem", "flag", #selector(markProblem)) }
        _ = add(testActive ? "End Test Session" : "Start Test Session…",
                testActive ? "stop.circle" : "record.circle", #selector(toggleTest))
        _ = add("Show Latest Test Log", "doc.text.magnifyingglass", #selector(revealLog))
        menu.addItem(.separator())
        if shortcutWarning != nil {
            _ = add("Shortcut unavailable…", "exclamationmark.triangle", #selector(settings))
        }
        if usage.requests > 0 {
            menu.addItem(.sectionHeader(title: "This launch · " + usage.requestSummary))
            menu.addItem(withTitle: usage.costSummary, action: nil, keyEquivalent: "")
            if usage.unconfirmed > 0 {
                menu.addItem(withTitle: "\(usage.unconfirmed) without cost confirmation", action: nil, keyEquivalent: "")
            }
            if modelEnabled, let checkpoint = usageCheckpoint {
                if canContinue {
                    let item = add(checkpoint.title, "play.circle", #selector(continueUsage))
                    item.representedObject = usage
                    item.toolTip = "Allow future paid requests this launch. No task or microphone will restart."
                } else {
                    menu.addItem(withTitle: "OpenRouter paused. Review when idle with the mic off.",
                                 action: nil, keyEquivalent: "")
                }
            } else if usage.exhausted {
                menu.addItem(withTitle: "OpenRouter limit reached. Local commands still work.", action: nil, keyEquivalent: "")
            }
        }
        _ = add("Settings…", "gearshape", #selector(settings))
        _ = add("Hide FRIDAY", "eye.slash", #selector(hide))
        return menu
    }

    func endTyping() {
        composing = false
        panel.makeFirstResponder(nil)
        panel.resignKey()
        updateControls()
    }

    @objc func typeCommand() { focus() }
    @objc func chooseSize(_ item: NSMenuItem) {
        if let value = BarSize(rawValue: item.tag) { resize(value) }
    }
    @objc func more() {
        options().popUp(positioning: nil, at: NSPoint(x: gear.bounds.midX, y: gear.bounds.minY), in: gear)
    }

    @objc func toggleTest() { onTest() }
    @objc func markProblem() { onFlag() }
    @objc func revealLog() { onReveal() }
    @objc func windows() { onWindows() }

    @objc func send() {
        let value = field.stringValue
        guard !value.trim.isEmpty else { return }
        onSubmit(value) {
            field.stringValue = ""
            endTyping()
        }
    }
    @objc func microphone() { onMic() }
    @objc func settings() { onGear() }
    @objc func halt() { onStop() }
    @objc func hide() { onClose() }
    // Consume before calling out. Stop remains available if speech holds the review.
    func consumeApproval(_ sender: NSButton) -> Bool {
        guard sender === pendingApproval, sender.window === panel, sender.isEnabled,
              !sender.isHiddenOrHasHiddenAncestor else { return false }
        pendingApproval = nil
        sender.isEnabled = false
        return true
    }
    @objc private func allowOnce(_ sender: NSButton) {
        guard reviewVisible, consumeApproval(sender) else { return }
        onApprove()
    }
    #if TAKEOFF_TESTING
    func allow() {
        guard let action = approve.action, let target = approve.target else { return }
        _ = approve.sendAction(action, to: target)
    }
    #endif
}
