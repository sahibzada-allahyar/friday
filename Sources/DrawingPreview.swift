import AppKit
import UniformTypeIdentifiers

/// This window consumes clicks over generated content. It cannot forward
/// them to the desktop. A drag changes only the local proposal.
@MainActor private final class DrawingCanvas: NSView {
    weak var owner: DrawingPreview?
    var page: DrawingPage { didSet { cancelMove() } }
    private var move: DrawingMove?
    private var ink: DrawingInk?
    private var candidate: CGImage? { didSet { needsDisplay = true } }

    init(_ drawing: Drawing) throws {
        page = try DrawingPage(drawing)
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Drawing preview")
        toolTip = "Shift-drag to draw. Drag a shape, path or label to move it. Release outside to cancel."
        setAccessibilityHelp(toolTip)
    }
    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
    override func mouseDown(with event: NSEvent) {
        cancelMove()
        guard owner?.canEdit == true else { return }
        if event.modifierFlags.contains(.shift) {
            ink = DrawingInk(page: page, at: point(event), in: bounds)
        } else {
            move = DrawingMove(page: page, at: point(event), in: bounds)
        }
    }
    override func mouseDragged(with event: NSEvent) {
        if let ink {
            if !ink.append(point(event)) { cancelMove() }
            needsDisplay = true
            return
        }
        guard let move else { return }
        candidate = move.preview(at: point(event), backing: window?.backingScaleFactor ?? 1)
    }
    override func mouseUp(with event: NSEvent) {
        defer { cancelMove() }
        guard let owner, owner.canEdit else { return }
        do {
            if let result = try ink?.proposal(at: point(event)) ?? move?.proposal(at: point(event)) {
                owner.commit(result)
            }
        } catch { owner.report("Couldn’t add this stroke. Try a shorter line or a simpler drawing.") }
    }
    override func rightMouseDown(with event: NSEvent) { cancelMove() }
    func cancelMove() {
        move = nil
        if ink != nil { ink = nil; needsDisplay = true }
        if candidate != nil { candidate = nil }
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if let candidate { context.draw(candidate, in: bounds) }
        else { page.paint(in: context, bounds: bounds) }
        ink?.paint(in: context)
    }
}

@MainActor final class DrawingPreview: NSObject {
    private var output: DrawingExport
    private var history: DrawingHistory
    private var layout: DrawingLayout?
    var context: DrawingRequest.Context { history.context }
    private let undo = NSButton()
    private let redo = NSButton()
    private let canvas: DrawingCanvas
    private let strip = NSVisualEffectView(frame: CGRect(origin: .zero, size: DrawingLayout.controls))
    private let window = NSPanel(contentRect: CGRect(origin: .zero, size: DrawingLayout.controls),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let save = NSPopUpButton(frame: .zero, pullsDown: true)
    private let label = NSTextField(labelWithString: "Drag to move")
    var onPickerChange: (NSSavePanel?) -> Void = { _ in }
    private var panel: NSSavePanel? {
        didSet { onPickerChange(panel) }
    }
    private var copying: Task<Void, Never>?
    fileprivate let report: (String) -> Void
    private let onDismiss: () -> Void
    var drawing: Drawing { output.drawing }
    var saving: Bool { output.pending != nil }
    var busy = false {
        didSet {
            if busy {
                cancelCopy()
                save.menu?.cancelTrackingWithoutAnimation()
                canvas.cancelMove()
            }
            updateControls()
        }
    }
    fileprivate var canEdit: Bool { !busy && copying == nil && !saving && panel == nil && !output.closed && window.isVisible }

    init(_ drawing: Drawing, context: DrawingRequest.Context = .init(),
         report: @escaping (String) -> Void, dismiss: @escaping () -> Void) throws {
        output = DrawingExport(drawing)
        history = DrawingHistory(drawing, context: context)
        canvas = try DrawingCanvas(drawing)
        self.report = report
        onDismiss = dismiss
        super.init()
        canvas.owner = self
        window.level = .floating
        window.animationBehavior = .none
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.isMovable = false
        window.ignoresMouseEvents = false
        strip.material = .hudWindow
        strip.appearance = NSAppearance(named: .vibrantDark)
        strip.state = .active
        strip.wantsLayer = true
        strip.layer?.cornerRadius = 12
        strip.layer?.masksToBounds = true
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.lineBreakMode = .byTruncatingTail
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let dismissButton = NSButton(title: "Dismiss", target: self, action: #selector(dismissed))
        save.addItem(withTitle: "Export")
        save.setAccessibilityLabel("Copy or save drawing")
        for format in Drawing.CopyFormat.allCases {
            let item = NSMenuItem(title: format.rawValue, action: #selector(copyPressed(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = format
            save.menu?.addItem(item)
        }
        save.menu?.addItem(.separator())
        for format in DrawingExport.Format.allCases {
            let item = NSMenuItem(title: "Save \(format.name)…", action: #selector(savePressed(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = format
            save.menu?.addItem(item)
        }
        for (button, symbol, name) in [(undo, "arrow.uturn.backward", "Undo drawing edit"), (redo, "arrow.uturn.forward", "Redo drawing edit")] {
            button.title = ""
            button.bezelStyle = .accessoryBarAction
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)
            button.toolTip = name
            button.setAccessibilityLabel(name)
            button.target = self
            button.action = #selector(restore(_:))
        }
        updateControls()
        let row = NSStackView(views: [undo, redo, label, save, dismissButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.detachesHiddenViews = false
        row.translatesAutoresizingMaskIntoConstraints = false
        for button in [undo, redo, save, dismissButton] {
            row.setVisibilityPriority(.mustHold, for: button)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.setContentHuggingPriority(.required, for: .horizontal)
        }
        strip.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: strip.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: strip.trailingAnchor, constant: -14),
            row.centerYAnchor.constraint(equalTo: strip.centerYAnchor),
        ])
        let container = NSView(frame: .zero)
        container.addSubview(canvas)
        container.addSubview(strip)
        window.contentView = container
    }

    func replace(with item: Drawing, context: DrawingRequest.Context = .init(), layout: DrawingLayout,
                 continuing: Bool = false) throws {
        guard !saving, panel == nil, !output.closed else { throw CancellationError() }
        let page = try DrawingPage(item)
        try Task.checkCancellation()
        if continuing { history.record(item, context: context) }
        else { history = DrawingHistory(item, context: context) }
        install(page)
        place(layout)
        window.displayIfNeeded()
    }

    private func updateControls() {
        label.stringValue = busy ? "Updating…" : copying != nil ? "Copying…" : "Shift-drag to draw"
        let enabled = !busy && copying == nil && !output.closed
        save.isEnabled = enabled
        let note = drawing.hasCurves ? " (curves as segments)" : ""
        for item in save.itemArray {
            if item.representedObject as? Drawing.CopyFormat == .elements {
                item.title = Drawing.CopyFormat.elements.rawValue + note
            } else if item.representedObject as? DrawingExport.Format == .excalidraw {
                item.title = "Save Excalidraw\(note)…"
            }
        }
        undo.isEnabled = enabled && history.canUndo
        redo.isEnabled = enabled && history.canRedo
    }

    fileprivate func commit(_ page: DrawingPage) {
        guard canEdit else { return }
        history.record(page.drawing)
        install(page)
    }

    @objc private func restore(_ button: NSButton) {
        guard canEdit, button === undo || button === redo else { return }
        do {
            var restored = history
            guard let page = try restored.restore(redo: button === redo),
                  let fitted = layout?.fitting(page.drawing.size) else { return }
            history = restored
            install(page)
            place(fitted)
        } catch { report("Couldn’t restore this drawing") }
    }

    // Replace the editable source, visible page and approved-save identity
    // together, whether the change was local or a completed refinement.
    private func install(_ page: DrawingPage) {
        cancelCopy()
        output.close()
        output = DrawingExport(page.drawing)
        canvas.page = page
        updateControls()
        canvas.needsDisplay = true
    }

    func place(_ layout: DrawingLayout) {
        guard !output.closed else { return }
        self.layout = layout
        canvas.cancelMove()
        let bounds = layout.canvas.union(layout.toolbar)
        window.setFrame(bounds, display: false)
        canvas.frame = layout.canvas.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        strip.frame = layout.toolbar.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        canvas.needsDisplay = true
        if !saving && !window.isVisible { window.orderFrontRegardless() }
    }

    func close() {
        cancelCopy()
        canvas.cancelMove()
        history = DrawingHistory(output.drawing)
        output.close()
        save.menu?.cancelTrackingWithoutAnimation()
        let open = panel
        open?.cancel(nil)
        panel = nil
        window.orderOut(nil)
    }

    @objc private func dismissed() {
        guard !saving, !output.closed else { return }
        onDismiss()
    }

    private func cancelCopy() {
        copying?.cancel()
        copying = nil
    }

    @objc private func copyPressed(_ item: NSMenuItem) {
        guard canEdit, let format = item.representedObject as? Drawing.CopyFormat else { return }
        canvas.cancelMove()
        let worker = Task.detached(priority: .userInitiated) { [drawing] in
            try drawing.representations(format, approximateCurves: drawing.hasCurves)
        }
        copying = Task { [weak self] in
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: { worker.cancel() }
            // Stop, replacement, dismissal or a new refinement cancels the
            // commit even when the last encoder finished before cancellation.
            guard !Task.isCancelled, let self else { return }
            self.copying = nil
            self.updateControls()
            guard self.canEdit else { return }
            do {
                try Self.publish(result.get(), to: .general)
                switch format {
                case .artwork: self.report("Artwork copied")
                case .vector: self.report("PDF and SVG copied")
                case .elements: self.report("Copied. Paste in Excalidraw.")
                }
            } catch Vector.Failure.path {
                self.report("Use Copy Artwork or Save SVG for this path.")
            } catch {
                self.report("Couldn’t copy the drawing")
            }
        }
        updateControls()
    }

    static func publish(_ representations: [(UTType, Data)], to board: NSPasteboard) throws {
        let item = NSPasteboardItem()
        guard !representations.isEmpty else { throw Vector.Failure.geometry }
        for (type, data) in representations {
            guard !data.isEmpty, item.setData(data, forType: .init(type.identifier)) else {
                throw Vector.Failure.geometry
            }
        }
        try Task.checkCancellation()
        board.prepareForNewContents(with: .currentHostOnly)
        guard board.writeObjects([item]) else { throw Problem("Clipboard unavailable.") }
    }

    @objc private func savePressed(_ item: NSMenuItem) {
        guard canEdit, let format = item.representedObject as? DrawingExport.Format else { return }
        guard let type = format == .svg ? UTType.svg : UTType(filenameExtension: format.rawValue) else {
            report("Can’t select a .\(format.rawValue) file here")
            return
        }
        let token: UUID
        do {
            guard let request = try output.begin(format, approximateCurves: drawing.hasCurves) else { return }
            token = request
        } catch Vector.Failure.path {
            report("Use Save SVG for this path.")
            return
        } catch {
            report("Couldn’t prepare the \(format.name) drawing")
            return
        }
        canvas.cancelMove()
        let dialog = NSSavePanel()
        dialog.allowedContentTypes = [type]
        dialog.allowsOtherFileTypes = false
        dialog.isExtensionHidden = false
        dialog.nameFieldStringValue = "FRIDAY Drawing.\(format.rawValue)"
        panel = dialog
        window.orderOut(nil)
        NSApp.activate()
        dialog.begin { [weak self, weak dialog] response in
            guard let self, let dialog, self.panel === dialog, self.output.pending == token else { return }
            self.panel = nil
            defer {
                if !self.output.closed {
                    self.window.orderFrontRegardless()
                }
            }
            do {
                if try self.output.finish(token, selected: response == .OK ? dialog.url : nil) {
                    self.report("\(format.name) saved")
                }
            } catch {
                self.report("Couldn’t save the \(format.name). Choose another destination.")
            }
        }
    }
}
