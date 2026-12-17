// Standalone, opt-in WKWebView receiver for the local scenario runner.
// No injected input, network requests, photos, microphone, persistent store or native JS bridge.
import AppKit
import WebKit

typealias Row = [String: Any]
let layout = ProcessInfo.processInfo.environment["TAKEOFF_TRAIL_LAYOUT"] ?? ""
let startCell = layout == "871" ? 8 : layout == "1934" ? 34 : 17
let mapData =
  layout == "871"
  ? "let x=1,y=1,visits=new Set(),seeds=new Set([6,7,17,18,21,23,24,29,36]),historyRows=[];"
  : layout == "1934"
    ? "let x=6,y=4,visits=new Set(),seeds=new Set([2,8,16,17,23,26,36,41,45]),historyRows=[];"
    : "let x=3,y=2,visits=new Set(),seeds=new Set([1,5,9,21,26,31,35,38,46]),historyRows=[];"
let page = """
  <!doctype html><html lang=en><head><meta charset=utf-8>
  <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'nonce-trail'; style-src 'unsafe-inline'; frame-src 'none'; base-uri 'none'; connect-src 'none'; form-action 'none'; object-src 'none'; img-src 'none'; media-src 'none'; worker-src 'none'; font-src 'none'">
  <title>Orchid trail</title>
  <style>
  * {box-sizing:border-box}
  html,body{margin:0;background:#ecf4f2;color:#143838;font:15px system-ui;overflow:hidden;user-select:none;-webkit-user-select:none}
  header{height:88px;width:420px;margin:auto;padding-top:10px}
  h1{font-size:23px;margin:0 0 4px}
  #map{position:absolute;left:40px;top:88px;width:420px;height:420px;display:grid;grid-template-columns:repeat(7,60px);outline:none}
  i{display:block;width:60px;height:60px;border:3px solid #ecf4f2;background:#fff;border-radius:9px}
  i.bloom{background:#eca445}
  i.path{background:#8fdaba}
  i.here{background:#cb23cf;border-radius:26px}
  footer{position:absolute;left:40px;top:517px;font-weight:600}
  </style></head><body><header><h1>Orchid trail</h1>Use the arrow keys to collect gold seeds. Edges wrap.</header>
  <div id="map" role="application" aria-label="Orchid trail grid" tabindex="0" autofocus></div>
  <footer id="meter"></footer>
  <script nonce="trail">
  'use strict';
  const pad=document.getElementById('map'), meter=document.getElementById('meter');
  const keys=['ArrowLeft','ArrowRight','ArrowDown','ArrowUp'];
  \(mapData)
  for(let i=0;i<49;i++){let e=document.createElement('i');pad.appendChild(e)}
  function show(){
   const cell=y*7+x;visits.add(cell);seeds.delete(cell);
   for(let [i,el] of Array.from(pad.children).entries())
    el.className=i===cell?'here':seeds.has(i)?'bloom':visits.has(i)?'path':'';
   meter.textContent=seeds.size?seeds.size+' seeds remaining':'Garden complete';
  }
  show();
  document.addEventListener('keydown',e=>{
   const k=keys.indexOf(e.key);
   if(k<0 || !e.isTrusted || e.repeat || e.altKey || e.metaKey || e.ctrlKey || e.shiftKey || document.activeElement!==pad) {
       historyRows.push({invalid:true});return;
   }
   e.preventDefault();
   x=(x+7+[-1,1,0,0][k])%7;y=(y+7+[0,0,1,-1][k])%7;
   show();historyRows.push({code:123+k,x,y,ms:performance.now(),trusted:e.isTrusted});
  });
  function receipt() {return {loaded:document.readyState==='complete',focused:document.activeElement===pad,
     x,y,rows:historyRows,remaining:seeds.size};}
  </script></body></html>
  """

@MainActor final class Trail: NSObject, WKNavigationDelegate, NSWindowDelegate {
  let web: WKWebView
  let holder: NSWindow
  let log: FileHandle
  let parent = getppid()
  let duration: Double
  let cursor = NSEvent.mouseLocation
  let born = ProcessInfo.processInfo.systemUptime
  var stamp: Double { ProcessInfo.processInfo.systemUptime }
  var activeSince: Double?
  var watcher: NSRunningApplication?
  var origin = NSRect.zero
  var tick: Timer?
  var monitor: Any?
  var booted = false, armed = false, done = false, closing = false, received = 0
  var inFlight = false
  var lastCell: Int?
  var snapshotCount = 0
  var pending: [UInt16] = []
  var topFirst: Bool?
  var responder: Bool {
    guard let v = holder.firstResponder as? NSView else { return false }
    return v === web || v.isDescendant(of: web)
  }
  init(_ file: FileHandle, _ duration: Double) {
    self.log = file
    self.duration = duration
    let cfg = WKWebViewConfiguration()
    cfg.websiteDataStore = .nonPersistent()
    cfg.preferences.javaScriptCanOpenWindowsAutomatically = false
    cfg.mediaTypesRequiringUserActionForPlayback = .all
    let rect = CGRect(x: 0, y: 0, width: 500, height: 550)
    web = WKWebView(frame: rect, configuration: cfg)
    holder = NSWindow(
      contentRect: rect, styleMask: [.titled, .closable], backing: .buffered, defer: false)
    super.init()
    holder.contentView = web
    holder.title = "Takeoff Notebook"
    holder.isMovable = false
    holder.isReleasedWhenClosed = false
    holder.isRestorable = false
    holder.delegate = self
    web.navigationDelegate = self
    web.allowsBackForwardNavigationGestures = false
  }
  func emit(_ type: String, _ data: Row = [:]) {
    var a = data
    a["event"] = type
    a["uptime_s"] = stamp
    var d = try! JSONSerialization.data(withJSONObject: a, options: .sortedKeys)
    d.append(10)
    log.write(d)
    if type == "ready" { FileHandle.standardOutput.write(d) }
  }
  func fail(_ phase: String) -> Never {
    emit("blocked", ["phase": phase])
    exit(18)
  }
  func start() {
    guard let main = NSScreen.screens.first else { fail("screen") }
    holder.setFrameTopLeftPoint(
      CGPoint(x: main.visibleFrame.minX + 42, y: main.visibleFrame.maxY - 118))
    guard main.visibleFrame.contains(holder.frame) else { fail("fit") }
    monitor = NSEvent.addLocalMonitorForEvents(matching: [
      .keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp,
      .rightMouseUp, .rightMouseDown, .scrollWheel, .leftMouseDragged, .otherMouseDown,
      .otherMouseUp,
    ]) { [weak self] event in
      guard let self else { exit(20) }
      self.inspect(event)
      return event
    }
    holder.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    origin = holder.frame
    web.loadHTMLString(page, baseURL: nil)
    let watch = Timer(timeInterval: 0.011, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.poll() }
    }
    RunLoop.main.add(watch, forMode: .common)
    tick = watch
  }
  func safe() -> Bool {
    guard parent == getppid(), holder.frame == origin,
      holder.contentView === web, holder.isKeyWindow, holder.isMainWindow, holder.isVisible,
      holder.attachedSheet == nil, !holder.isSheet, !holder.isMiniaturized,
      NSApp.modalWindow == nil, NSApp.isActive, !holder.isAccessibilityModal(),
      NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid(),
      NSEvent.mouseLocation == cursor, web.url?.absoluteString == "about:blank", responder,
      let v = web.hitTest(CGPoint(x: 250, y: 250))
    else { return false }
    let extra = NSApp.windows.filter { $0 !== holder && $0.isVisible }
    guard extra.count <= 1 else { return false }
    if let child = extra.first {
      guard child.parent === holder, !child.isKeyWindow, !child.isMainWindow,
        !child.isSheet, !child.isAccessibilityModal(), child.attachedSheet == nil,
        child.frame.size == NSSize(width: 66, height: 20), child.styleMask.rawValue == 32768,
        child.frame.minX == holder.frame.minX + 6, child.frame.maxY == holder.frame.maxY - 6
      else { return false }
    }
    return v === web || v.isDescendant(of: web)
  }
  func ownerVerified() -> Bool {
    guard let url = CommandLine.arguments.last, let watcher, !watcher.isTerminated else {
      return false
    }
    let proof = URL(fileURLWithPath: url).deletingLastPathComponent().appendingPathComponent(
      "trail-owner")
    return (try? String(contentsOf: proof, encoding: .utf8))
      == "\(getpid())/\(holder.windowNumber)/\(watcher.processIdentifier)"
  }
  func inspect(_ event: NSEvent) {
    guard armed, !closing, !done, event.window === holder, safe(), ownerVerified(),
      event.cgEvent?.getIntegerValueField(.eventSourceUserData) == 0x54_414b_454f_4646,
      [.keyDown, .keyUp].contains(event.type), (123...126).contains(event.keyCode),
      !event.isARepeat,
      event.modifierFlags.intersection([.option, .control, .shift, .command]).isEmpty
    else { fail("provenance") }
    if event.type == .keyDown {
      received += 1
      guard received <= 20, pending.isEmpty else { fail("order") }
      pending.append(event.keyCode)
      emit("keydown", ["code": event.keyCode, "native_s": event.timestamp])
    } else {
      guard pending.first == event.keyCode else { fail("unexpected_up") }
      pending.removeFirst()
      emit("keyup", ["code": event.keyCode])
    }
  }
  func webView(
    _ view: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard view === web, action.request.url?.absoluteString == "about:blank",
      action.targetFrame?.isMainFrame == true,
      !booted
    else {
      decisionHandler(.cancel)
      fail("navigation")
    }
    booted = true
    decisionHandler(.allow)
  }
  func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
    guard view === web, view.url?.absoluteString == "about:blank", holder.makeFirstResponder(web)
    else { fail("load") }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
      guard let self else { return }
      self.read { proof in
        guard proof["loaded"] as? Bool == true, proof["focused"] as? Bool == true, self.safe()
        else {
          self.emit(
            "startup",
            [
              "web_focus": proof["focused"] as? Bool ?? false, "responder": self.responder,
              "host": self.holder.isKeyWindow, "cursor": NSEvent.mouseLocation == self.cursor,
            ])
          self.fail("startup")
        }
        self.capture()
      }
    }
  }
  func read(_ reply: @escaping (Row) -> Void) {
    web.evaluateJavaScript("receipt()") { raw, error in
      guard let result = raw as? Row, error == nil else { self.fail("evidence") }
      reply(result)
    }
  }
  func capture() {
    guard !inFlight, !closing else { return }
    inFlight = true
    let cfg = WKSnapshotConfiguration()
    cfg.rect = CGRect(x: 40, y: 88, width: 420, height: 420)
    cfg.snapshotWidth = 84
    cfg.afterScreenUpdates = true
    let request = stamp
    web.takeSnapshot(with: cfg) { [weak self] image, err in
      guard let self else { return }
      self.inFlight = false
      guard err == nil, let image,
        let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
      else { self.fail("pixels") }
      let bmp = NSBitmapImageRep(cgImage: cg)
      var cells = [Int]()
      for y in 0..<7 {
        for x in 0..<7 {
          if let col = bmp.colorAt(
            x: (2 * x + 1) * bmp.pixelsWide / 14, y: (2 * y + 1) * bmp.pixelsHigh / 14)?
            .usingColorSpace(.sRGB),
            col.redComponent > 0.62, col.blueComponent > 0.66, col.greenComponent < 0.35
          {
            cells.append(7 * y + x)
          }
        }
      }
      guard cells.count == 1, let raw = cells.first else { self.fail("ambiguous_render") }
      self.snapshotCount += 1
      if self.topFirst == nil {
        guard raw == startCell || raw == (6 - startCell / 7) * 7 + startCell % 7 else {
          self.fail("initial_cell")
        }
        self.topFirst = (raw == startCell)
      }
      let cell = self.topFirst == true ? raw : 7 * (6 - raw / 7) + raw % 7
      if cell != self.lastCell {
        self.emit("pixel", ["cell": cell, "earliest_s": request])
        self.lastCell = cell
      }
      if !self.armed {
        guard self.safe(), let main = NSScreen.screens.first else { self.fail("unsafe_start") }
        self.armed = true
        self.activeSince = self.stamp
        let p = self.holder.convertPoint(
          toScreen: self.web.convert(CGPoint(x: 250, y: 298), to: nil))
        self.emit(
          "ready",
          [
            "layout": layout, "window_id": self.holder.windowNumber, "pid": getpid(),
            "center_x": p.x,
            "center_y": main.frame.maxY - p.y, "width": self.holder.frame.width,
            "height": self.holder.frame.height,
          ])
      }
    }
  }
  func poll() {
    guard !closing else { return }
    guard getppid() == parent, stamp - born < duration + 9, consoleIdle() else {
      fail("deadline_or_user_activity")
    }
    guard armed else { return }
    guard safe() else { fail("scope") }
    guard let started = activeSince else { fail("clock") }
    do {
      let apps = NSRunningApplication.runningApplications(
        withBundleIdentifier: "org.takeoff.desktop.tests")
      if apps.count > 1 { fail("extra_app") }
      if let other = apps.first {
        guard let expected = ProcessInfo.processInfo.environment["TAKEOFF_TRAIL_TEST_APP"],
          other.executableURL?.resolvingSymlinksInPath().path == expected,
          watcher == nil || watcher == other
        else { fail("other_build") }
        watcher = other
      }
    }
    if stamp - started >= duration {
      guard watcher != nil else { fail("no_test_app") }
      finish()
      return
    }
    capture()
  }
  func finish() {
    guard !closing else { return }
    guard safe(), pending.isEmpty else { fail("end_guard") }
    closing = true
    read { result in
      guard result["loaded"] as? Bool == true, result["focused"] as? Bool == true, self.safe()
      else { self.fail("final") }
      self.done = true
      self.emit(
        "summary",
        [
          "web": result, "snapshots": self.snapshotCount,
          "stationary": self.cursor == NSEvent.mouseLocation, "key": self.holder.isKeyWindow,
        ])
      self.log.synchronizeFile()
      exit(0)
    }
  }
  func windowShouldClose(_ sender: NSWindow) -> Bool { fail("unexpected_close") }
  func windowDidResignKey(_ notification: Notification) { if !done { fail("focus") } }
}

func consoleIdle() -> Bool {
  guard let d = CGSessionCopyCurrentDictionary() as? [String: Any],
    d["kCGSSessionOnConsoleKey"] as? Bool == true, d["kCGSessionLoginDoneKey"] as? Bool == true,
    d["CGSSessionScreenIsLocked"] as? Bool != true,
    d["kCGSSessionUserIDKey"] as? Int == Int(getuid()),
    CGDisplayIsAsleep(CGMainDisplayID()) == 0
  else { return false }
  let kinds: [CGEventType] = [
    .keyDown, .keyUp, .flagsChanged, .mouseMoved, .leftMouseDown, .leftMouseUp,
    .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel, .leftMouseDragged,
    .rightMouseDragged,
  ]
  return kinds.allSatisfy {
    CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) > 20
  }
}

// run.py also invokes the same executable as a read-only observer. The observer
// only consults the named disposable process, never a global AX hit test.
func observe(_ args: [String], test: pid_t, receiver: pid_t, windowID: UInt32) {
  let folder = URL(fileURLWithPath: args[4]).deletingLastPathComponent()
  let identity = folder.appendingPathComponent("trail-owner")
  let expected = ProcessInfo.processInfo.environment["TAKEOFF_TRAIL_TEST_APP"]
  let fixture = URL(fileURLWithPath: args[0]).resolvingSymlinksInPath().path
  guard test > 1, receiver > 1, windowID > 0, test != receiver, receiver != getpid(),
    args[4] == folder.appendingPathComponent("events.jsonl").path,
    !FileManager.default.fileExists(atPath: identity.path)
  else { exit(70) }
  func ax(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, key as CFString, &v) == .success ? v : nil
  }
  func owned(_ e: AXUIElement) -> Bool {
    var pid: pid_t = 0
    return AXUIElementGetPid(e, &pid) == .success && pid == receiver
  }
  func element(_ e: AXUIElement, _ key: String) -> AXUIElement? {
    guard let a = ax(e, key), CFGetTypeID(a) == AXUIElementGetTypeID() else { return nil }
    return (a as! AXUIElement)
  }
  let begin = ProcessInfo.processInfo.systemUptime
  let source = AXUIElementCreateApplication(receiver)
  AXUIElementSetMessagingTimeout(source, 0.12)
  var first: AXUIElement?
  var field: AXUIElement?
  var checked = 0
  while ProcessInfo.processInfo.systemUptime - begin < 19 {
    if checked > 0, let data = try? Data(contentsOf: URL(fileURLWithPath: args[4])),
      data.split(separator: 10).suffix(4).contains(where: { line in
        let row = try? JSONSerialization.jsonObject(with: Data(line)) as? Row
        return row?["event"] as? String == "scenario_end"
      })
    {
      print("{\"owner_verified\":true,\"checks\":\(checked)}")
      return
    }
    guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess(), CGPreflightPostEventAccess(),
      consoleIdle(),
      let host = NSRunningApplication(processIdentifier: receiver), !host.isTerminated,
      host.executableURL?.resolvingSymlinksInPath().path == fixture,
      NSWorkspace.shared.frontmostApplication?.processIdentifier == receiver,
      let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowID) as? [Row],
      windows.count == 1, let row = windows.first,
      row[kCGWindowOwnerPID as String] as? Int32 == receiver,
      row[kCGWindowNumber as String] as? UInt32 == windowID,
      row[kCGWindowIsOnscreen as String] as? Bool == true,
      row[kCGWindowName as String] as? String == "Takeoff Notebook",
      let focused = element(source, kAXFocusedWindowAttribute), owned(focused),
      first == nil || CFEqual(first!, focused),
      ax(focused, kAXTitleAttribute) as? String == "Takeoff Notebook",
      ax(focused, kAXMainAttribute) as? Bool == true,
      ax(focused, kAXModalAttribute) as? Bool == false,
      ax(focused, kAXMinimizedAttribute) as? Bool == false,
      let children = ax(focused, kAXChildrenAttribute) as? [AXUIElement],
      !children.contains(where: {
        !owned($0) || ax($0, kAXRoleAttribute) as? String == kAXSheetRole
      })
    else { exit(71) }
    first = focused
    // WebKit initializes its AX tree after the first query. No key is
    // accepted in the receiver until the field has been verified.
    if ProcessInfo.processInfo.systemUptime - begin < 0.25 {
      usleep(36000)
      continue
    }
    guard let app = NSRunningApplication(processIdentifier: test) else {
      guard checked == 0, kill(test, 0) == 0, ProcessInfo.processInfo.systemUptime - begin < 1.4
      else { exit(72) }
      usleep(20000)
      continue
    }
    guard !app.isTerminated, app.bundleIdentifier == "org.takeoff.desktop.tests" else { exit(75) }
    guard app.executableURL?.resolvingSymlinksInPath().path == expected else { exit(76) }
    guard let current = element(source, kAXFocusedUIElementAttribute), owned(current) else {
      exit(77)
    }
    guard field == nil || CFEqual(field!, current) else { exit(78) }
    guard ax(current, kAXRoleAttribute) as? String == kAXGroupRole else { exit(79) }
    guard let parent = element(current, kAXWindowAttribute), CFEqual(parent, focused) else {
      exit(80)
    }
    field = current
    if checked == 0 {
      let receipt = Data("\(receiver)/\(windowID)/\(test)".utf8)
      guard (try? receipt.write(to: identity, options: .atomic)) != nil else { exit(73) }
    }
    checked += 1
    usleep(50000)
  }
  exit(74)
}

MainActor.assumeIsolated {
  let args = CommandLine.arguments
  guard args.count == 5, ["0", "871", "1934"].contains(layout),
    ProcessInfo.processInfo.environment["TAKEOFF_TRAIL_SUPERVISED"] == "1", consoleIdle(),
    AXIsProcessTrusted(), CGPreflightScreenCaptureAccess(), CGPreflightPostEventAccess(),
    ProcessInfo.processInfo.environment["TAKEOFF_TRAIL_TEST_APP"] != nil
  else { exit(10) }
  if let test = Int32(args[1]), let host = Int32(args[2]), let id = UInt32(args[3]) {
    observe(args, test: test, receiver: host, windowID: id)
    exit(0)
  }
  guard
    NSRunningApplication.runningApplications(withBundleIdentifier: "org.takeoff.desktop.tests")
      .isEmpty,
    args[1] == "--duration", args[3] == "--log", let t = Double(args[2]), (3...19).contains(t),
    URL(fileURLWithPath: args[4]).lastPathComponent == "truth.jsonl",
    !FileManager.default.fileExists(atPath: args[4]),
    FileManager.default.createFile(atPath: args[4], contents: nil),
    let log = FileHandle(forWritingAtPath: args[4])
  else { exit(12) }
  let app = NSApplication.shared
  app.setActivationPolicy(.regular)
  let game = Trail(log, t)
  game.start()
  app.run()
}
