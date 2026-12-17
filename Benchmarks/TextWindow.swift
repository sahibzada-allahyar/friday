// Disposable AppKit receiver for a supervised, cloud-off Takeoff testing build.
// The field independently computes glyph points, checks the quantized hits,
// records selections, and refuses raw input or a change of focus.
import Cocoa
import Carbon

@main @MainActor enum TextWindow {
    typealias Item = [String: Any]
    static func halt(_ reason: String) -> Never {
        FileHandle.standardError.write(Data(("Text receiver stopped. " + reason + "\n").utf8))
        exit(2)
    }
    static func clock() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }

    static func main() {
        let args = CommandLine.arguments, parent = getppid()
        guard args.count == 5, args[1] == "--supervised", pid_t(args[2]) == parent, parent > 1,
            let variant = ["caret","range","reverse","stop","escape","readonly","highlight","document","drift"].first(where: { $0 == args[3] })
        else { halt("Unknown mode or parent.") }
        let folder = URL(fileURLWithPath: args[4], isDirectory: true)
        guard folder.lastPathComponent == variant,
              !FileManager.default.fileExists(atPath: folder.appendingPathComponent("truth.jsonl").path),
              FileManager.default.createFile(atPath: folder.appendingPathComponent("truth.jsonl").path, contents: nil),
              let file = try? FileHandle(forWritingTo: folder.appendingPathComponent("truth.jsonl")) else {
            halt("Use a new trial folder.")
        }
        func record(_ tag: String, _ fields: Item = [:]) {
            var row = fields
            row["event"] = tag
            row["ms"] = clock()
            guard let data = try? JSONSerialization.data(withJSONObject: row, options: .sortedKeys) else { halt("Bad event.") }
            file.write(data + Data([10]))
            if tag == "ready" { FileHandle.standardOutput.write(data + Data([10])) }
        }
        guard let prior = NSWorkspace.shared.frontmostApplication else { halt("No active desktop.") }
        let mouse = NSEvent.mouseLocation, end = clock() + 15_000
        func safe() -> Bool {
            guard clock() < end, getppid() == parent, NSEvent.mouseLocation == mouse,
                  CGDisplayIsAsleep(CGMainDisplayID()) == 0, !IsSecureEventInputEnabled(),
                  AXIsProcessTrusted(), CGPreflightPostEventAccess(), CGPreflightScreenCaptureAccess(),
                  let state = CGSessionCopyCurrentDictionary() as? Item,
                  state[kCGSessionOnConsoleKey as String] as? Bool == true,
                  state[kCGSessionLoginDoneKey as String] as? Bool == true,
                  state[kCGSessionUserIDKey as String] as? UInt32 == getuid(),
                  state["CGSSessionScreenIsLocked"] as? Bool != true else { return false }
            return [CGEventType.keyDown,.keyUp,.leftMouseDown,.rightMouseDown,.otherMouseDown,.scrollWheel,
                    .flagsChanged,.mouseMoved,.leftMouseDragged,.rightMouseDragged,.otherMouseDragged].allSatisfy {
                let time = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType:$0)
                return time.isFinite && time > 20
            }
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        guard safe(), let screen = NSScreen.screens.first else { halt("Preflight.") }
        let display = screen.frame, visible = screen.visibleFrame
        let reversed = variant == "reverse"
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 680, height: 202),
                              styleMask: .titled, backing: .buffered, defer: false, screen: screen)
        window.title = "Takeoff Notebook"
        window.animationBehavior = .none
        window.isMovable = false
        window.isRestorable = false
        let upperLeft = CGPoint(x: reversed ? visible.maxX - window.frame.width - 68 : visible.minX + 51,
                                y: visible.minY + window.frame.height + (reversed ? 118 : 69))
        window.setFrameTopLeftPoint(upperLeft)
        let bounds = window.frame
        guard visible.contains(bounds), bounds.minX > 0, display.maxY - bounds.maxY > 80 else { halt("Shifted position unavailable.") }
        let readOnly = variant == "readonly"
        let document = reversed ? "Field notes — Québec\n🌲  A second week of rain is forecast." :
            "Planning · 03\nCafe\u{301} ⛰️  amend the winter schedule again."
        let phrase = reversed ? "week of rain" : "winter schedule"
        let selection = (document as NSString).range(of: phrase)
        let caret = (document as NSString).range(of: "again").location
        let text = NSTextView(frame: CGRect(x: 19, y: 18, width: 642, height: 166))
        text.isRichText = false
        text.isEditable = !readOnly
        text.isSelectable = true
        text.font = .monospacedSystemFont(ofSize: reversed ? 24 : 21, weight: .regular)
        text.textContainerInset = NSSize(width: 12, height: 12)
        text.string = document
        window.contentView!.addSubview(text)
        guard safe(), NSWorkspace.shared.frontmostApplication?.processIdentifier == prior.processIdentifier else { halt("Desktop changed.") }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(text)
        let initial = NSRange(location: 0, length: variant == "highlight" ? 4 : 0)
        let desired = variant == "caret" ? NSRange(location: caret, length: 0) : selection
        text.setSelectedRange(initial)
        app.activate(ignoringOtherApps: true)
        var becameActive = false, published = false, drifted = false
        var expectedText = document, systemChange = false, changes = 0, last = initial
        let settle = clock() + 2_000
        var hasObserver = false
        let input = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown,
            .leftMouseDragged, .leftMouseUp, .keyDown, .keyUp, .scrollWheel]) { _ in
            FileHandle.standardError.write(Data("Unexpected receiver input.\n".utf8))
            exit(2)
        }
        guard input != nil else { halt("No input monitor.") }

        func point(_ n: Int, trailing: Bool) -> [Int] {
            let glyph = text.firstRect(forCharacterRange: NSRange(location: n, length: 1), actualRange: nil)
            guard bounds.contains(glyph), glyph.width >= 8, glyph.height >= 8 else { halt("Missing glyph.") }
            let x = glyph.minX + glyph.width * (trailing ? 0.78 : 0.22), y = bounds.maxY - glyph.midY
            let px = Int(((x - bounds.minX) * 1000 / bounds.width).rounded()), py = Int((y * 1000 / bounds.height).rounded())
            let sample = CGPoint(x: bounds.minX + bounds.width * CGFloat(px) / 1000,
                                 y: bounds.maxY - bounds.height * CGFloat(py) / 1000)
            let hit = text.convert(window.convertPoint(fromScreen: sample), from: nil)
            guard (1...999).contains(px), (1...999).contains(py), glyph.contains(sample),
                  text.visibleRect.contains(hit), text.characterIndexForInsertion(at:hit) == n + (trailing ? 1 : 0)
            else { halt("Ambiguous quantized hit.") }
            return [px, py]
        }
        func measure(_ tag: String) {
            let r = text.selectedRange()
            guard text.selectedRanges.count == 1, NSMaxRange(r) <= expectedText.utf16.count else { halt("Ambiguous selection.") }
            if r != last && !systemChange { changes += 1 }
            last = r
            let matched = r == desired && text.string == document
                && (desired.length == 0 || (text.string as NSString).substring(with:r) == phrase)
            record(tag, ["offset":r.location, "length":r.length, "matches":matched,
                         "changes":changes, "intact":text.string.utf8.elementsEqual(document.utf8),
                         "drifted":drifted, "mouseUnchanged":NSEvent.mouseLocation == mouse])
        }
        var pinnedVisible: CGRect?
        Timer.scheduledTimer(withTimeInterval: 0.025, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard safe(), text.isSelectable, text.isEditable != readOnly,
                      window.frame == bounds, window.screen?.frame == display,
                      window.attachedSheet == nil, app.modalWindow == nil else { halt("Window or input changed.") }
                guard app.isActive, window.isKeyWindow, window.firstResponder === text,
                      window.isVisible, window.occlusionState.contains(.visible) else {
                    guard !becameActive else { halt("Lost focus.") }
                    return
                }
                becameActive = true
                guard let live = window.screen?.visibleFrame, live.contains(bounds) else { halt("Layout lost the window.") }
                guard pinnedVisible == nil || pinnedVisible == live else { halt("Usable screen area changed.") }
                pinnedVisible = live
                guard clock() >= settle else { return }
                guard text.string.utf8.elementsEqual(expectedText.utf8) else { halt("Unexpected text change.") }
                if !published {
                    let points = variant == "caret" ? [point(caret, trailing:false)]
                        : [point(selection.location, trailing:false),point(NSMaxRange(selection)-1, trailing:true)]
                    guard text.selectedRange() == initial, window.windowNumber > 0 else { halt("Initial state.") }
                    published = true
                    record("ready", ["pid":getpid(), "window":window.windowNumber, "case":variant, "points":reversed ? Array(points.reversed()) : points,
                                     "width":Int(bounds.width), "height":Int(bounds.height), "offset":desired.location,
                                     "length":desired.length, "readOnly":readOnly])
                    _ = NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification, object:text, queue:nil) { _ in
                        MainActor.assumeIsolated { measure(systemChange ? "fixture" : "selection") }
                    }
                    hasObserver = true
                    return
                }
                if !drifted, (variant == "drift" || variant == "document"),
                   let trace = try? String(contentsOf:folder.appendingPathComponent("events.jsonl"),encoding:.utf8),
                   let row = trace.split(separator:"\n").compactMap({ try? JSONSerialization.jsonObject(with:Data($0.utf8)) as? Item })
                        .first(where:{$0["event"] as? String == "review_required"}),
                   let stamp = row["uptime_ms"] as? Double, clock() - stamp >= 550 {
                    guard text.selectedRange() == initial else { halt("Early selection.") }
                    systemChange = true
                    drifted = true
                    if variant == "drift" {
                        text.setSelectedRange(NSRange(location:2, length:0))
                    } else {
                        expectedText = document.replacingOccurrences(of:"Planning", with:"Training")
                        text.string = expectedText
                        text.setSelectedRange(initial)
                    }
                    measure("injected")
                    systemChange = false
                }
                if text.selectedRange() != last { measure("poll") }
                if FileManager.default.fileExists(atPath:folder.appendingPathComponent("finished").path) {
                    guard hasObserver, safe() else { halt("Finish state.") }
                    measure("summary")
                    exit(0)
                }
            }
        }
        app.run()
    }
}
