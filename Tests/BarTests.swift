import AppKit

@main @MainActor struct BarTests {
    // No windows are shown. The sender check is independent of panel visibility.
    static func checkReviewSender() {
        let bar = Bar()
        var count = 0
        bar.onApprove = { count += 1 }
        bar.review(true)
        let old = bar.approve
        precondition(old.keyEquivalent.isEmpty && old.isEnabled)
        precondition(NSApp.sendAction(old.action!, to: old.target, from: old))
        precondition(count == 0 && old.isEnabled) // Detached proposal cannot authorize.
        bar.review(false)
        precondition(!bar.consumeApproval(old))
        bar.review(true)
        let current = bar.approve
        precondition(old !== current && !bar.consumeApproval(old) && current.isEnabled)
        precondition(!bar.consumeApproval(bar.mic))
        precondition(bar.consumeApproval(current) && !current.isEnabled)
        current.isEnabled = true // Enabling the control cannot restore authorization.
        bar.review(true)
        precondition(current === bar.approve && !bar.consumeApproval(current) && !bar.stop.isHidden)
        bar.review(false)
        bar.review(true)
        precondition(bar.consumeApproval(bar.approve) && count == 0)
        bar.review(false)
    }

    // Exercise real menu callbacks without displaying windows or contacting a provider.
    static func checkUsageMenu() throws {
        let bar = Bar()
        bar.modelEnabled = true
        bar.field.stringValue = "Keep this draft"
        var approvals = 0, resumed = 0
        bar.onApprove = { approvals += 1 }
        bar.onContinueUsage = { [weak bar] shown in
            precondition(bar?.usage.confirm(shown) == true)
            resumed += 1
        }
        for _ in 1...60 { try bar.usage.reserve() }
        let title = ModelUsage.Checkpoint.attempts.title
        let stale = bar.options().item(withTitle: title)!
        for size in BarSize.allCases {
            bar.resize(size)
            bar.working(true)
            bar.action("Typing")
            precondition(bar.options().item(withTitle: title) == nil && !bar.stop.isHidden)
            precondition(bar.gear.toolTip?.contains("OpenRouter paused") == true)
            if size == .small {
                let hint = bar.usageHint
                precondition(!hint.isHidden && hint.stringValue.contains("paused"))
                precondition(hint.intrinsicContentSize.width <= hint.frame.width)
            }
            if size == .large { precondition(bar.status.stringValue.contains("Calls paused")) }
            bar.continueUsage(stale)
            bar.working(false)
            bar.review(true)
            bar.continueUsage(stale)
            precondition(bar.usageHint.isHidden && !bar.approve.isHidden)
            bar.review(false)
            bar.listening(true)
            bar.continueUsage(stale)
            bar.listening(false)
            bar.working(false, finishingQuestion: true)
            bar.continueUsage(stale)
            bar.working(false)
            precondition(bar.options().item(withTitle: title) != nil)
        }
        bar.modelEnabled = false
        bar.continueUsage(stale)
        precondition(bar.options().item(withTitle: title) == nil)
        bar.modelEnabled = true
        bar.usage.receive(0)
        bar.continueUsage(stale)
        precondition(resumed == 0 && approvals == 0)
        let current = bar.options().item(withTitle: title)!
        precondition(current.keyEquivalent.isEmpty)
        precondition(NSApp.sendAction(current.action!, to: current.target, from: current))
        bar.continueUsage(current)
        precondition(resumed == 1 && bar.usage.checkpoint == nil)
        bar.usage.receive(1.31)
        let charge = bar.options().item(withTitle: ModelUsage.Checkpoint.charges.title)!
        bar.continueUsage(current)
        precondition(resumed == 1 && bar.usage.checkpoint == .charges)
        bar.usage.receive(0.75)
        bar.continueUsage(charge)
        precondition(resumed == 1 && approvals == 0 && bar.usage.exhausted)
        precondition(bar.field.stringValue == "Keep this draft" && bar.usage.checkpoint == nil)
    }

    static func checkPriceBoundaries() throws {
        var meter = ModelUsage()
        for i in 1...20 {
            if i == 11 {
                precondition(meter.reported == 1 && meter.checkpoint == .charges)
                precondition((try? meter.reserve()) == nil && meter.confirm(meter))
            }
            try meter.reserve()
            meter.receive(0.10)
        }
        precondition(meter.reported == 2 && meter.exhausted && !meter.confirm(meter))
        // Independent integer-cent oracle. Reserve the requests together,
        // then deliver the three receipts in each possible order.
        for total in [100, 200] {
            for a in 1..<(total - 1) {
                for b in 1..<(total - a) {
                    var batch = ModelUsage()
                    for _ in 1...3 { try batch.reserve() }
                    for price in [a, b, total - a - b] { batch.receive(Double(price) / 100) }
                    precondition(batch.reported == Double(total) / 100 && (try? batch.reserve()) == nil)
                    precondition(total == 100 ? batch.checkpoint == .charges : batch.exhausted && batch.checkpoint == nil)
                }
            }
        }
        print("All 24,552 ordered three-receipt cent splits hit the correct limit")
    }

    static func main() async throws {
        let size = BarSize.large.size
        let notebook = BarLayout(visible: CGRect(x: 0, y: 73, width: 1512, height: 876),
                                 left: CGRect(x: 0, y: 950, width: 665, height: 32),
                                 right: CGRect(x: 850, y: 950, width: 662, height: 32))
        let position = notebook.dock(size: size)
        precondition(abs(position.x + size.width / 2 - 757.5) <= 0.5 && position.y + size.height == 943)
        precondition(notebook.placement(size: size, free: CGPoint(x: position.x + 9, y: position.y - 7)).docked)
        precondition(notebook.notch?.width == 185)
        let full = BarLayout(visible: CGRect(x: 0, y: 0, width: 1512, height: 982),
                             left: notebook.left, right: notebook.right, safeTop: 950)
        let fallback = BarLayout(visible: full.visible, left: nil, right: nil, safeTop: 950)
        for preset in BarSize.allCases {
            let size = preset.size
            for layout in [notebook, full, fallback] {
                let frame = CGRect(origin: layout.dock(size: size), size: size)
                precondition(frame.maxY == min(layout.visible.maxY, 950) - 6)
                let free = layout.placement(size: size, free: CGPoint(x: frame.minX + 60, y: 982))
                precondition(!free.docked && free.origin.y + size.height == frame.maxY)
                precondition(layout.placement(size: size, free: frame.origin).docked)
            }
        }
        for height: CGFloat in [600, 700, 850, 982] {
            let frame = CGRect(x: 0, y: 0, width: 1360, height: height)
            let screen = BarLayout(visible: frame, left: nil, right: nil, safeTop: frame.maxY - 32)
            for y in stride(from: CGFloat(0), through: height - 120, by: 10) {
                let bar = CGRect(origin: CGPoint(x: 490, y: y), size: size)
                let review = CGSize(width: 460, height: min(386, screen.reviewRoom(bar: bar)))
                let panel = CGRect(origin: screen.choices(size: review, bar: bar), size: review)
                precondition(frame.contains(panel) && panel.maxY <= height - 38 && !panel.intersects(bar))
                for x: CGFloat in [0, 490, 968] {
                    let moved = CGRect(origin: CGPoint(x: x, y: y), size: size)
                    let menu = CGSize(width: 420, height: 326)
                    let picker = CGRect(origin: screen.choices(size: menu, bar: moved), size: menu)
                    precondition(frame.contains(picker) && picker.maxY <= height - 38 && !picker.intersects(moved))
                }
            }
        }
        for x in [-1066, 854] {
            let external = BarLayout(visible: CGRect(x: x, y: 982, width: 1920, height: 1080),
                                     left: nil, right: nil)
            let dock = CGRect(origin: external.dock(size: size), size: size)
            precondition(external.visible.contains(dock) && dock.maxY == external.visible.maxY - 8)
            precondition(dock.midX == external.visible.midX && external.notch == nil)
            let free = CGPoint(x: external.visible.minX + 400, y: external.visible.minY + 217)
            let placement = external.placement(size: size, free: free)
            precondition(!placement.docked && placement.origin == free)
            for (x, y) in [(-4000, 0), (3400, 3500)] {
                let point = external.placement(size: size, free: CGPoint(x: x, y: y))
                let rect = CGRect(origin: point.origin, size: size)
                precondition(!point.docked && external.visible.contains(rect))
                let menu = CGSize(width: 420, height: 9 * 34 + 20)
                let choice = CGRect(origin: external.choices(size: menu, bar: rect), size: menu)
                precondition(external.visible.contains(choice) && !choice.intersects(rect))
            }
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        // Expanding against one edge must not replace the saved drag position.
        if let screen = NSScreen.screens.first {
            let bounds = screen.visibleFrame
            let test = Bar()
            for preset in [BarSize.mini, .small] {
                test.resize(preset)
                for point in [CGPoint(x: bounds.minX + 4, y: bounds.midY),
                              CGPoint(x: bounds.maxX - preset.size.width - 4, y: bounds.midY),
                              CGPoint(x: bounds.midX, y: bounds.minY + 4)] {
                    test.panel.setFrameOrigin(point)
                    test.snap(at: point)
                    let original = test.panel.frame
                    for _ in 0..<3 {
                        test.review(true)
                        precondition(bounds.contains(test.panel.frame))
                        test.review(false)
                        precondition(test.panel.frame == original, "Temporary expansion changed the position")
                    }
                }
            }
            test.redock()
            let docked = test.panel.frame
            test.review(true)
            test.review(false)
            precondition(test.panel.frame == docked)
        }
        for length in [4, 130, 400, 4890] {
            let common = String(repeating: "a", count: length)
            for ending in ["North", "South"] {
                let action = Step("review", common + ending)
                let detail = action.reviewText(app: "Test", label: "")
                let view = Bar.reviewView(detail, limit: CGSize(width: 414, height: 232))
                let text = view.documentView as! NSTextView
                precondition(text.string == detail && text.string.contains(ending))
                precondition(!text.isEditable && !text.isSelectable && text.frame.width <= view.contentSize.width)
                let visible = view.documentVisibleRect
                precondition(view.frame.height <= 232 && visible.minY <= 0)
                // AppKit may center a short document. Require every line in view.
                if text.frame.height <= view.contentSize.height { precondition(visible.contains(text.bounds)) }
                if length == 4 { precondition(view.frame.height == 54) }
                if length > 1000 {
                    precondition(text.frame.height > view.frame.height && view.hasVerticalScroller && visible.minY == 0)
                    text.scrollToEndOfDocument(nil)
                    precondition(view.documentVisibleRect.maxY >= text.frame.maxY - 1)
                }
            }
        }
        let reviewBounds = CGRect(x: 60, y: 110, width: 640, height: 380)
        let canvas = reviewBounds.insetBy(dx: 18, dy: 20)
        let path = (CGPoint(x: 90, y: 150), CGPoint(x: 640, y: 220))
        let proposal = Bar.LinePreview(window: reviewBounds, surface: canvas, paths: [path])
        let reviewLimit = CGSize(width: 440, height: 327)
        let text = String(repeating: "A proposed line. ", count: 118) + "Last line"
        let reviewed = try Bar.reviewLayout(text, preview: proposal, limit: reviewLimit)
        let diagram = reviewed.container.subviews.compactMap { $0 as? NSImageView }.first!
        precondition(diagram.frame.minY == reviewed.text.frame.maxY && reviewed.container.frame.height <= reviewLimit.height)
        let layout = proposal.transform(in: diagram.bounds.size)
        precondition(layout.a == layout.d && layout.a > 0 && diagram.bounds.contains(reviewBounds.applying(layout)))
        precondition(path.0.applying(layout).y < path.1.applying(layout).y)
        precondition((reviewed.text.documentView as! NSTextView).string == text && reviewed.text.hasVerticalScroller)
        precondition(diagram.image?.tiffRepresentation != nil)
        let unsafe = Bar.LinePreview(window: reviewBounds, surface: canvas, paths: [(reviewBounds.origin, path.1)])
        precondition((try? Bar.reviewLayout(text, preview: unsafe, limit: reviewLimit)) == nil)
        precondition((try? Bar.reviewLayout(text, preview: proposal, limit: CGSize(width: 240, height: 110))) == nil)
        let bar = Bar()
        for panel in [bar.panel, bar.appPicker] {
            precondition(panel.styleMask.contains(.nonactivatingPanel) && !panel.canBecomeMain)
        }
        precondition(bar.size == .small && bar.stop.isHidden && bar.field.isHidden)
        let previous = bar.stop.sendAction(on: .leftMouseDown)
        let sends = NSEvent.EventTypeMask(rawValue: UInt64(previous))
        precondition(sends.contains(.leftMouseDown) && !sends.contains(.leftMouseUp))
        // A press must reach the action synchronously, with no duplicate
        // on a stale reference and no activation of adjacent controls.
        var stops = 0, microphones = 0
        bar.onMic = { microphones += 1 }
        bar.onStop = { [weak bar] in
            stops += 1
            bar?.working(false)
        }
        let stop = bar.stop
        precondition(!stop.accessibilityPerformPress())
        bar.working(true)
        stop.isEnabled = false
        precondition(!stop.accessibilityPerformPress() && stops == 0)
        stop.isEnabled = true
        precondition(stop.accessibilityPerformPress() && stops == 1 && stop.isHidden)
        precondition(!stop.accessibilityPerformPress() && stops == 1 && microphones == 0)
        bar.onStop = {}
        bar.onMic = {}
        for activation in [false, true] {
            for mic in [false, true] {
                bar.showShortcutUnavailable = activation
                bar.voiceShortcutUnavailable = mic
                bar.ready("Starting screen capture…", "START")
                bar.ready("Ready", "LOCAL")
                let issue = activation || mic
                precondition((bar.shortcutWarning != nil) == issue)
                precondition((bar.options().item(withTitle: "Shortcut unavailable…") != nil) == issue)
                for listening in [true, false] {
                    bar.listening(listening)
                    precondition(bar.mic.toolTip?.contains("⌘D") == !mic)
                    if issue { precondition(bar.gear.toolTip == bar.shortcutWarning) }
                }
            }
        }
        bar.showShortcutUnavailable = false
        bar.voiceShortcutUnavailable = false
        precondition(bar.shortcutWarning == nil)
        let menu = bar.options()
        for preset in BarSize.allCases {
            let item = menu.item(withTitle: preset.title)!
            bar.chooseSize(item)
            precondition(bar.panel.frame.size == preset.size)
            precondition(bar.field.isHidden == (preset != .large))
            precondition(bar.stop.isHidden)
            bar.listening(true)
            bar.level(0.9)
            precondition(bar.rim.phase == .listening && bar.rim.level > 0 && bar.stop.isHidden)
            let input = bar.rim.level
            bar.working(true)
            bar.action("Scrolling")
            precondition(!bar.stop.isHidden && bar.rim.phase == .working)
            precondition(bar.rim.level == input && bar.rim.isAccessibilityElement())
            bar.level(0)
            precondition(bar.rim.level > 0 && bar.rim.level < input)
            bar.listening(false)
            bar.level(1)
            precondition(bar.rim.level == 0 && !bar.rim.isAccessibilityElement())
            precondition(bar.rim.phase == .working && !bar.stop.isHidden)
            bar.listening(true)
            precondition(bar.rim.level == 0 && bar.rim.isAccessibilityElement())
            bar.level(0.64)
            precondition(bar.rim.level > 0 && bar.rim.phase == .working)
            precondition(bar.rim.accessibilityValue() as? Int == Int(bar.rim.level * 100))
            precondition(bar.status.stringValue == "Scrolling")
            for button in [bar.mic, bar.gear, bar.stop] {
                precondition(bar.panel.contentView!.bounds.contains(button.frame))
                if !bar.field.isHidden { precondition(!bar.field.frame.intersects(button.frame)) }
            }
            precondition(!bar.mic.frame.intersects(bar.stop.frame))
            bar.ready("Reading", "DEEPSEEK")
            precondition(bar.status.stringValue == "Viewing")
            let stopArea = bar.stop.frame
            bar.working(false)
            bar.feedback(.done)
            precondition(bar.rim.phase == .done && bar.stop.isHidden)
            precondition(!bar.mic.frame.intersects(stopArea))
            bar.feedback(.stopped)
            precondition(bar.stop.isHidden && !bar.mic.frame.intersects(stopArea))
            bar.feedback(nil)
            bar.listening(false)
            precondition(bar.rim.level == 0 && bar.rim.phase == .idle)
            bar.level(.nan)
            precondition(bar.rim.level == 0)
        }
        precondition(menu.items.filter { $0.representedObject != nil }.count == NSScreen.screens.count)
        precondition(menu.item(withTitle: "Choose Window…") != nil)
        precondition(menu.item(withTitle: "Settings…") != nil && menu.item(withTitle: "Hide FRIDAY") != nil)
        var submitted = ""
        bar.onSubmit = { [weak bar] input, finish in
            precondition(bar?.field.stringValue == input && bar?.size == .large)
            finish()
            precondition(bar?.field.stringValue == "" && bar?.size == .mini)
            submitted = input
        }
        bar.resize(.mini)
        bar.focus()
        precondition(bar.size == .large && !bar.field.isHidden)
        bar.field.stringValue = "stop"
        precondition(submitted.isEmpty)
        bar.field.stringValue = "Open Finder"
        bar.endTyping()
        precondition(bar.size == .mini && bar.field.stringValue == "Open Finder")
        bar.focus()
        bar.send()
        precondition(submitted == "Open Finder" && bar.size == .mini && bar.field.stringValue.isEmpty)
        bar.resize(.large)
        var pressed: Bar.Destination?
        bar.onResolve = { pressed = $0 }
        for (screen, control, expected) in [(false,false,Bar.Destination.screen), (false,true,.screen),
                                             (true,false,.control), (true,true,.retry)] {
            let access = DesktopAccess(screen: screen, accessibility: control, input: control)
            bar.setup(access, stopped: false)
            precondition(bar.canRefreshDesktopSetup == (expected != .retry))
            precondition(!bar.resolve.isHidden && bar.mode.isHidden && !bar.resolve.frame.intersects(bar.status.frame))
            bar.resolveSetup()
            precondition(pressed == expected)
            pressed = nil
            bar.review(true)
            bar.resolveSetup()
            precondition(!bar.stop.isHidden)
            precondition(pressed == nil && bar.resolve.isHidden && !bar.approve.isHidden)
            precondition(!bar.canRefreshDesktopSetup)
            bar.review(false)
        }
        let limited = DesktopAccess(screen: true, accessibility: true, input: false)
        bar.setup(limited, stopped: false)
        precondition(bar.status.stringValue == "Check keyboard and mouse access" && bar.canRefreshDesktopSetup)
        bar.resolveSetup()
        precondition(pressed == .control)
        pressed = nil
        bar.working(true)
        precondition(!bar.canRefreshDesktopSetup)
        bar.working(false, finishingQuestion: true)
        precondition(!bar.canRefreshDesktopSetup)
        bar.working(false)
        bar.feedback(.stopped)
        precondition(!bar.canRefreshDesktopSetup)
        bar.feedback(nil)
        precondition(bar.canRefreshDesktopSetup)
        bar.ready("Visual assistance needs an API key", "SETUP")
        bar.offer(.openRouter, title: "Set up key")
        precondition(!bar.canRefreshDesktopSetup)
        bar.ready("Ready")
        bar.resize(.small)
        let glass = bar.panel.contentView as! NSGlassEffectView
        let surface = glass.contentView!
        precondition(surface.hitTest(CGPoint(x: 23, y: 22)) === surface)
        precondition(surface.hitTest(CGPoint(x: 68, y: 24)) === surface)
        precondition(surface.hitTest(CGPoint(x: bar.mic.frame.midX, y: 22)) === bar.mic)
        let frame = bar.panel.frame
        func event(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0,
                               windowNumber: bar.panel.windowNumber, context: nil,
                               eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let start = CGPoint(x: 24, y: 24)
        let target = NSScreen.screens[0].visibleFrame
        let end = CGPoint(x: target.midX, y: target.midY)
        surface.mouseDown(with: event(.leftMouseDown, start))
        surface.mouseDragged(with: event(.leftMouseDragged, bar.panel.convertPoint(fromScreen: end)))
        surface.mouseUp(with: event(.leftMouseUp, start))
        precondition(bar.panel.frame != frame && bar.panel.frame.contains(end))
        bar.redock()
        precondition(bar.panel.frame.midY > target.midY)
        bar.feedback(.done)
        bar.action("Typing")
        bar.working(true)
        try await delay(1350)
        precondition(bar.rim.phase == .working)
        bar.working(false)
        bar.feedback(.stopped)
        precondition(bar.status.stringValue == "Stopped" && bar.stop.isHidden)
        try await delay(1350)
        precondition(bar.rim.phase == .idle)
        var usage = ModelUsage()
        for i in 1...ModelUsage.requestLimit {
            if i == 61 {
                let shown = usage
                precondition(usage.checkpoint == .attempts && (try? usage.reserve()) == nil && usage == shown)
                precondition(usage.confirm(shown) && !usage.confirm(shown))
            }
            try usage.reserve()
            precondition(usage.requests == i && usage.tenths == i / 12)
        }
        precondition((try? usage.reserve()) == nil && usage.requests == 120 && !usage.confirm(usage))
        var steeringUsage = ModelUsage()
        for _ in 0..<60 { try steeringUsage.reserve() }
        let withoutReview = steeringUsage
        precondition((try? steeringUsage.reserve()) == nil && steeringUsage == withoutReview)
        let reviewedBar = Bar()
        reviewedBar.modelEnabled = true
        reviewedBar.usage = steeringUsage
        precondition(reviewedBar.gear.toolTip?.contains("OpenRouter paused") == true)
        reviewedBar.reviewedRequestsThrough = 90
        precondition(reviewedBar.gear.toolTip?.contains("OpenRouter paused") == false)
        for _ in 60..<90 { try steeringUsage.reserve(approvedThrough: 90) }
        precondition(steeringUsage.requests == 90 && steeringUsage.checkpoint == .attempts)
        precondition((try? steeringUsage.reserve(approvedThrough: 90)) == nil && (try? steeringUsage.reserve()) == nil)
        steeringUsage.receive(1)
        precondition(steeringUsage.pendingCheckpoint(approvedThrough: 100) == .charges)
        precondition((try? steeringUsage.reserve(approvedThrough: 100)) == nil)
        steeringUsage.receive(1)
        precondition(steeringUsage.exhausted && (try? steeringUsage.reserve(approvedThrough: 120)) == nil)
        reviewedBar.reviewedRequestsThrough = nil
        precondition(reviewedBar.gear.toolTip?.contains("OpenRouter paused") == true)
        precondition((try? usage.reserve(approvedThrough: 150)) == nil)
        checkReviewSender()
        try checkUsageMenu()
        try checkPriceBoundaries()
        var metered = ModelUsage()
        try metered.reserve()
        metered.receive(0.0)
        for _ in 0..<11 { try metered.reserve() }
        precondition(metered.unconfirmed == 11 && metered.tenths == 1)
        bar.usage = metered
        for size in BarSize.allCases {
            bar.resize(size)
            bar.working(true)
            bar.action("Viewing")
            precondition(!bar.stop.isHidden && bar.rim.phase == .working)
            let menu = bar.options()
            precondition(menu.item(withTitle: metered.costSummary) != nil)
            precondition(menu.item(withTitle: "11 without cost confirmation") != nil)
            if size == .small {
                let hint = bar.usageHint
                precondition(!hint.isHidden && hint.stringValue == metered.notice)
                precondition(!hint.frame.intersects(bar.status.frame) && !hint.frame.intersects(bar.keyboard.frame))
                precondition(hint.intrinsicContentSize.width <= hint.frame.width)
            } else { precondition(bar.usageHint.isHidden) }
            bar.ready("Review this step", "HOLD")
            precondition(bar.usageHint.isHidden && !bar.status.stringValue.contains(metered.notice))
            bar.working(false)
        }
        metered.receive(.nan)
        metered.receive(-1)
        precondition(metered.receipts == 1)
        metered.receive(1.24)
        precondition(metered.tenths == 6 && metered.chargeShare == 0.62)
        metered.receive(0.76)
        precondition(metered.tenths == 10 && (try? metered.reserve()) == nil)
        precondition(metered.receipts == 3 && metered.unconfirmed == 9)
        if CommandLine.arguments.dropFirst() == ["--timed"] {
            bar.resize(.small)
            bar.working(true)
            bar.action("Viewing")
            var thresholds: [Bar] = []
            for tenth in 1...10 {
                var hits = ModelUsage()
                for i in 1...(tenth * 12) {
                    if i == 61 { precondition(hits.confirm(hits)) }
                    try hits.reserve()
                }
                let display = Bar()
                display.modelEnabled = true
                display.working(true)
                display.action("Viewing")
                display.usage = hits
                precondition(!display.usageHint.isHidden)
                precondition(display.usageHint.stringValue == (tenth == 5 ? "Calls paused" : hits.notice))
                thresholds.append(display)
            }
            let start = clockMS()
            bar.usage = metered
            let stopFrame = bar.stop.frame
            precondition(!bar.usageHint.isHidden && bar.usageHint.stringValue == "100% cost cap")
            precondition(bar.usageHint.intrinsicContentSize.width <= bar.usageHint.frame.width)
            repeat {
                try await delay(40)
                precondition(!bar.stop.isHidden && bar.stop.frame == stopFrame && bar.rim.phase == .working)
                precondition(bar.status.stringValue == "Viewing")
                for display in thresholds {
                    precondition(!display.stop.isHidden && display.stop.frame == stopFrame && display.rim.phase == .working)
                    if clockMS() - start < 19_500 { precondition(!display.usageHint.isHidden) }
                }
            } while !bar.usageHint.isHidden && clockMS() - start < 22_000
            let duration = clockMS() - start
            precondition(bar.usageHint.isHidden && (19_950...21_500).contains(duration))
            for (i, display) in thresholds.enumerated() {
                precondition(display.usageHint.isHidden == (i != 4))
            }
            print("Nonblocking usage notices expired in", Int(duration), "ms. Halfway pause still visible.")
        }
        print("Usage, receipts, bar sizes, dragging, keyboard, reviews, microphone, task and recovery passed")
    }
}
