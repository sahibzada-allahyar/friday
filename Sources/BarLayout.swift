import AppKit

/// Rectangles are in the global, bottom-up coordinates used by NSWindow.
struct BarLayout {
    let visible: CGRect
    let left: CGRect?
    let right: CGRect?
    var safeTop: CGFloat?

    // Use the lower of the menu bar and camera boundaries, including in full screen.
    var cameraCeiling: CGFloat? {
        guard let edge = notch?.minY ?? safeTop else { return nil }
        return min(visible.maxY, edge, safeTop ?? edge) - 6
    }

    var notch: CGRect? {
        guard let left, let right, !left.isEmpty, !right.isEmpty, left.maxX < right.minX else { return nil }
        return CGRect(x: left.maxX, y: min(left.minY, right.minY), width: right.minX - left.maxX,
                      height: min(left.height, right.height))
    }

    private func clamp(_ point: CGPoint, size: CGSize) -> CGPoint {
        CGPoint(x: max(visible.minX, min(point.x, visible.maxX - size.width)).rounded(),
                y: max(visible.minY, min(point.y, (cameraCeiling ?? visible.maxY) - size.height)).rounded(.down))
    }

    func dock(size: CGSize) -> CGPoint {
        let center = notch?.midX ?? visible.midX
        let top = cameraCeiling ?? (visible.maxY - 8)
        return clamp(CGPoint(x: center - size.width / 2, y: top - size.height), size: size)
    }

    func placement(size: CGSize, free: CGPoint?) -> (origin: CGPoint, docked: Bool) {
        let anchor = dock(size: size)
        if let free, abs(free.x - anchor.x) > 36 || abs(free.y - anchor.y) > 18 {
            return (clamp(free, size: size), false)
        }
        return (anchor, true)
    }

    // Size the review against the same safe area used for placement. If a
    // camera inset pushes the panel down it must not cover the Stop button.
    func reviewRoom(bar: CGRect) -> CGFloat {
        max(bar.minY - visible.minY, (cameraCeiling ?? visible.maxY) - bar.maxY) - 12
    }

    func choices(size: CGSize, bar: CGRect) -> CGPoint {
        let below = bar.minY - size.height - 6
        let above = bar.maxY + 6
        // A tall chooser can fit beside a floating bar on a short display.
        // Prefer the usual vertical placement whenever either side fits.
        if below < visible.minY, above + size.height > (cameraCeiling ?? visible.maxY) {
            let y = bar.midY - size.height / 2
            if bar.maxX + 6 + size.width <= visible.maxX {
                return clamp(CGPoint(x: bar.maxX + 6, y: y), size: size)
            }
            if bar.minX - 6 - size.width >= visible.minX {
                return clamp(CGPoint(x: bar.minX - 6 - size.width, y: y), size: size)
            }
        }
        let y = below < visible.minY && (cameraCeiling ?? visible.maxY) - bar.maxY > bar.minY - visible.minY ? above : below
        return clamp(CGPoint(x: bar.midX - size.width / 2, y: y), size: size)
    }
}

extension BarLayout {
    @MainActor init(screen: NSScreen) {
        let inset = screen.safeAreaInsets.top
        self.init(visible: screen.visibleFrame, left: screen.auxiliaryTopLeftArea,
                  right: screen.auxiliaryTopRightArea, safeTop: inset > 0 ? screen.frame.maxY - inset : nil)
    }
}

enum BarSize: Int, CaseIterable {
    case mini, small, large
    var title: String { ["Mini", "Small", "Large"][rawValue] }
    var size: CGSize {
        switch self {
        case .mini: CGSize(width: 154, height: 44)
        case .small: CGSize(width: 260, height: 48)
        case .large: CGSize(width: 392, height: 72)
        }
    }
}

enum BarPhase: Equatable {
    case idle, listening, working, done, stopped
    var tint: NSColor {
        switch self {
        case .listening: TakeoffPalette.voice
        case .working: TakeoffPalette.accent
        case .done: .systemGreen
        default: .secondaryLabelColor
        }
    }
}

/// A single perimeter stroke, with a soft inner bloom. Audio samples supply the
/// envelope. Only autonomous work needs its own animation clock.
@MainActor final class ActivityRim: NSView {
    private(set) var phase = BarPhase.idle
    private(set) var level: CGFloat = 0
    private var monitoring = false
    private var clock: Timer?
    private var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func show(_ value: BarPhase, listening: Bool) {
        // The microphone can stay open across an action and its receipt.
        // A phase transition alone does not start a new input stream.
        if monitoring != listening {
            monitoring = listening
            level = 0
            setAccessibilityValue(0)
            setAccessibilityElement(listening)
            needsDisplay = true
        }
        guard phase != value else { return }
        phase = value
        clock?.invalidate()
        clock = nil
        if value == .working && !reduced {
            let timer = Timer(timeInterval: 1 / 24, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self else { timer.invalidate(); return }
                    self.needsDisplay = true
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            clock = timer
        }
        needsDisplay = true
    }

    func sample(_ value: Double) {
        guard monitoring else { return }
        let target = value.isFinite ? sqrt(min(1, max(0, value))) : 0
        level += (target - level) * (target > level ? 0.58 : 0.2)
        setAccessibilityValue(Int(level * 100))
        if !reduced { needsDisplay = true }
    }

    override func draw(_ dirty: NSRect) {
        guard phase != .idle && phase != .stopped else { return }
        let time = ProcessInfo.processInfo.systemUptime
        let intensity: CGFloat
        if reduced { intensity = 0.42 }
        else if phase == .listening { intensity = level }
        else if phase == .working {
            // Keep the work gradient moving. Let speech control its brightness.
            intensity = monitoring ? 0.28 + 0.72 * level : 0.5 + 0.22 * sin(time * 4)
        } else { intensity = 0.55 }
        let radius = min(22, bounds.height / 2)
        let rect = bounds.insetBy(dx: 1.25, dy: 1.25)
        let path = NSBezierPath(roundedRect: rect, xRadius: radius - 1.25, yRadius: radius - 1.25)
        let colors: [NSColor]
        switch phase {
        case .listening: colors = [TakeoffPalette.sky, TakeoffPalette.aqua, TakeoffPalette.sky]
        case .working: colors = [TakeoffPalette.cobalt, TakeoffPalette.violet, TakeoffPalette.orchid]
        default: colors = [phase.tint, phase.tint, phase.tint]
        }
        let color = colors[1]
        let context = NSGraphicsContext.current!.cgContext
        context.saveGState()
        // Feather the bloom towards the inside of the glass, away from the controls.
        for step in 1...8 {
            let t = CGFloat(step) / 8
            color.withAlphaComponent((0.018 + 0.05 * intensity) * (1 - t * 0.65)).setStroke()
            path.lineWidth = 2 + t * (10 + 21 * intensity)
            path.stroke()
        }
        context.restoreGState()
        context.saveGState()
        defer { context.restoreGState() }
        context.addPath(path.cgPath)
        context.setLineWidth(1.15 + intensity * 1.35)
        context.replacePathWithStrokedPath()
        context.clip()
        if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
            phase.tint.setFill()
            bounds.fill()
            return
        }
        // Only the work state moves on its own. Voice follows microphone samples.
        let shift = !reduced && phase == .working ? sin(time * 2.5) * 0.24 : 0
        let peak = color.blended(withFraction: 0.5, of: .white) ?? color
        NSGradient(colors: [colors[0], color, peak, color, colors[2]],
                   atLocations: [0, 0.33 + shift, 0.5 + shift, 0.67 + shift, 1],
                   colorSpace: .sRGB)?.draw(in: bounds, angle: 10)
    }
}
