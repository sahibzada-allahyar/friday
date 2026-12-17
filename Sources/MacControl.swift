import AppKit
import Carbon
import IOKit.ps

/// Final user commands. The desktop planner can only open a named app menu, tied to its observed window.
enum MacControl: Equatable {
    case battery, desktop, search, fullScreen(Bool), menu(String), playback(Bool), position, seek(Seek?), adjust(String, Int)

    enum Seek: Equatable {
        case position(Double), offset(Double)

        func goal(from current: Double) -> Double? {
            switch self {
            case .position(let target): return (0...100).contains(target) ? target : nil
            case .offset(let delta):
                guard (-100...100).contains(delta), delta != 0 else { return nil }
                return min(100, max(0, current + delta))
            }
        }
    }

    var op: String {
        switch self {
        case .battery: return "battery"
        case .desktop: return "show_desktop"
        case .search: return "focus_search"
        case .fullScreen(let enter): return enter ? "full_screen" : "exit_full_screen"
        case .menu: return "app_menu"
        case .playback(let play): return play ? "play" : "pause"
        case .position: return "playback_position"
        case .seek: return "seek_playback"
        case .adjust(let name, let delta): return name + (delta > 0 ? "_up" : "_down")
        }
    }

    private static func normalized(_ raw: String, keepUnits: Bool = false) -> String {
        let text = keepUnits ? raw.lowercased().trimmingCharacters(
            in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?"))) : raw.canonical
        return text.replacingOccurrences(
            of: #"^(?:(?:ok(?:ay)?|yeah|please|(?:friday|takeoff)|just|that['’]s cool|can you|could you|would you|can we|could we)[, .!]+)+"#,
            with: "", options: .regularExpression)
            .replacingOccurrences(of: #" (?:please|for me)$"#, with: "", options: .regularExpression)
    }

    private static func playback(_ text: String) -> Self? {
        let media = #"(?:music|song|track|audio|video|movie|clip)"#
        guard let match = text.groups(
            #"^(?:(?:press|hit) (?:the )?)?(play|resume|pause)(?: (?:it|(?:the |this |the current )?\#(media)|playback|button|key))?(?: for now)?$"#
        ) else { return nil }
        return .playback(match[1] != "pause")
    }

    enum Interruption { case stop, pausePlayer, ignore }

    // Pause interrupts work. Only a complete, fresh request for the
    // foreground player can turn Pause into input while idle.
    static func interruption(_ raw: String, working: Bool, final: Bool = true,
                             interruptionOnly: Bool = false) -> Interruption? {
        let stop = Local.stop(raw)
        if stop && (working || Local.stop(raw, exact: true)) { return .stop }
        let text = normalized(raw)
        if Local.stop(text, exact: true) || text == "pause for now" { return stop || final ? .stop : .ignore }
        guard playback(text) == .playback(false) else { return stop ? .stop : nil }
        guard final else { return .ignore }
        if working { return .stop }
        return interruptionOnly ? .ignore : .pausePlayer
    }

    static func parse(_ raw: String) -> Self? {
        let text = normalized(raw)
        if text.groups(#"^(?:(?:check|show|read|tell me|what['’]s|what is|how much) )?(?:(?:my|the) )?battery(?: (?:level|percentage|charge|life))?(?: at the top| in the menu bar| do i have left)?$"#) != nil {
            return .battery
        }
        if text.groups(#"^(?:(?:show|go to|go back to|return to|see|show me|switch to) )?(?:(?:my|the) )?(?:mac |macos |home screen |home like )?desktop(?: home page)?$"#) != nil {
            return .desktop
        }
        if text.groups(#"^(?:search (?:in )?here|(?:open|focus|click|click on) (?:the )?search (?:bar|field|box))$"#) != nil {
            return .search
        }
        if text.groups(#"^(?:make (?:it|this|the window) |go |enter |switch to |put it in )?full ?screen(?: mode)?$"#) != nil {
            return .fullScreen(true)
        }
        if text.groups(#"^(?:leave|exit|get out of|make (?:it|this|the window) not) full ?screen(?: mode)?(?:,? yeah)?$"#) != nil { return .fullScreen(false) }
        if let title = Local.menuTitle(text),
           Local.commands(raw)?.first?.op != "say" {
            return .menu(title)
        }
        if text.groups(#"^(?:(?:show|read|tell me|what is|what['’]s) )?(?:the )?(?:current )?(?:playback|playhead) position$"#) != nil {
            return .position
        }
        // Normal canonicalization strips the percent sign. Claim malformed
        // seek requests locally so a planner cannot guess a time or a click.
        let seek = #"^(?:seek(?: (?:the |this )?(?:video|movie|clip|audio))?|(?:set|move) (?:the )?(?:playhead|playback position))"#
        let move = #"(?:forwards?|back(?:wards?)?)"#
        if text.groups(seek + #" (?:to|by|\#(move))\b"#) != nil {
            let request = normalized(raw, keepUnits: true)
            let amount = #"([0-9]{1,3}(?:\.[0-9])?|[a-z]+(?:[ -][a-z]+){0,3}?)(?: ?%| percent)\z"#
            guard let fields = request.groups(seek + #" (?:(to)|(\#(move))(?: by)?) "# + amount),
                  let value = Local.spokenNumber(fields[3]), (0...100).contains(value) else { return .seek(nil) }
            if fields[1] == "to" { return .seek(.position(value)) }
            guard value > 0 else { return .seek(nil) }
            return .seek(.offset(fields[2].hasPrefix("back") ? -value : value))
        }
        if let playback = playback(text) { return playback }
        let names = "(volume|brightness)"
        if let m = text.groups("^(?:(?:turn|move|put) )?(?:the |my |screen |display )?" + names + " (up|down)$") {
            return .adjust(m[1], m[2] == "up" ? 1 : -1)
        }
        if let m = text.groups("^(turn up|turn down|increase|decrease|raise|lower) (?:the |my )?(?:screen |display )?" + names + "$") {
            return .adjust(m[2], ["turn up", "increase", "raise"].contains(m[1]) ? 1 : -1)
        }
        return nil
    }

    static func batteryLevel() -> Int? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() else { return nil }
        for item in sources as NSArray {
            guard let source = IOPSGetPowerSourceDescription(info, item as CFTypeRef)?.takeUnretainedValue() as? [String: Any],
                  source[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let level = source[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = source[kIOPSMaxCapacityKey] as? Int, maximum > 0, (0...maximum).contains(level)
            else { continue }
            return Int((Double(level) * 100 / Double(maximum)).rounded())
        }
        return nil
    }

    @MainActor func run(_ drive: Drive, menuScope: (keyboard: KeyboardTarget, page: WebDocument?)? = nil) async throws -> String {
        try Task.checkCancellation()
        let pid = drive.activePID
        switch self {
        case .battery:
            guard let level = Self.batteryLevel() else { throw Problem("No internal battery reading is available.") }
            return "Battery \(level)%"
        case .desktop:
            // Mission Control's Show Desktop mode. No shell or configurable arguments.
            guard pid == drive.frontPID else { throw Problem("Focus changed before showing the desktop.") }
            try drive.check()
            // Absence of a filtered window list is not proof of desktop state.
            guard let before = Self.visibleAppWindows(), !before.isEmpty else {
                throw Problem("I can’t verify whether windows cover the desktop.")
            }
            let url = URL(fileURLWithPath: "/System/Applications/Mission Control.app")
            guard let bundle = Bundle(url: url), bundle.bundleIdentifier == "com.apple.exposelauncher",
                  let executable = bundle.executableURL else { throw Problem("Mission Control is unavailable.") }
            let process = Process()
            process.executableURL = executable
            process.arguments = ["1"]
            try drive.checkInputDispatch()
            try process.run()
            for _ in 0..<30 {
                try await delay(60)
                if let after = Self.visibleAppWindows(), after.isEmpty, !before.isEmpty {
                    return "No normal app windows are visible"
                }
            }
            throw Problem("Show Desktop requested. I couldn’t confirm the desktop was clear.")
        case .search:
            try drive.check()
            let problem = Problem("I couldn’t verify a unique search field in this window.")
            guard let window = AX.focused(pid), let bounds = AX.frame(window),
                  drive.displayBounds?.contains(CGPoint(x: bounds.midX, y: bounds.midY)) != false else { throw problem }
            let fields = await Task.detached { () -> [AXUIElement] in
                var queue = [window], result = [AXUIElement]()
                let deadline = clockMS() + 450
                var i = 0
                while i < queue.count && i < 400 && clockMS() < deadline {
                    let el = queue[i]
                    i += 1
                    let role = AX.value(el, kAXRoleAttribute) as? String
                    if role == kAXTextFieldRole,
                       AX.value(el, kAXSubroleAttribute) as? String == kAXSearchFieldSubrole,
                       let rect = AX.frame(el), bounds.contains(rect), !rect.isEmpty,
                       AX.value(el, kAXEnabledAttribute) as? Bool != false {
                        result.append(el)
                    } else if role != "AXWebArea" { queue.append(contentsOf: Self.children(el).prefix(401)) }
                }
                return i == queue.count ? result : []
            }.value
            try drive.check()
            try drive.checkInputDispatch()
            guard fields.count == 1, let field = fields.first, let rect = AX.frame(field),
                  let hit = try? AX.pointerTarget(at: CGPoint(x: rect.midX, y: rect.midY), pid: pid),
                  CFEqual(hit.element, field), CFEqual(hit.window, window), hit.bounds == rect,
                  AX.focused(pid).map({ CFEqual($0, window) }) == true,
                  AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
            else { throw problem }
            try await delay(90)
            try drive.check()
            guard KeyboardTarget.read(pid).field.map({ CFEqual($0, field) }) == true else { throw problem }
            return "Search field focused"
        case .fullScreen(let enter):
            return try await Self.setFullScreen(enter, on: drive, pid: pid)
        case .menu(let name):
            guard menuScope == nil || menuScope?.keyboard.window != nil else {
                throw Problem("No verified window for the menu.")
            }
            let expectedWindow = menuScope?.keyboard.window.map(TopMenu.Window.identified)
            let opened = try await Self.openMenu(read: { try Self.topMenu(name.canonical, pid: pid) }, beforePress: { target in
                guard target.window == (try Self.menuWindow(pid)) else { throw Problem("The focused window changed.") }
                if let menuScope {
                    let live = KeyboardTarget.read(pid)
                    guard menuScope.keyboard.permits(live),
                          menuScope.page.map({ WebDocument.read(live, pid: pid) == $0 }) != false,
                          menuScope.page == nil || menuScope.keyboard.permits(KeyboardTarget.read(pid))
                    else { throw Problem("The document or focus changed. No menu opened.") }
                }
            }, press: {
                AXUIElementPerformAction($0, kAXPressAction as CFString)
            }, expectedWindow: expectedWindow, check: { writing in
                try drive.check()
                guard drive.activePID == pid else { throw Problem("The active app changed.") }
                if writing { try drive.checkInputDispatch() }
            })
            return opened ? "Opened \(name.capitalized)" : "\(name.capitalized) menu already selected"
        case .position:
            let focus = try await drive.focus()
            let progress = try await Task.detached(priority: .userInitiated) {
                try Self.playbackPosition(in: focus, pid: pid).percent
            }.value
            _ = try await drive.focus(matching: focus)
            return "Playback position • " + String(format: "%.1f%%", progress)
        case .seek(let goal):
            guard let goal else { throw Problem("Pause the player and try “Seek to 25%” or “Seek forward 10%”.") }
            let focus = try await drive.focus()
            return try await Self.setPosition(goal, read: { try Self.pausedPlayer(in: focus, pid: pid) }, write: { slider, value in
                AXUIElementSetAttributeValue(slider, kAXValueAttribute as CFString, NSNumber(value: value))
            }, check: { slider, writing in
                try drive.check(slider?.center)
                guard drive.activePID == pid, !IsSecureEventInputEnabled() else { throw Problem("The player changed.") }
                if let slider, drive.displayBounds?.contains(slider.bounds) == false {
                    throw Problem("Show the entire playhead on the selected display.")
                }
                if writing { try drive.checkInputDispatch() }
            })
        case .playback(let play):
            return try await Self.setPlayback(play, read: { Self.transport(pid) }, press: {
                AXUIElementPerformAction($0, kAXPressAction as CFString)
            }, check: { writing in
                try drive.check()
                guard drive.activePID == pid else { throw Problem("The player changed.") }
                if writing { try drive.checkInputDispatch() }
            })
        case .adjust(let control, let direction):
            return try await Self.adjust(control, direction: direction, drive: drive)
        }
    }

    // A time slider can expose seconds, frames, or an arbitrary range.
    // Report the fraction, never assume that the raw unit is seconds.
    static func percent(_ value: Double, lower: Double, upper: Double) -> Double? {
        let width = upper - lower
        guard width.isFinite, width > 0, (lower...upper).contains(value) else { return nil }
        return (value - lower) / width * 100
    }

    struct Playhead {
        let hit: AX.PointerTarget
        let low, high, percent: Double

        // A slider may report a discrete position. Require real progress
        // toward an interior target and at most a point of visible error,
        // capped even on short tracks. Endpoints still require an exact hit.
        func reached(_ goal: Double, from start: Double) -> Bool {
            let error = abs(percent - goal)
            if error < 0.000001 { return true }
            let length = max(hit.bounds.width, hit.bounds.height)
            return goal > 0 && goal < 100 && percent > 0 && percent < 100
                && error < abs(start - goal) && error <= min(0.25, 100 / length)
        }
    }

    static func playheadLabel(in labels: [Target], window: CGRect) -> Target? {
        let names = ["playhead", "playhead position", "playback position", "playback progress",
                     "playback timeline", "media position", "video position", "seek bar",
                     "timeline", "time slider", "movie position", "scrubber"]
        let matches = labels.filter { names.contains($0.name.canonical) }
        guard matches.count == 1, let target = matches.first,
              Target.validTextBounds(target.rect), window.contains(target.rect) else { return nil }
        return target
    }

    private static func playbackPosition(in focus: KeyboardTarget, pid: pid_t,
                                         labels: [Target]? = nil) throws -> Playhead {
        let problem = Problem("Show one player with a visible playback slider and try again.")
        guard let window = focus.window, let area = AX.frame(window) else { throw problem }
        let available = try labels ?? AX.controlLabels(pid, rect: area)
        guard let target = playheadLabel(in: available, window: area) else { throw problem }
        let hit = try AX.pointerTarget(at: target.center, pid: pid)
        func number(_ key: String) -> Double? {
            guard let raw = AX.value(hit.element, key), CFGetTypeID(raw) == CFNumberGetTypeID() else { return nil }
            return (raw as? NSNumber)?.doubleValue
        }
        guard CFEqual(window, hit.window), hit.windowBounds == area, hit.bounds == target.rect,
              hit.label == target.name, [kAXSliderRole, kAXProgressIndicatorRole].contains(hit.role),
              let low = number(kAXMinValueAttribute), let high = number(kAXMaxValueAttribute),
              let value = number(kAXValueAttribute), let result = percent(value, lower: low, upper: high),
              hit.matches(try AX.pointerTarget(at: target.center, pid: pid)) else { throw problem }
        return Playhead(hit: hit, low: low, high: high, percent: result)
    }

    // A progress indicator can report position but can never authorize a write.
    struct PausedPlayer: @unchecked Sendable {
        let player: Transport
        let dial: Playhead

        init?(_ player: Transport, dial: Playhead, enabled: Bool, writable: Bool) {
            guard case .known = player.document, !player.playing, enabled, writable,
                  dial.hit.role == kAXSliderRole, CFEqual(player.window, dial.hit.window),
                  Target.validTextBounds(dial.hit.bounds), dial.hit.windowBounds?.contains(dial.hit.bounds) == true,
                  (0...100).contains(dial.percent), percent(dial.low, lower: dial.low, upper: dial.high) != nil
            else { return nil }
            self.player = player
            self.dial = dial
        }

        func sameTarget(_ next: Self) -> Bool {
            player.sameTarget(next.player) && dial.hit.matches(next.dial.hit)
                && dial.low == next.dial.low && dial.high == next.dial.high
        }
    }

    enum SeekRead: Error { case incomplete }

    private static func pausedPlayer(in focus: KeyboardTarget, pid: pid_t) throws -> PausedPlayer? {
        guard case .known = focus.document, let window = focus.window else { return nil }
        guard let player = transport(pid) else {
            // An incomplete scan is not a receipt. Distinguish it from
            // losing focus or observing a changed or unpaused player.
            guard focus.permits(KeyboardTarget.read(pid)) else { return nil }
            throw SeekRead.incomplete
        }
        guard CFEqual(player.window, window), player.document == focus.document, !player.playing,
              let dial = player.toggle?.dial ?? (try? playbackPosition(in: focus, pid: pid)) else { return nil }
        let slider = dial.hit.element
        var writable = DarwinBoolean(false)
        guard AXUIElementSetMessagingTimeout(slider, 0.25) == .success,
              AXUIElementIsAttributeSettable(slider, kAXValueAttribute as CFString, &writable) == .success,
              let enabled = AX.value(slider, kAXEnabledAttribute), CFGetTypeID(enabled) == CFBooleanGetTypeID(),
              (player.toggle == nil ? title(player.item) == "play" :
                checkedPlayback(AX.value(player.item, kAXValueAttribute)) == false),
              focus.permits(KeyboardTarget.read(pid)) else { return nil }
        return PausedPlayer(player, dial: dial, enabled: CFEqual(enabled, kCFBooleanTrue), writable: writable.boolValue)
    }

    @MainActor static func setPosition(_ request: Seek, read: @escaping @Sendable () throws -> PausedPlayer?,
                                      write: @escaping @Sendable (AXUIElement, Double) -> AXError,
                                      check: @escaping @MainActor (AX.PointerTarget?, Bool) throws -> Void) async throws -> String {
        let problem = Problem("Show a paused player with one editable playhead in a known document.")
        let uncertain = Problem("I couldn’t verify the seek. Check the playhead before retrying.")
        try Task.checkCancellation()
        try check(nil, false)
        let initial = try? await Task.detached(priority: .userInitiated, operation: read).value
        try Task.checkCancellation()
        guard let before = initial, let goal = request.goal(from: before.dial.percent) else { throw problem }
        let dial = before.dial
        try check(dial.hit, false)
        let value = goal == 100 ? dial.high : dial.low + (dial.high - dial.low) * (goal / 100)
        guard let achieved = percent(value, lower: dial.low, upper: dial.high),
              abs(achieved - goal) < 0.000001 else { throw problem }
        let already = abs(dial.percent - goal) < 0.000001
        if !already { try await delay(200) }
        // Re-read the paused status, dial and document before one write.
        // Keep potentially slow native calls off the main actor.
        let request = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let current = try? read()
            try Task.checkCancellation()
            guard let next = current, before.sameTarget(next), next.dial.percent == dial.percent else { throw problem }
            try await check(next.dial.hit, !already)
            try Task.checkCancellation()
            if !already, write(next.dial.hit.element, value) != .success { throw uncertain }
        }
        try await withTaskCancellationHandler { try await request.value } onCancel: { request.cancel() }
        try Task.checkCancellation()
        let result = "Paused at " + String(format: "%.1f%%", goal)
        if already { return result }
        // Reserve a confirmation even if the first hit arrives on the
        // last poll. The receiver can settle from a requested value to a
        // rounded one. Require two consecutive identical in-range readings.
        var receipt: Double?
        let polls = 10
        for attempt in 0...polls {
            if attempt == polls && receipt == nil { break }
            try await delay(receipt == nil ? 60 : 200)
            try check(dial.hit, false)
            let latest: PausedPlayer?
            do { latest = try await Task.detached(priority: .userInitiated, operation: read).value }
            catch SeekRead.incomplete {
                try Task.checkCancellation()
                try check(dial.hit, false)
                guard receipt == nil else { throw uncertain }
                continue
            }
            try Task.checkCancellation()
            guard let after = latest, before.sameTarget(after) else { throw uncertain }
            try check(after.dial.hit, false)
            try Task.checkCancellation()
            let observed = after.dial.percent
            if receipt == observed {
                let actual = "Paused at " + String(format: "%.1f%%", observed)
                if actual == result { return result }
                return actual + String(format: " (requested %.1f%%)", goal)
            }
            if after.dial.reached(goal, from: dial.percent) { receipt = observed }
            else if receipt != nil || observed != dial.percent { throw uncertain }
        }
        throw uncertain
    }

    private static func sameWindow(_ window: AXUIElement, pid: pid_t) -> Bool {
        AX.focused(pid).map { CFEqual($0, window) } == true
    }

    private static func fullScreenState(_ window: AXUIElement) throws -> Bool? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &value)
        if status == .attributeUnsupported { return nil }
        guard status == .success, let value, CFGetTypeID(value) == CFBooleanGetTypeID(),
              let state = value as? Bool else { throw Problem("Couldn’t read the window’s full-screen state.") }
        return state
    }

    @MainActor private static func setFullScreen(_ enter: Bool, on drive: Drive, pid: pid_t) async throws -> String {
        let wrongWindow = Problem("Focus the window on the selected display first.")
        let changed = Problem("The focused window changed. Check its full-screen state.")
        try drive.check()
        let target = await Task.detached(priority: .userInitiated) { () -> (AXUIElement, CGRect)? in
            guard let window = AX.focused(pid), let frame = AX.frame(window), Target.validTextBounds(frame)
            else { return nil }
            return (window, frame)
        }.value
        try drive.check()
        guard drive.activePID == pid, let (window, frame) = target else { throw wrongWindow }
        let point = CGPoint(x: frame.midX, y: frame.midY)
        let check: @MainActor @Sendable (Bool) throws -> Void = { writing in
            try drive.check(writing ? point : nil)
            guard drive.activePID == pid else { throw changed }
            if writing { try drive.checkInputDispatch() }
        }
        try drive.check(point)

        let attribute = "AXFullScreen"
        let request = Task.detached(priority: .userInitiated) { () throws -> (AXError, Bool)? in
            try Task.checkCancellation()
            _ = AXUIElementSetMessagingTimeout(window, 0.45)
            let current = try fullScreenState(window)
            var writable = DarwinBoolean(false)
            let capability = current == nil || current == enter ? .attributeUnsupported :
                AXUIElementIsAttributeSettable(window, attribute as CFString, &writable)
            guard capability == .success || capability == .attributeUnsupported else {
                throw Problem("Couldn’t read how the window changes full-screen mode.")
            }
            let settable = capability == .success && writable.boolValue
            let item = current != enter && !settable ? fullScreenItem(pid, enter: enter) : nil
            // Check the original window again after the slower menu/attribute reads.
            guard AX.frame(window) == frame else { throw changed }
            if let item {
                _ = AXUIElementSetMessagingTimeout(item, 0.45)
                var owner: pid_t = 0
                guard AXUIElementGetPid(item, &owner) == .success, owner == pid,
                      fullScreenMenuDirection(title(item)) == enter,
                      AX.value(item, kAXEnabledAttribute) as? Bool == true else { throw changed }
            }
            guard try fullScreenState(window) == current else { throw changed }
            try await check(current != enter)
            // The main-actor hop can allow focus to move inside this app.
            // A View menu press acts on the currently focused window.
            guard sameWindow(window, pid: pid) else { throw changed }
            try Task.checkCancellation()
            if current == enter { return nil }
            if settable {
                return (AXUIElementSetAttributeValue(window, attribute as CFString,
                            enter ? kCFBooleanTrue : kCFBooleanFalse), false)
            }
            if let item {
                return (AXUIElementPerformAction(item, kAXPressAction as CFString), true)
            }
            throw Problem("The window doesn’t offer that full-screen action.")
        }
        let response = try await withTaskCancellationHandler {
            try await request.value
        } onCancel: { request.cancel() }
        try check(false)
        let message = enter ? "Full screen" : "Left full screen"
        guard let (outcome, usedMenu) = response else { return message }
        drive.log("window_control", ["source": usedMenu ? "view_menu" : "ax_attribute",
                                     "status": outcome.rawValue])
        try await confirmFullScreen(after: outcome, check: { try check(false) }) { i in
            guard let live = AX.focused(pid) else { return false }
            guard CFEqual(live, window) else { throw changed }
            let result: Bool?
            do {
                if let state = try fullScreenState(window) {
                    result = state == enter
                } else if usedMenu {
                    result = i % 5 == 4 ? fullScreenItem(pid, enter: !enter) != nil : nil
                } else { result = false }
            } catch { result = false }
            guard let final = AX.focused(pid) else { return false }
            guard CFEqual(final, window) else { throw changed }
            return result
        }
        return message
    }

    // A timeout or generic error can leave the result of a dispatched
    // change uncertain. Never send another action to resolve the ambiguity.
    // Require two consecutive confirmations for an unacknowledged write.
    @MainActor static func confirmFullScreen(after outcome: AXError, check: () throws -> Void,
                                             observe: @escaping @Sendable (Int) throws -> Bool?) async throws {
        try await confirmTransition(after: outcome, within: 2_700,
            problem: Problem("Couldn’t verify full screen for the focused window."), check: check, observe: observe)
    }

    @MainActor private static func confirmTransition(after outcome: AXError, within timeout: Int, every interval: Int = 60,
        requirePersistence: Bool = false, problem: Problem, check: () throws -> Void,
        observe: @escaping @Sendable (Int) throws -> Bool?) async throws {
        guard outcome == .success || outcome == .cannotComplete || outcome == .failure else { throw problem }
        var confirmed = false
        let deadline = clockMS() + Double(timeout)
        for i in 0..<(timeout / interval) {
            try await delay(interval)
            try check()
            guard clockMS() <= deadline else { break }
            let observation = Task.detached(priority: .userInitiated) { try observe(i) }
            let match = try await withTaskCancellationHandler {
                try await observation.value
            } onCancel: { observation.cancel() }
            try Task.checkCancellation()
            try check()
            guard clockMS() <= deadline else { break }
            if let match {
                if match && (confirmed || outcome == .success && !requirePersistence) { return }
                confirmed = match
            }
        }
        throw problem
    }

    private static func visibleAppWindows() -> [CGWindowID]? {
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                     kCGNullWindowID) as? [[String: Any]], !rows.isEmpty else { return nil }
        var windows = [CGWindowID]()
        for row in rows {
            guard let layer = row[kCGWindowLayer as String] as? Int,
                  let owner = row[kCGWindowOwnerPID as String] as? pid_t,
                  let id = row[kCGWindowNumber as String] as? CGWindowID else { return nil }
            if layer == 0 && owner != getpid() { windows.append(id) }
        }
        return windows
    }
    private static func children(_ el: AXUIElement) -> [AXUIElement] {
        AX.value(el, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    private static func title(_ el: AXUIElement) -> String {
        for key in [kAXTitleAttribute, kAXDescriptionAttribute] {
            if let s = AX.value(el, key) as? String, !s.isEmpty { return s.canonical }
        }
        return ""
    }
    private static func menuBar(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard let bar = AX.value(app, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return nil }
        return (bar as! AXUIElement)
    }
    private static func menus(_ pid: pid_t) -> [AXUIElement] {
        menuBar(pid).map(children) ?? []
    }

    struct TopMenu: @unchecked Sendable {
        enum Window: Equatable {
            case identified(AXUIElement)
            case absent(AXError)

            static func == (lhs: Self, rhs: Self) -> Bool {
                switch (lhs, rhs) {
                case let (.identified(a), .identified(b)): return CFEqual(a, b)
                case let (.absent(a), .absent(b)): return a == b
                default: return false
                }
            }
        }
        enum State: Equatable {
            case selected(Bool)
            case visibleChildren(Bool)

            func opened(after prior: Self) -> Bool {
                (prior == .selected(false) && self == .selected(true)) ||
                    (prior == .visibleChildren(false) && self == .visibleChildren(true))
            }
        }
        let bar, item: AXUIElement
        let window: Window
        let state: State

        func matches(_ other: Self) -> Bool {
            sameMenu(other) && window == other.window
        }
        func sameMenu(_ other: Self) -> Bool { CFEqual(bar, other.bar) && CFEqual(item, other.item) }
    }
    private static func menuWindow(_ pid: pid_t) throws -> TopMenu.Window {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value)
        if result == .attributeUnsupported || result == .noValue { return .absent(result) }
        guard result == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else { throw Problem("Couldn’t verify which window owns the menu.") }
        return .identified(value as! AXUIElement)
    }
    private static func menuTitle(_ item: AXUIElement) throws -> String? {
        for key in [kAXTitleAttribute, kAXDescriptionAttribute] {
            var raw: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(item, key as CFString, &raw)
            if status == .attributeUnsupported || status == .noValue { continue }
            guard status == .success, let name = raw as? String else {
                throw Problem("Couldn’t verify the names in the active app’s menu bar.")
            }
            if !name.trim.isEmpty { return name.canonical }
        }
        return nil
    }
    private static func topMenu(_ name: String, pid: pid_t) throws -> TopMenu {
        let problem = Problem("Couldn’t verify one enabled \(name) menu in the active app.")
        let window = try menuWindow(pid)
        guard let bar = menuBar(pid) else { throw problem }
        var matches = [AXUIElement]()
        for child in children(bar) {
            try Task.checkCancellation()
            AXUIElementSetMessagingTimeout(child, 0.12)
            if try menuTitle(child) == name { matches.append(child) }
        }
        guard matches.count == 1, let item = matches.first else { throw problem }
        AXUIElementSetMessagingTimeout(item, 0.25)
        var owner: pid_t = 0
        guard AXUIElementGetPid(item, &owner) == .success, owner == pid,
              AX.value(item, kAXRoleAttribute) as? String == kAXMenuBarItemRole,
              AX.value(item, kAXEnabledAttribute) as? Bool == true else { throw problem }
        var raw: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(item, kAXSelectedAttribute as CFString, &raw)
        let state: TopMenu.State
        if status == .success, let raw, CFGetTypeID(raw) == CFBooleanGetTypeID(), let selected = raw as? Bool {
            state = .selected(selected)
        } else {
            guard status == .attributeUnsupported,
                  let visible = AX.value(item, kAXVisibleChildrenAttribute) as? [AXUIElement],
                  visible.count <= 1 else { throw problem }
            if let menu = visible.first {
                guard AXUIElementGetPid(menu, &owner) == .success, owner == pid,
                      AX.value(menu, kAXRoleAttribute) as? String == kAXMenuRole,
                      let parent = AX.value(menu, kAXParentAttribute), CFEqual(parent, item) else { throw problem }
            }
            state = .visibleChildren(!visible.isEmpty)
        }
        if state == .selected(false) || state == .visibleChildren(false) {
            var actions: CFArray?
            guard AXUIElementCopyActionNames(item, &actions) == .success,
                  (actions as? [String])?.contains(kAXPressAction) == true else { throw problem }
        }
        guard try menuWindow(pid) == window else { throw Problem("The focused window changed.") }
        return TopMenu(bar: bar, item: item, window: window, state: state)
    }

    @MainActor static func openMenu(read: @escaping @Sendable () throws -> TopMenu,
        beforePress: @escaping @Sendable (TopMenu) throws -> Void,
        press: @escaping @Sendable (AXUIElement) -> AXError,
        expectedWindow: TopMenu.Window? = nil,
        check: @escaping @MainActor (Bool) throws -> Void) async throws -> Bool {
        let changed = Problem("The menu or its window changed. Check the current menu before continuing.")
        try check(false)
        let before = try await Task.detached(priority: .userInitiated, operation: read).value
        try check(false)
        guard expectedWindow.map({ $0 == before.window }) != false else { throw changed }
        let request = Task.detached(priority: .userInitiated) { () throws -> AXError? in
            try Task.checkCancellation()
            let live = try read()
            guard before.matches(live), before.state == live.state else { throw changed }
            let alreadyOpen = live.state == .selected(true)
            guard live.state != .visibleChildren(true) else {
                throw Problem("Couldn’t verify whether the menu is already open.")
            }
            try await check(false)
            try beforePress(live)
            try await check(!alreadyOpen)
            try Task.checkCancellation()
            return alreadyOpen ? nil : press(live.item)
        }
        let outcome = try await withTaskCancellationHandler {
            try await request.value
        } onCancel: { request.cancel() }
        try check(false)
        guard let outcome else { return false }
        try await confirmTransition(after: outcome, within: 720, every: 40, requirePersistence: true,
            problem: Problem("The app didn’t confirm the menu opened."), check: { try check(false) }) { _ in
            let live = try read()
            if before.sameMenu(live), case .identified = before.window, case .absent = live.window {
                // A menu transition can briefly leave the app without a focused window.
                // Wait for the original window without treating the missing one as proof.
                return false
            }
            guard before.matches(live) else { throw changed }
            return live.state.opened(after: before.state)
        }
        return true
    }
    private static func fullScreenMenuDirection(_ name: String) -> Bool? {
        switch name {
        case "enter full screen": return true
        case "exit full screen": return false
        default: return nil
        }
    }
    static func fullScreenMenuIndex(_ actions: [String], enter: Bool) -> Int? {
        let matching = actions.indices.filter { fullScreenMenuDirection(actions[$0]) != nil }
        guard matching.count == 1, let index = matching.first,
              fullScreenMenuDirection(actions[index]) == enter else { return nil }
        return index
    }
    private static func fullScreenItem(_ pid: pid_t, enter: Bool) -> AXUIElement? {
        let views = menus(pid).filter { title($0) == "view" }
        guard views.count == 1, let view = views.first else { return nil }
        var actions = [(name: String, item: AXUIElement)]()
        for menu in children(view) {
            for item in children(menu) {
                guard !Task.isCancelled else { return nil }
                let name = title(item)
                guard fullScreenMenuDirection(name) != nil else { continue }
                guard AX.value(item, kAXRoleAttribute) as? String == kAXMenuItemRole,
                      let enabled = AX.value(item, kAXEnabledAttribute) as? Bool else { return nil }
                if enabled { actions.append((name, item)) }
            }
        }
        return fullScreenMenuIndex(actions.map(\.name), enter: enter).map { actions[$0].item }
    }
    struct Transport: @unchecked Sendable {
        let window, item: AXUIElement
        let document: KeyboardTarget.Document
        let playing: Bool

        var toggle: (button: AX.PointerTarget, dial: Playhead)? = nil

        func sameTarget(_ other: Self) -> Bool {
            guard CFEqual(window, other.window), CFEqual(item, other.item), document.permits(other.document)
            else { return false }
            switch (toggle, other.toggle) {
            case (nil, nil): return true
            case let (a?, b?):
                return a.button.matches(b.button) && a.dial.hit.matches(b.dial.hit) &&
                    a.dial.low == b.dial.low && a.dial.high == b.dial.high
            default: return false
            }
        }

        func confirms(_ next: Self) -> Bool {
            guard sameTarget(next), playing == next.playing else { return false }
            guard let first = toggle?.dial.percent, let last = next.toggle?.dial.percent else { return true }
            return playing ? last > first : last == first
        }
    }

    static func checkedPlayback(_ raw: CFTypeRef?) -> Bool? {
        guard let raw, CFGetTypeID(raw) == CFNumberGetTypeID() || CFGetTypeID(raw) == CFBooleanGetTypeID(),
              let value = raw as? NSNumber, value == 0 || value == 1 else { return nil }
        return value.boolValue
    }

    private static func transport(_ pid: pid_t) -> Transport? {
        let initial = KeyboardTarget.read(pid)
        var owner: pid_t = 0
        guard let window = initial.window, !initial.secure,
              let (item, toggle) = player(pid, focus: initial),
              AXUIElementGetPid(item, &owner) == .success, owner == pid,
              AXUIElementSetMessagingTimeout(item, 0.42) == .success,
              AX.value(item, kAXEnabledAttribute) as? Bool == true else { return nil }
        let playing: Bool
        if let toggle {
            guard case .known = initial.document,
                  let state = checkedPlayback(AX.value(item, kAXValueAttribute)),
                  let hit = try? AX.pointerTarget(at: toggle.button.center, pid: pid),
                  toggle.button.matches(hit), hit.pressable() else { return nil }
            playing = state
        } else {
            let action = title(item)
            guard action == "play" || action == "pause" else { return nil }
            playing = action == "pause"
        }
        let final = KeyboardTarget.read(pid)
        guard !final.secure,
              let current = final.window, CFEqual(current, window), initial.document.permits(final.document)
        else { return nil }
        return Transport(window: window, item: item, document: final.document, playing: playing, toggle: toggle)
    }

    // The same player must offer the opposite action. A new button in the
    // same window, or the same button in another document, proves nothing.
    @MainActor static func setPlayback(_ play: Bool, read: @escaping @Sendable () -> Transport?,
                                       press: @escaping @Sendable (AXUIElement) -> AXError,
                                       check: @escaping @MainActor (Bool) throws -> Void) async throws -> String {
        let problem = Problem("No stable Play or Pause control. Bring the player to the front.")
        try check(false)
        guard let before = await Task.detached(priority: .userInitiated, operation: read).value else { throw problem }
        try check(false)
        // A combined control is not a command. Confirm its binary state
        // against the same clock before accepting it or issuing one press.
        if before.toggle != nil {
            try await delay(200)
            try check(false)
        }
        if before.playing == play {
            if before.toggle != nil {
                let next = await Task.detached(priority: .userInitiated, operation: read).value
                try check(false)
                guard let next, before.confirms(next) else { throw problem }
            }
            return play ? "Already playing" : "Already paused"
        }

        // A native receiver may take time to acknowledge AXPress. Leave
        // the main actor free to handle Stop and never retry a press.
        let request = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            guard let latest = read(), before.confirms(latest), latest.playing != play else { throw problem }
            try await check(true)
            try Task.checkCancellation()
            return press(latest.item)
        }
        let outcome = try await withTaskCancellationHandler {
            try await request.value
        } onCancel: { request.cancel() }
        try Task.checkCancellation()
        guard outcome == .success else { throw Problem("The player didn’t acknowledge the press. Check playback.") }
        var candidate: (reading: Transport, at: Double)?
        for _ in 0..<18 {
            try await delay(70)
            try check(false)
            let result = await Task.detached(priority: .userInitiated, operation: read).value
            try check(false)
            guard let result else { candidate = nil; continue }
            guard before.sameTarget(result) else { throw problem }
            guard result.playing == play else { candidate = nil; continue }
            if result.toggle != nil {
                if candidate == nil { candidate = (result, clockMS()); continue }
                guard let candidate, clockMS() - candidate.at >= 200 else { continue }
                guard candidate.reading.confirms(result) else { throw problem }
            }
            return play ? "Playing" : "Paused"
        }
        throw Problem("The player didn’t confirm the change. Check playback before retrying.")
    }

    private static func player(_ pid: pid_t, focus: KeyboardTarget)
        -> (AXUIElement, (button: AX.PointerTarget, dial: Playhead)?)? {
        let items = menus(pid).filter { ["playback", "controls", "player"].contains(title($0)) }
            .flatMap(children).flatMap(children)
            .filter { ["play", "pause"].contains(title($0)) && AX.value($0, kAXEnabledAttribute) as? Bool != false }
        if !items.isEmpty { return items.count == 1 ? (items[0], nil) : nil }
        guard let window = focus.window, let bounds = AX.frame(window) else { return nil }
        let labels = AX.labels(pid, rect: bounds)
        let combined = ["play/pause", "play / pause", "play or pause"]
        let matches = labels.filter {
            ["play", "pause"].contains($0.name.canonical) || combined.contains($0.name.trim.lowercased())
        }
        guard matches.count == 1, let target = matches.first else { return nil }
        if combined.contains(target.name.trim.lowercased()) {
            guard let button = try? AX.pointerTarget(at: target.center, pid: pid),
                  button.role == kAXCheckBoxRole, button.label == target.name, button.pressable(),
                  CFEqual(button.window, window), button.windowBounds == bounds,
                  button.bounds == target.rect, bounds.contains(target.rect),
                  let dial = try? playbackPosition(in: focus, pid: pid, labels: labels) else { return nil }
            return (button.element, (button, dial))
        }
        guard let button = try? AX.pressTarget(at: target.center, pid: pid, label: target.name, report: { _ in }),
              !button.select, AX.value(button.element, kAXRoleAttribute) as? String == kAXButtonRole else { return nil }
        return (button.element, nil)
    }
    static func adjusted(_ value: Double, lower: Double, upper: Double, direction: Int) -> Double? {
        guard lower.isFinite, upper.isFinite, lower < upper, (lower...upper).contains(value),
              direction == 1 || direction == -1 else { return nil }
        return max(lower, min(upper, value + Double(direction) * (upper - lower) / 16))
    }
    @MainActor private static func adjust(_ control: String, direction: Int, drive: Drive) async throws -> String {
        try drive.check()
        let original = drive.activePID
        let problem = Problem("Couldn’t verify the \(control) slider in Control Centre.")
        guard let center = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter")
            .first(where: { $0.bundleURL?.path == "/System/Library/CoreServices/ControlCenter.app" }) else { throw problem }
        let pid = center.processIdentifier
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.15)
        func windows() -> [AXUIElement] { AX.value(root, kAXWindowsAttribute) as? [AXUIElement] ?? [] }
        if windows().isEmpty {
            guard try await MacNavigation.controlCentre.show(from: original, beforeInput: drive.checkInputDispatch) == pid else { throw problem }
        }
        func check() throws {
            try Task.checkCancellation()
            guard drive.frontPID == original || drive.frontPID == pid, !center.isTerminated,
                  AXIsProcessTrusted() else { throw problem }
        }
        var slider: AXUIElement?
        for _ in 0..<12 {
            try await delay(65)
            try check()
            var nodes = windows(), matches = [AXUIElement]()
            var i = 0
            while i < nodes.count {
                guard i < 150, nodes.count <= 150 else { throw problem }
                if i % 8 == 0 {
                    await Task.yield()
                    try check()
                }
                let item = nodes[i]
                i += 1
                if AX.value(item, kAXRoleAttribute) as? String == kAXSliderRole {
                    let key = (AX.value(item, kAXIdentifierAttribute) as? String ?? "").lowercased()
                    let label = title(item)
                    let names = control == "volume" ? ["volume", "sound"] : ["brightness", "display brightness", "display"]
                    if names.contains(label) || names.contains(where: { key.hasSuffix("-" + $0) || key.hasSuffix("-" + $0 + "-slider") }) {
                        matches.append(item)
                    }
                } else {
                    let children = children(item)
                    guard children.count <= 150 - nodes.count else { throw problem }
                    nodes.append(contentsOf: children)
                }
            }
            if matches.count > 1 { throw problem }
            if let found = matches.first { slider = found; break }
        }
        var owner: pid_t = 0
        guard let slider, AXUIElementGetPid(slider, &owner) == .success, owner == pid,
              AX.value(slider, kAXEnabledAttribute) as? Bool != false,
              let current = AX.value(slider, kAXValueAttribute) as? Double,
              let low = AX.value(slider, kAXMinValueAttribute) as? Double,
              let high = AX.value(slider, kAXMaxValueAttribute) as? Double,
              let next = adjusted(current, lower: low, upper: high, direction: direction)
        else { throw problem }
        if next == current { return "\(control.capitalized) is already at the limit." }
        try check()
        try drive.checkInputDispatch()
        guard let host = AX.value(slider, kAXWindowAttribute), CFGetTypeID(host) == AXUIElementGetTypeID(),
              windows().contains(where: { CFEqual($0, host) }),
              AX.value(slider, kAXValueAttribute) as? Double == current,
              AXUIElementSetAttributeValue(slider, kAXValueAttribute as CFString, NSNumber(value: next)) == .success
        else { throw problem }
        for _ in 0..<12 {
            try await delay(50)
            try check()
            guard windows().contains(where: { CFEqual($0, host) }) else { throw problem }
            if let value = AX.value(slider, kAXValueAttribute) as? Double,
               (low...high).contains(value), (value - current) * Double(direction) > 0,
               abs(value - next) <= (high - low) / 32 {
                return "\(control.capitalized) \(Int(((value - low) / (high - low) * 100).rounded()))%"
            }
        }
        throw problem
    }
}
