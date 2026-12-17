import AppKit

extension NSColor {
    static let aquaInk = TakeoffPalette.aqua
    static let charcoal = NSColor(srgbRed: 0.073, green: 0.090, blue: 0.115, alpha: 0.97)
    static func namedInk(_ s: String) -> NSColor? {
        let names: [String: NSColor] = [
            "white": .white, "black": .black, "teal": .systemTeal, "pink": .systemPink, "red": .systemRed,
            "blue": .systemBlue, "green": .systemGreen, "purple": .systemPurple, "yellow": .systemYellow,
            "orange": .systemOrange,
        ]
        if let c = names[s.lowercased()] { return c }
        guard s.count == 7, s.hasPrefix("#"), let h = Int(s.dropFirst(), radix: 16) else { return nil }
        return NSColor(
            srgbRed: CGFloat(h >> 16) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255,
            alpha: 1)
    }
}
@MainActor func screenRect(_ screen: NSScreen) -> CGRect {
    var r = screen.frame
    r.origin.y = (NSScreen.screens.first?.frame.maxY ?? 0) - r.maxY
    return r
}
struct OverlayColors {
    var foreground = NSColor.white, background = NSColor.charcoal, stroke = NSColor.aquaInk
    mutating func apply(_ args: String) {
        let tokens = args.split(separator: " ").map(String.init)
        guard tokens.count == 2 else { return }
        let text = NSColor.namedInk(tokens[0]), fill = NSColor.namedInk(tokens[1])
        if let text { foreground = text }
        if let fill { background = fill }
        // When both colors are given, keep the drawing paired with the
        // background. A foreground-only change must also work on a lone cue.
        if let ink = fill ?? text { stroke = ink }
    }
}

private func answerReadOnly(_ selector: Selector) -> Bool {
    let name = NSStringFromSelector(selector)
    return !name.hasPrefix("setAccessibility") && !name.hasPrefix("accessibilityPerform")
}

// The answers are drawn directly. Keep only a mark ID here, so a retained
// accessibility object cannot read an old answer after revision or dismissal.
@MainActor private final class AnswerText: NSAccessibilityElement {
    let id: UUID
    private weak var paint: OverlayPaint?
    init(_ id: UUID, on view: OverlayPaint) {
        self.id = id
        self.paint = view
        super.init()
        setAccessibilityRole(.staticText)
        setAccessibilityParent(view)
    }
    override func isAccessibilityElement() -> Bool { paint?.visibleAnswer(self) != nil }
    override func accessibilityValue() -> Any? { paint?.visibleAnswer(self)?.text }
    override func accessibilityFrame() -> NSRect { paint?.visibleAnswer(self)?.frame ?? .zero }
    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        answerReadOnly(selector) && super.isAccessibilitySelectorAllowed(selector)
    }
}

@MainActor class OverlayPaint: NSView {
    var marks = [OverlayMark]() { didSet { syncAnswers() } }
    var question: OverlayMark? { didSet { syncAnswers() } }
    private var nodes = [AnswerText]()
    private var displayed = [UUID: String]()
    fileprivate var textAttributes: [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3
        return [.font: NSFont.systemFont(ofSize: typeSize, weight: .medium),
                .foregroundColor: colors.foreground, .paragraphStyle: p]
    }
    // Keep the original for reflow, but draw and expose exactly the same excerpt.
    private func fittingText(_ mark: OverlayMark) -> String {
        let area = mark.bounds.insetBy(dx: 15, dy: 11)
        guard area.width > 0, area.height > 0, !area.isInfinite else { return "" }
        let attrs = textAttributes
        func fits(_ text: String) -> Bool {
            let size = (text as NSString).boundingRect(
                with: CGSize(width: area.width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs).size
            return size.width <= area.width && size.height <= area.height
        }
        if fits(mark.text) { return mark.text }
        var low = 0, high = mark.text.count
        while low < high {
            let mid = (low + high + 1) / 2
            if fits(mark.text.prefix(mid) + "…") { low = mid } else { high = mid - 1 }
        }
        return low > 0 ? mark.text.prefix(low) + "…" : ""
    }
    private var answers: [OverlayMark] {
        [marks.last { $0.op == "reply" }, question?.op == "question" ? question : nil].compactMap { $0 }
    }
    private func syncAnswers() {
        let ids = answers.map(\.id)
        guard ids != nodes.map(\.id) else { return }
        displayed = Dictionary(uniqueKeysWithValues: answers.map { ($0.id, fittingText($0)) })
        nodes = ids.map { id in nodes.first { $0.id == id } ?? AnswerText(id, on: self) }
        if let window, window.isVisible {
            NSAccessibility.post(element: window, notification: .layoutChanged)
        }
    }
    func answerFrame(_ rect: CGRect) -> CGRect? {
        guard let window, window.isVisible, window.alphaValue > 0, !window.isMiniaturized else { return nil }
        return window.convertToScreen(convert(rect, to: nil))
    }
    fileprivate func visibleAnswer(_ node: AnswerText) -> (text: String, frame: CGRect)? {
        guard nodes.contains(where: { $0 === node }), !isHiddenOrHasHiddenAncestor,
              let answer = answers.first(where: { $0.id == node.id }),
              sequence(first: self as NSView, next: { $0.superview }).allSatisfy({
                  $0.alphaValue > 0 && $0.bounds.contains(convert(answer.bounds, to: $0))
              }),
              let text = displayed[node.id], !text.isEmpty,
              visibleRect.contains(answer.bounds),
              let frame = answerFrame(answer.bounds), !frame.isEmpty, !frame.isInfinite else { return nil }
        // A question draws first. Crowded displays may force a later text card on top.
        let above = marks.reversed().prefix { $0.id != node.id }
        guard !above.contains(where: {
            ($0.op == "note" || $0.op == "reply") && $0.bounds.intersects(answer.bounds.insetBy(dx: 15, dy: 11))
        }) else { return nil }
        return (text, frame)
    }
    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        answerReadOnly(selector) && super.isAccessibilitySelectorAllowed(selector)
    }
    override func isAccessibilityElement() -> Bool { nodes.contains { $0.isAccessibilityElement() } }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityChildren() -> [Any]? { nodes.filter { $0.isAccessibilityElement() } }
    override func accessibilityVisibleChildren() -> [Any]? { accessibilityChildren() }
    var pointer: CGPoint?
    var lastTap = 0.0
    var typeSize: CGFloat = 15
    var colors = OverlayColors()
    override var isFlipped: Bool { true }
    override func draw(_ rect: NSRect) {
        NSColor.clear.setFill()
        rect.fill(using: .copy)
        for mark in (question.map { [$0] } ?? []) + marks {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = .black.withAlphaComponent(0.55)
            shadow.shadowBlurRadius = 4
            shadow.set()
            let b = mark.bounds
            let path: NSBezierPath
            switch mark.op {
            case "circle": path = NSBezierPath(ovalIn: b)
            case "box": path = NSBezierPath(roundedRect: b, xRadius: 9, yRadius: 9)
            case "arrow":
                path = NSBezierPath()
                path.move(to: mark.a)
                path.line(to: mark.b)
                let angle = atan2(mark.b.y - mark.a.y, mark.b.x - mark.a.x)
                for side in [-0.55, 0.55] {
                    path.move(to: mark.b)
                    path.line(
                        to: CGPoint(x: mark.b.x - 18 * cos(angle + side), y: mark.b.y - 18 * sin(angle + side)))
                }
            default:
                colors.background.setFill()
                NSBezierPath(roundedRect: b, xRadius: 14, yRadius: 14).fill()
                NSShadow().set()
                let text = displayed[mark.id] ?? mark.text
                (text as NSString).draw(in: b.insetBy(dx: 15, dy: 11), withAttributes: textAttributes)
                NSGraphicsContext.restoreGraphicsState()
                continue
            }
            colors.stroke.setStroke()
            path.lineWidth = 3.5
            path.lineCapStyle = .round
            path.stroke()
            NSGraphicsContext.restoreGraphicsState()
        }
        if let p = pointer {
            drawAgentPointer(at: p, age: clockMS() - lastTap)
        }
    }
}
/// A noninteractive cursor. The tip, event location and tap feedback share a hotspot.
@MainActor func drawAgentPointer(at tip: CGPoint, age: Double) {
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let ink = TakeoffPalette.violet
    if age < 300 {
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let progress = min(1, max(0, age / 300))
        let r = reduced ? 14 : 7 + 15 * progress
        let tap = NSBezierPath(ovalIn: CGRect(x: tip.x - r, y: tip.y - r, width: 2*r, height: 2*r))
        ink.withAlphaComponent(0.8 * (1 - progress)).setStroke()
        tap.lineWidth = 3
        tap.stroke()
    }
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.38)
    shadow.shadowOffset = CGSize(width: 0, height: -1)
    shadow.shadowBlurRadius = 3
    shadow.set()
    let wing = NSBezierPath()
    wing.move(to: tip)
    for (x, y) in [(21.0, 12.0), (12, 14), (7, 23)] {
        wing.line(to: CGPoint(x: tip.x + x, y: tip.y + y))
    }
    wing.close()
    wing.lineJoinStyle = .round
    wing.lineWidth = 3
    NSColor.white.setStroke()
    wing.stroke()
    NSShadow().set()
    wing.addClip()
    NSGradient(colors: [TakeoffPalette.aqua, TakeoffPalette.cobalt, TakeoffPalette.orchid])?
        .draw(from: CGPoint(x: tip.x + 4, y: tip.y + 19),
              to: CGPoint(x: tip.x + 18, y: tip.y + 9),
              options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
}

struct OverlayMark {
    let id = UUID()
    let op: String, a: CGPoint, b: CGPoint, bounds: CGRect, text: String

    // Replies and their layout changes do not replace a spatial cue.
    // A redrawn mark at the same location is a different reference.
    static func latestCue(in marks: [Self]) -> UUID? {
        marks.last { $0.op == "arrow" || $0.op == "circle" || $0.op == "box" }?.id
    }

    // At each possible horizontal edge, scan the gaps between occupied
    // rows. A narrow display may require moving in both directions at once.
    static func textFrame(_ preferred: CGRect, in area: CGRect, bar: CGRect?, avoiding marks: [CGRect]) -> CGRect {
        let desired = CGRect(x: max(area.minX, min(preferred.minX, area.maxX - preferred.width)),
                             y: max(area.minY, min(preferred.minY, area.maxY - preferred.height)),
                             width: preferred.width, height: preferred.height)
        func nearest(_ occupied: [CGRect]) -> CGRect? {
            guard occupied.contains(where: { $0.intersects(desired) }) else { return desired }
            let rows = occupied.sorted { $0.minY < $1.minY }
            let edges = [desired.minX] + rows.flatMap { [$0.maxX, $0.minX - desired.width] }
            var best: CGRect?, distance = CGFloat.infinity
            for x in edges where x >= area.minX && x + desired.width <= area.maxX {
                var top = area.minY
                func gap(to bottom: CGFloat) {
                    guard top + desired.height <= bottom else { return }
                    let y = max(top, min(desired.minY, bottom - desired.height))
                    let d = hypot(x - desired.minX, y - desired.minY)
                    if d < distance {
                        distance = d
                        best = CGRect(origin: CGPoint(x: x, y: y), size: desired.size)
                    }
                }
                for row in rows where row.minX < x + desired.width && row.maxX > x {
                    gap(to: min(area.maxY, row.minY))
                    top = max(top, row.maxY)
                }
                gap(to: area.maxY)
            }
            return best
        }
        // Keep Stop accessible even when the notes cannot all fit.
        let controls = [bar].compactMap { $0 }
        return nearest(marks + controls) ?? nearest(controls) ?? desired
    }

    func closeAnchor(in area: CGRect) -> CGPoint {
        if op == "arrow" { return removalAnchor(tail: a, tip: b, within: area) }
        return bounds.origin
    }
    func canClose(at point: CGPoint, in area: CGRect) -> Bool {
        let handle = CGRect(origin: closeAnchor(in: area), size: .zero).insetBy(dx: -15, dy: -15)
        if handle.contains(point) || bounds.insetBy(dx: -16, dy: -16).contains(point) { return true }
        // Keep a reachable path to the offset handle of a very short arrow.
        return op == "arrow" && bounds.union(handle).contains(point)
    }
}

/// The onboarding example owns a short-lived overlay. Static answers stay
/// visible until TaskQuestions dismisses them, with no need to poll the mouse.
@MainActor final class OverlayActivity {
    private let tick: () -> Void
    private(set) var timer: Timer?

    init(tick: @escaping () -> Void) { self.tick = tick }

    func update(marks: Bool, pointer: Bool, question: Bool) -> Bool {
        guard marks || pointer else {
            timer?.invalidate()
            timer = nil
            return question
        }
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self else { timer.invalidate(); return }
                    self.tick()
                }
            }
        }
        return true
    }
}

@MainActor final class Overlay: NSObject {
    private let paint = OverlayPaint()
    private let pane = NSPanel(
        contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let closePane = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 24, height: 24), styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered, defer: false)
    private var hovered: Int?
    private var origin = CGPoint.zero
    private var cursorUntil = 0.0
    private lazy var activity = OverlayActivity { [weak self] in self?.tick() }
    private var display: NSScreen?
    private var barFrame: CGRect?
    private var localBar: CGRect? {
        guard let barFrame else { return nil }
        let bar = pane.convertFromScreen(barFrame)
        return CGRect(x: bar.minX, y: paint.bounds.maxY - bar.maxY, width: bar.width, height: bar.height)
            .insetBy(dx: -10, dy: -10)
    }
    var count: Int { paint.marks.count }
    var visibleCue: UUID? { pane.isVisible ? OverlayMark.latestCue(in: paint.marks) : nil }
    #if TAKEOFF_TESTING
    // The runner samples visibility without retaining the answer.
    var questionVisible: Bool { paint.question != nil && pane.isVisible }
    #endif
    override init() {
        super.init()
        for w in [pane, closePane] {
            w.level = .floating
            w.backgroundColor = .clear
            w.isOpaque = false
            w.hasShadow = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            w.hidesOnDeactivate = false
        }
        pane.ignoresMouseEvents = true
        let x = NSButton(
            image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Remove drawing")!,
            target: self, action: #selector(remove))
        x.contentTintColor = .white
        x.isBordered = false
        x.frame = NSRect(x: 0, y: 0, width: 24, height: 24)
        x.wantsLayer = true
        x.layer?.backgroundColor = NSColor.black.cgColor
        x.layer?.cornerRadius = 12
        closePane.contentView = x
        pane.contentView = paint
        if let s = NSScreen.screens.first { attach(s) }
    }
    private func updateActivity() {
        let visible = activity.update(marks: !paint.marks.isEmpty, pointer: paint.pointer != nil,
                                      question: paint.question != nil)
        if !visible && pane.isVisible { pane.orderOut(nil) }
    }
    private func resetHover() {
        hovered = nil
        if closePane.isVisible { closePane.orderOut(nil) }
    }
    func attach(_ screen: NSScreen) {
        if display == screen && origin == screenRect(screen).origin && pane.frame == screen.frame { return }
        clear()
        display = screen
        origin = screenRect(screen).origin
        pane.setFrame(screen.frame, display: false)
        paint.frame = NSRect(origin: .zero, size: screen.frame.size)
    }
    func style(_ args: String) {
        paint.colors.apply(args)
        paint.needsDisplay = true
    }
    func resize(_ arg: String) {
        let smaller = ["smaller", "tiny"].contains(arg)
        paint.typeSize = max(11, min(34, paint.typeSize * (smaller ? 0.8 : 1.25)))
        reflowNotes()
        if let text = paint.marks.first(where: { $0.op == "reply" })?.text { reply(text) }
        if let text = paint.question?.text { question(text) }
    }
    private func reflowNotes(coveredBy bar: CGRect? = nil) {
        let affected = { (ink: OverlayMark) in ink.op == "note" && bar?.intersects(ink.bounds) != false }
        let notes = paint.marks.filter(affected)
        guard !notes.isEmpty else { return }
        resetHover()
        paint.marks.removeAll(where: affected)
        for note in notes {
            mark("note", CGPoint(x: note.a.x + origin.x, y: note.a.y + origin.y), nil, note.text)
        }
    }
    func dismissReply() {
        paint.marks.removeAll { $0.op == "reply" }
        resetHover()
        updateActivity()
        paint.needsDisplay = true
    }
    /// Separate from annotations, the main answer and hover controls.
    func question(_ text: String?) {
        if let text {
            let area = paint.bounds
            mark("question", CGPoint(x: origin.x + area.width - 440, y: origin.y + 132), nil, text)
        } else if paint.question != nil {
            paint.question = nil
            updateActivity()
            paint.needsDisplay = true
        }
    }
    func clear() {
        paint.question = nil
        paint.marks = []
        paint.pointer = nil
        resetHover()
        updateActivity()
        paint.needsDisplay = true
    }
    func hidePointer() {
        paint.pointer = nil
        paint.needsDisplay = true
        updateActivity()
    }
    private func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - origin.x, y: p.y - origin.y) }
    func pointer(_ point: CGPoint, tap: Bool) {
        paint.pointer = local(point)
        cursorUntil = clockMS() + 520
        if tap { paint.lastTap = clockMS() }
        if !pane.isVisible { pane.orderFrontRegardless() }
        updateActivity()
        paint.needsDisplay = true
    }
    func mark(
        _ op: String, _ first: CGPoint, _ second: CGPoint? = nil, _ text: String = "", _ exact: CGRect? = nil
    ) {
        let a = local(first)
        let b = local(second ?? first)
        var r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        if op == "circle" {
            if let e = exact {
                r = e.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: -9, dy: -6)
            } else {
                r = CGRect(x: a.x - 34, y: a.y - 25, width: 68, height: 50)
            }
        } else if op == "note" || op == "reply" || op == "question" {
            let limit = op == "note" ? CGSize(width: 380, height: 640)
                : CGSize(width: max(1, min(380, paint.bounds.width - 64)), height: max(1, paint.bounds.height - 58))
            let size = (text as NSString).boundingRect(
                with: limit, options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: paint.textAttributes)
            r.size = CGSize(width: ceil(size.width) + 36, height: ceil(size.height) + 30)
            if op == "reply", let barFrame {
                let frame = pane.convertFromScreen(barFrame)
                let below = paint.bounds.height - frame.minY + 10
                let above = paint.bounds.height - frame.maxY - r.height - 10
                r.origin.x = frame.midX - r.width / 2
                r.origin.y = below + r.height <= paint.bounds.height - 14 || above < 14 ? below : above
            }
            // Keep annotations away from the control being explained, even if
            // a model supplies the same anchor for the label and the arrow.
            var keepClear = paint.marks.compactMap { ink -> CGRect? in
                if ink.op == "arrow" { return CGRect(x: ink.b.x - 65, y: ink.b.y - 27, width: 130, height: 54) }
                return ["note", "reply", "circle", "box"].contains(ink.op) ? ink.bounds.insetBy(dx: -8, dy: -8) : nil
            }
            if op != "question", let question = paint.question {
                keepClear.append(question.bounds.insetBy(dx: -8, dy: -8))
            }
            r = OverlayMark.textFrame(r, in: paint.bounds.insetBy(dx: 14, dy: 14),
                                      bar: localBar, avoiding: keepClear)
        }
        let ink = OverlayMark(op: op, a: a, b: b, bounds: r, text: text)
        if op == "question" {
            paint.question = ink
        } else {
            if count >= 40 {
                resetHover()
                paint.marks.removeFirst()
            }
            paint.marks.append(ink)
        }
        pane.orderFrontRegardless()
        updateActivity()
        paint.needsDisplay = true
    }
    func reply(_ text: String) {
        dismissReply()
        mark("reply", CGPoint(x: origin.x + paint.bounds.width / 2 - 195, y: origin.y + 138), nil, text)
    }
    func anchor(to frame: CGRect) {
        guard barFrame != frame else { return }
        barFrame = frame
        if let bar = localBar { reflowNotes(coveredBy: bar) }
        if let text = paint.marks.first(where: { $0.op == "reply" })?.text { reply(text) }
        if let text = paint.question?.text { question(text) }
    }
    @objc func remove() {
        if let i = hovered, paint.marks.indices.contains(i) { paint.marks.remove(at: i) }
        resetHover()
        updateActivity()
        paint.needsDisplay = true
    }
    private func tick() {
        if paint.pointer != nil {
            if clockMS() >= cursorUntil {
                hidePointer()
            } else if clockMS() - paint.lastTap < 300 {
                paint.needsDisplay = true
            }
        }
        if paint.marks.isEmpty { return }
        let p = pane.convertPoint(fromScreen: NSEvent.mouseLocation)
        let m = CGPoint(x: p.x, y: pane.frame.height - p.y)
        let idx = paint.marks.lastIndex { $0.canClose(at: m, in: paint.bounds) }
        hovered = idx
        guard let i = idx else {
            if closePane.isVisible { closePane.orderOut(nil) }
            return
        }
        let center = paint.marks[i].closeAnchor(in: paint.bounds)
        let position = pane.convertPoint(toScreen: CGPoint(x: center.x - 12, y: pane.frame.height - center.y - 12))
        if closePane.frame.origin != position { closePane.setFrameOrigin(position) }
        if !closePane.isVisible { closePane.orderFrontRegardless() }
    }
}
