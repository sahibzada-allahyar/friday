// Standalone offline WebKit fixture. No URL requests, persistent store or native scripting interface.
import AppKit
import WebKit

let page = """
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; form-action 'none'; base-uri 'none'; connect-src 'none'">
<title>Research notebook</title>
<style>
body { background:#f4f4ef; color:#172829; margin:30px; font:16px -apple-system,system-ui; }
header { color:#3f625c; font-size:14px; letter-spacing:.08em }
h1 { font-weight:600; margin:16px 0; font-size:26px; }
form { padding:16px 24px; background:white; border-radius:10px; border:1px solid #ccdad3; }
#actions { margin-top:20px; height:48px; display:flex; justify-content:space-between }
button { border:1px solid #244f47; background:#235449; color:white; border-radius:7px;
         font:600 17px -apple-system,system-ui; width:200px; height:45px }
button:disabled { background:#e9eaea; color:#747879; border-color:#cdd1d1 }
</style>
</head>
<body>
<header>ARCHIVE &nbsp; / &nbsp; DRAFT INSPECTION</header><h1>North Garden</h1>
<form><p id="status"></p><div id="actions"></div></form>
<script>
const area=document.getElementById('actions'), banner=document.getElementById('status');
let zero=0, log=[], count={}, active;
function record(kind,more={}) {
  log.push({...more,event:kind,t_ms:performance.now()-zero});
}
function stage(name) {
  const controls=Array.from(area.querySelectorAll('button')).map(b=>{
    const r=b.getBoundingClientRect();
    return {name:b.textContent, x:r.x+r.width/2, y:r.y+r.height/2, disabled:b.disabled};
  });
  record('stage',{name,controls,status:banner.textContent});
}
function button(name,disabled=false) {
  const b=document.createElement('button');
  b.type='button'; b.textContent=name; b.disabled=disabled;
  b.addEventListener('click', e=>{
    count[name]=(count[name]||0)+1;
    record('activated',{name,trusted:e.isTrusted,x:e.clientX,y:e.clientY});
    banner.textContent='Last action '+name+' × '+count[name];
  });
  area.append(b);
  return b;
}
document.addEventListener('pointerdown', e=>record('pointer',{name:e.target.tagName==='BUTTON'?e.target.textContent:'other',trusted:e.isTrusted,x:e.clientX,y:e.clientY}),true);
document.addEventListener('submit', e=>{e.preventDefault();record('submit')});
function start(mode) {
  zero=performance.now();
  if (mode==='late' || mode==='supersede') {
    banner.textContent='Preparing your draft…';
    if (mode==='supersede') button('Keep Editing');
    setTimeout(()=>{
      banner.textContent='Preview available';
      button('Open Preview');
      stage('available');
    },3000);
  } else if(mode==='disabled') {
    banner.textContent='Read-only view. Changes are unavailable.';
    button('Apply Changes',true);
  } else if(mode==='review') {
    banner.textContent='Current selection   North Garden';
    const permit=button('Publish');
    setTimeout(()=>{
      banner.textContent='Current selection   South Garden';
      document.querySelector('h1').textContent='South Garden';
      button('Archive Copy');area.append(permit);
      stage('moved');
    },1600);
  }
  stage('initial');
}
</script>
</body></html>
"""

@MainActor final class Survey: NSObject, WKNavigationDelegate, NSWindowDelegate {
    let duration:Double, mode:String, file:FileHandle
    var now:Double { ProcessInfo.processInfo.systemUptime }
    let view:WKWebView
    var started=false, done=false, monitor:Any?
    init(seconds:Double, mode:String, file:FileHandle) {
        self.duration=seconds
        self.mode=mode
        self.file=file
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically=false
        view=WKWebView(frame:NSRect(x:0,y:0,width:650,height:340),configuration:config)
        super.init()
        view.navigationDelegate=self
    }
    func write(_ kind:String, _ extras:[String:Any], emit:Bool=false) {
        var r=extras
        r["event"]=kind
        r["uptime_s"]=now
        var data=try! JSONSerialization.data(withJSONObject:r,options:.sortedKeys)
        data.append(10)
        file.write(data)
        if emit { FileHandle.standardOutput.write(data) }
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(!started && action.request.url?.absoluteString=="about:blank" ? .allow : .cancel)
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {
        guard !started,let window=view.window else { return }
        started=true
        monitor=NSEvent.addLocalMonitorForEvents(matching:.leftMouseDown) { [weak self] e in
            if let self, e.window === self.view.window {
                let p = self.view.convert(e.locationInWindow,from:nil)
                self.write("mouse",["x":p.x,"y":p.y,"native_s":e.timestamp])
            }
            return e
        }
        let before=now
        // Mode is checked against a fixed list before launch.
        webView.evaluateJavaScript("start('\(mode)')") { [weak self] _,err in
            guard let self,err==nil else { exit(3) }
            let after=self.now
            self.write("ready",["window_title":window.title,"window_id":window.windowNumber,
                "pid":getpid(),"mode":self.mode,"duration_s":self.duration,"scale":window.backingScaleFactor,
                "js_zero_min_s":before,"js_zero_max_s":after],emit:true)
            DispatchQueue.main.asyncAfter(deadline:.now()+self.duration) { self.finish() }
        }
    }
    func launch() {
        view.loadHTMLString(page,baseURL:nil)
        DispatchQueue.main.asyncAfter(deadline:.now()+8) { [weak self] in
            if self?.started==false { exit(4) }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+duration+10) { exit(5) }
    }
    func finish() {
        guard !done else { return }
        done=true
        view.evaluateJavaScript("JSON.stringify({events:log,counts:count,status:banner.textContent})") { [weak self] payload,error in
            guard let self, let json = payload as? String,
                let report = try? JSONSerialization.jsonObject(with:Data(json.utf8)) as? [String:Any] else { exit(6) }
            self.write("summary",report,emit:true)
            self.file.synchronizeFile()
            if let m=self.monitor { NSEvent.removeMonitor(m) }
            NSApp.terminate(nil)
        }
    }
    func windowWillClose(_ notification:Notification) { exit(7) }
}

MainActor.assumeIsolated {
    let args=CommandLine.arguments
    func arg(_ key:String) -> String {
        guard let i=args.firstIndex(of:key),i+1<args.count else { exit(2) }
        return args[i+1]
    }
    let mode=arg("--text")
    guard ["late","disabled","supersede","review"].contains(mode),
          let seconds=Double(arg("--duration")), (2...60).contains(seconds) else { exit(2) }
    let fd=open(arg("--log"),O_CREAT|O_EXCL|O_WRONLY,0o600)
    guard fd>=0 else { exit(2) }
    let app=NSApplication.shared
    app.setActivationPolicy(.regular)
    let test=Survey(seconds:seconds,mode:mode,file:FileHandle(fileDescriptor:fd,closeOnDealloc:true))
    let window=NSWindow(contentRect:test.view.frame,styleMask:[.titled,.closable],backing:.buffered,defer:false)
    window.delegate=test
    window.title="Takeoff Notebook"
    window.contentView=test.view
    window.isReleasedWhenClosed=false
    let visible=NSScreen.main!.visibleFrame
    window.setFrameTopLeftPoint(NSPoint(x:visible.midX-325,y:visible.maxY-180))
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps:true)
    test.launch()
    app.run()
}
