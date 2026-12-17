// Compile with swiftc -O Benchmarks/ReviewOperator.swift -o /tmp/review-operator
// Launched only by run.py --operator, together with review-operator.json.
// Each keystroke goes to one specific local test process. No global keyboard input.
// The optional session click requires the actual Stop button under its test point.
import AppKit

typealias Item = [String:Any]
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}
guard CommandLine.arguments.count == 5,
      let app = Int32(CommandLine.arguments[1]),
      let notebook = Int32(CommandLine.arguments[2]),
      let handle = UInt32(CommandLine.arguments[3]) else { fail("Missing test process IDs or window.") }
let log = URL(fileURLWithPath: CommandLine.arguments[4])
func time() -> Double { ProcessInfo.processInfo.systemUptime * 1_000 }
let beginning = time()
var zero = 0.0
while zero == 0 && time() - beginning < 5_000 {
    if let text = try? String(contentsOf: log, encoding: .utf8) {
        for row in text.split(separator: "\n") {
            if let value = try? JSONSerialization.jsonObject(with: Data(row.utf8)) as? Item,
               value["event"] as? String == "scenario_ready", let uptime = value["uptime_ms"] as? Double {
                zero = uptime
                break
            }
        }
    }
    if zero == 0 { usleep(10_000) }
}
guard zero != 0 else { fail("Scenario never started.") }
// The process IDs exist before the first NSApplication registration. Wait for
// the scenario to log that both apps are ready before verifying their names.
guard let assistant = NSRunningApplication(processIdentifier: app),
      assistant.executableURL?.lastPathComponent == "Takeoff" else { fail("Missing assistant window owner.") }
guard let receiver = NSRunningApplication(processIdentifier: notebook),
      receiver.executableURL?.lastPathComponent == "Takeoff Notebook" else { fail("Missing test notebook owner.") }
guard CGPreflightPostEventAccess() else { fail("No permission to post keyboard input.") }
func write(_ action: String, _ text: String) {
    let data: Item = ["uptime_ms":time(), "ms":time()-zero, "action":action, "text":text]
    if let encoded = try? JSONSerialization.data(withJSONObject:data, options:[.sortedKeys]) {
        FileHandle.standardOutput.write(encoded + Data([10]))
    }
}
func targets() -> (notebook: CGRect, panel: CGPoint, panelID: UInt32) {
    guard !assistant.isTerminated && !receiver.isTerminated,
          let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [Item]
          else { fail("Lost process or screen access.") }
    guard let board = windows.first(where: { $0[kCGWindowNumber as String] as? UInt32 == handle }),
          board[kCGWindowOwnerPID as String] as? Int32 == notebook,
          board[kCGWindowName as String] as? String == "Takeoff Notebook",
          let bounds = board[kCGWindowBounds as String] as? [String:CGFloat],
          let x = bounds["X"], let y = bounds["Y"], let w = bounds["Width"], let h = bounds["Height"],
          let panel = windows.first(where: {
              guard $0[kCGWindowOwnerPID as String] as? Int32 == app,
                    let r = $0[kCGWindowBounds as String] as? [String:CGFloat] else { return false }
              return r["Width"] == 392 && r["Height"] == 72
          }), let panelID = panel[kCGWindowNumber as String] as? UInt32,
          let rect = panel[kCGWindowBounds as String] as? [String:CGFloat],
          let top = rect["Y"], let left = rect["X"] else {
              for w in windows where [app,notebook].contains((w[kCGWindowOwnerPID as String] as? Int32) ?? -1) {
                  write("window", "\(w[kCGWindowNumber as String] ?? 0) \(w[kCGWindowName as String] ?? "") \(w[kCGWindowBounds as String] ?? "")")
              }
              fail("Stopped because the test window or panel is no longer present.")
          }
    return (CGRect(x:x,y:y,width:w,height:h), CGPoint(x:left,y:top), panelID)
}
func at(_ ms: Double) {
    let remaining = zero + ms - time()
    if remaining > 0 { Thread.sleep(forTimeInterval:remaining / 1_000) }
    guard time() - zero - ms < 200 else { fail("Missed the input window (expected \(ms) ms, measured \(time() - zero) ms).") }
}
let source = CGEventSource(stateID:.privateState)
source?.localEventsSuppressionInterval = 0
func press(_ pid: pid_t, _ key: CGKeyCode, _ text: String?) {
    _ = targets()
    for down in [true,false] {
        guard let event = CGEvent(keyboardEventSource:source,virtualKey:key,keyDown:down) else { fail("Key event error.") }
        event.flags = []
        if let text {
            let data = Array(text.utf16)
            event.keyboardSetUnicodeString(stringLength:data.count,unicodeString:data)
        }
        event.postToPid(pid)
    }
    write(pid == app ? "panel_key" : "notebook_key", text ?? (key == 53 ? "Escape" : "Return"))
}
func enter(_ prompt: String, at start: Double) {
    for (i, c) in prompt.enumerated() {
        at(start + Double(i) * 52)
        press(app,0,String(c))
    }
    at(start + Double(prompt.count) * 52 + 65)
    press(app,36,nil)
}
write("ready","")
at(320)
_ = targets()
enter("type revised", at:1_000)
enter("type next", at:2_900)
at(4_650)
press(notebook,0,"!")
at(6_220)
let bounds = targets().notebook
let p = CGPoint(x:bounds.minX + bounds.width * 0.4,y:bounds.minY + bounds.height * 0.44)
guard let motion = CGEvent(mouseEventSource:source,mouseType:.mouseMoved,mouseCursorPosition:p,mouseButton:.left) else {
    fail("Pointer event error.")
}
motion.flags = []
motion.postToPid(notebook)
write("notebook_move", "inside editor")
at(8_040)
press(notebook,53,nil)
at(8_240)
press(notebook,53,nil)
let scenario = log.deletingLastPathComponent().appendingPathComponent("scenario.json")
if let data = try? Data(contentsOf: scenario),
   let plan = try? JSONSerialization.jsonObject(with: data) as? Item,
   plan["panelStops"] as? Bool == true {
    at(11_960)
    press(app,53,nil)
    at(12_720)
    press(app,53,nil)
    at(14_800)
    let target = targets()
    // Center of the visible Stop button in Bar.swift. Send only to the new app.
    let p = CGPoint(x:target.panel.x+336, y:target.panel.y+25)
    let useSessionClick = plan["panelSessionClick"] as? Bool == true
    func validateButton() {
        let current = targets()
        guard current.panelID == target.panelID, current.panel == target.panel else { fail("Panel moved.") }
        let system = AXUIElementCreateSystemWide()
        var button: AXUIElement?
        var owner: pid_t = -1
        var role: CFTypeRef?
        var label: CFTypeRef?
        guard AXUIElementCopyElementAtPosition(system,Float(p.x),Float(p.y),&button) == .success,
              let button, AXUIElementGetPid(button,&owner) == .success, owner == app,
              AXUIElementCopyAttributeValue(button,kAXRoleAttribute as CFString,&role) == .success,
              role as? String == kAXButtonRole,
              AXUIElementCopyAttributeValue(button,kAXDescriptionAttribute as CFString,&label) == .success,
              (label as? String)?.hasPrefix("Stop") == true
        else { fail("No exposed Stop button at test point. No global click posted.") }
        write("verified_panel_button","Stop")
    }
    if useSessionClick { validateButton() }
    for kind in [CGEventType.leftMouseDown, CGEventType.leftMouseUp] {
        guard let event = CGEvent(mouseEventSource:source,mouseType:kind,mouseCursorPosition:p,mouseButton:.left)
        else {fail("Could not construct a button click.")}
        event.flags = []
        event.setIntegerValueField(.mouseEventClickState,value:1)
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer,value:Int64(target.panelID))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent,value:Int64(target.panelID))
        if useSessionClick {
            // Never drop the matching release after sending mouse-down.
            event.post(tap: .cgSessionEventTap)
        } else { event.postToPid(app) }
        write("panel_button",kind == .leftMouseDown ? "down":"up")
        if kind == .leftMouseDown {usleep(50_000)}
    }
}
