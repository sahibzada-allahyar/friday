#if WEB_KEYS || BOARD_RECEIVER
@preconcurrency import ApplicationServices
import AppKit
import WebKit

// Third-party website in a fresh, nonpersistent WebKit session. No game logic or injected input.
@MainActor final class Board: NSObject, WKNavigationDelegate {
    static let url=URL(string:"https://play2048.co/")!
    static func clock() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
    let window=NSWindow(contentRect: NSRect(x:0,y:0,width:780,height:720),
                        styleMask:[.titled,.closable],backing:.buffered,defer:false)
    let page: WKWebView
    var keys = [(UInt16, Double)]()
    private(set) var delivered = 0
    var control: ((NSEvent, Double) -> Bool)?
    var listener: Any?
    var observations=[NSObjectProtocol]()
    var lostFocus=false
    private var closed = false
    private var strictTracking = false
    func trackFocus(strict: Bool = false) {
        strictTracking = strict
        for (name, object) in [(NSWindow.didResignKeyNotification,window as AnyObject),
                               (NSApplication.didResignActiveNotification,NSApp as AnyObject)] {
            observations.append(NotificationCenter.default.addObserver(forName:name,object:object,queue:.main) {
                [weak self] _ in MainActor.assumeIsolated { self?.lostFocus=true }
            })
        }
    }
    override init() {
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        page=WKWebView(frame:.zero, configuration:config)
        super.init()
        window.title="Takeoff · Direction check"
        window.isReleasedWhenClosed=false
        page.navigationDelegate=self
        window.contentView=page
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        window.makeFirstResponder(page)
        listener=NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            let arrived = Self.clock()
            if let self {
                if self.strictTracking && (event.window !== self.window || !self.receivingKeyboard) {
                    self.lostFocus = true
                    self.delivered += 1
                    return event
                }
                guard event.window === self.window else { return event }
                if self.control?(event, arrived) == true { return nil }
                self.delivered += 1
                if (123...126).contains(event.keyCode) { self.keys.append((event.keyCode, arrived)) }
            }
            return event
        }
        page.pageZoom=0.82
        page.load(URLRequest(url:Self.url, timeoutInterval:14))
    }
    func webView(_ view:WKWebView, decidePolicyFor action:WKNavigationAction,
                 decisionHandler:@escaping(WKNavigationActionPolicy)->Void) {
        decisionHandler(action.targetFrame?.isMainFrame==true && action.request.url == Self.url ? .allow:.cancel)
    }
    func webView(_ view: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        clearDocument()
    }
    func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) {
        guard view === page, page.url == Self.url else { clearDocument(); return }
        window.representedURL = Self.url
        window.setAccessibilityDocument(Self.url.absoluteString)
    }
    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        clearDocument()
    }
    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        clearDocument()
    }
    func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
        clearDocument()
    }
    private func clearDocument() {
        if !observations.isEmpty { lostFocus = true }
        window.representedURL = nil
        window.setAccessibilityDocument(nil)
    }
    var inScope: Bool {
        !lostFocus && window.isKeyWindow && window.isVisible && NSApp.isActive && page.url == Self.url &&
          window.representedURL == Self.url && window.accessibilityDocument() == Self.url.absoluteString &&
          NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid()
    }
    var receivingKeyboard: Bool {
        guard inScope, let view = window.firstResponder as? NSView else { return false }
        return view === page || view.isDescendant(of: page)
    }
    func close() {
        guard !closed else { return }
        closed = true
        control = nil
        for token in observations { NotificationCenter.default.removeObserver(token) }
        if let listener { NSEvent.removeMonitor(listener) }
        page.stopLoading()
        window.close()
    }
    // Observe only the rendered game canvas in our own WebKit view.
    struct Sample {
        let pixels:[UInt8]
        let rect:CGRect
        func delta(_ after:Sample) -> Int {
            zip(pixels,after.pixels).filter { abs(Int($0)-Int($1))>18 }.count
        }
    }
    func canvas(unobscured: Bool = false) async -> CGRect? {
        guard inScope else {return nil}
        let read = """
        (() => {
          if (document.activeElement?.matches('input,textarea,select') || document.activeElement?.isContentEditable ||
              document.querySelector('[role=dialog],dialog[open]')) return [];
          const list=document.querySelectorAll('canvas');
          if (list.length !== 1) return [];
          const el=list[0], r=el.getBoundingClientRect();
          if (r.width<220 || r.height<220 || r.top<0 || r.bottom>innerHeight || r.right>innerWidth ||
              r.left<0 || document.elementFromPoint(r.x+r.width/2,r.y+r.height/2)!==el) return [];
          if (\(unobscured) && [[.04,.04],[.96,.04],[.04,.96],[.96,.96]].some(([x,y]) =>
              document.elementFromPoint(r.x+r.width*x,r.y+r.height*y)!==el)) return [];
          return [r.x/innerWidth,r.y/innerHeight,r.width/innerWidth,r.height/innerHeight]
        })()
        """
        guard let points=try? await page.evaluateJavaScript(read) as? [Double], points.count==4,
              points.allSatisfy({ $0.isFinite && (0...1).contains($0) }), inScope else {return nil}
        let w=page.bounds.width,h=page.bounds.height
        let rect=CGRect(x:points[0]*w,y:points[1]*h,width:points[2]*w,height:points[3]*h).integral
        return !rect.isEmpty && page.bounds.contains(rect) ? rect : nil
    }
    func snapshot(_ rect: CGRect, width: Int) async -> CGImage? {
        guard inScope, !rect.isEmpty, page.bounds.contains(rect) else { return nil }
        let config=WKSnapshotConfiguration()
        config.rect=rect
        config.snapshotWidth=NSNumber(value: width)
        config.afterScreenUpdates=true
        guard let image=try? await page.takeSnapshot(configuration:config),
              inScope, page.bounds.contains(rect),
              let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil) else { return nil }
        return cg
    }
    func reading() async -> Sample? {
        guard let rect = await canvas(), let cg = await snapshot(rect, width: 256) else { return nil }
        let n=96
        var pixels=[UInt8](repeating:0,count:n*n)
        pixels.withUnsafeMutableBytes { buffer in
            guard let ctx=CGContext(data:buffer.baseAddress,width:n,height:n,bitsPerComponent:8,bytesPerRow:n,
                       space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue) else { return }
            // Compare the middle 74% only. Exclude controls and the animated tutorial banner.
            let inset=Double(n)*0.13/0.74
            ctx.draw(cg,in:CGRect(x:-inset,y:-inset,width:Double(n)+2*inset,height:Double(n)+2*inset))
        }
        guard let lo=pixels.min(), let hi=pixels.max(), Int(hi)-Int(lo)>55 else {return nil}
        return Sample(pixels:pixels,rect:rect)
    }
}

#if WEB_KEYS
extension FirstRun {
    func arrows() async throws {
        let board=Board()
        defer {
            out["receiver_lost_focus"]=board.lostFocus
            board.close()
        }
        let began=now()
        while now()-began<9500 {
            if await board.reading() != nil {break}
            await pause(150)
        }
        try require(board.page.url==Board.url,"trusted_origin")
        try require(board.inScope,"foreground_receiver")
        try require(await board.reading() != nil,"visible_canvas")
        board.trackFocus()
        await pause(450)
        var deltas=[Int]()
        for _ in 0..<16 {
            guard let one=await board.reading() else { throw Halt("first_read") }
            await pause(340)
            guard let two=await board.reading() else {throw Halt("second_read")}
            deltas.append(one.delta(two))
            if deltas.suffix(3).count==3 && deltas.suffix(3).allSatisfy({$0<10}) {break}
        }
        out["initial_delta"]=deltas
        guard deltas.suffix(3).allSatisfy({$0<10}) else {throw Halt("unstable_baseline")}
        var results=[[String:Any]]()
        let names:[String:UInt16]=["left":123,"right":124,"down":125,"up":126]
        for direction in ["left","up","right","down","left","up","left","down","right","up","left","down"] {
            guard let start=await board.reading(), board.keys.count==results.count,
                  results.isEmpty || ready() else { throw Halt("board_not_settled") }
            let index=results.count
            // Takeoff immediately queries the web view’s focus over AX. Let this
            // process answer that query while Return is in flight.
            let field=try await prepareConfirm(direction) { board.inScope && board.keys.count==index }
            let sent=now()
            let send=Task { @MainActor in
                guard board.inScope, board.keys.count==index else { return false }
                return await withCheckedContinuation { continuation in
                    DispatchQueue.global(qos:.userInitiated).async {
                        let result=AXUIElementPerformAction(field,kAXConfirmAction as CFString)
                        continuation.resume(returning: result == .success)
                    }
                }
            }
            var firstMove:Int?
            while now()-sent < 1100 {
                guard board.inScope else { throw Halt("board_focus_changed") }
                if board.keys.count==index+1, let state=await board.reading(),
                   state.rect==start.rect, start.delta(state)>65 {
                    firstMove=Int(now()-sent)
                    break
                }
                await pause(12)
            }
            guard await send.value else { throw Halt("bar_confirm") }
            await pause(450)
            guard let final=await board.reading(), board.keys.count==index+1,
                  let key=board.keys.last, key.0==names[direction], ready() else {
                out["key_count"]=board.keys.count
                out["result"]=category()
                throw Halt("key_or_receiver_mismatch")
            }
            results.append(["direction":direction,"key_ms":Int(key.1-sent),"first_change_ms":firstMove ?? -1,
                            "changed":final.rect==start.rect && start.delta(final)>65,"pixels":start.delta(final)])
            out["observations"]=results
        }
        let changes=results.filter{ $0["changed"] as? Bool==true }.count
        out["board_changes"]=changes
        // A legal key can leave a board unchanged. Report both outcomes.
        try require(changes>0 && !board.lostFocus,"board_responded")
    }
}
#endif
#endif
