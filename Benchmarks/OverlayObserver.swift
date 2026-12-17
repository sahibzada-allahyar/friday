// Independent process. No input posting. Capture only the two processes started by run.py.
// swiftc -O -parse-as-library Benchmarks/OverlayObserver.swift -o /tmp/observe-overlay
import AppKit
import ScreenCaptureKit
import CoreImage

private func nowMS() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
private func write(_ row:[String:Any]) {
    if let data = try? JSONSerialization.data(withJSONObject:row,options:.sortedKeys) {
        FileHandle.standardOutput.write(data+Data([10]))
    }
}
private func quit(_ reason:String) -> Never {
    FileHandle.standardError.write(Data((reason+"\n").utf8))
    exit(2)
}
private final class Observer:NSObject,SCStreamOutput,@unchecked Sendable {
    let root:URL
    let x0:Int, y0:Int, cx:Int
    private let ci = CIContext(options:[.cacheIntermediates:false])
    private let save = DispatchQueue(label:"offline-proof",qos:.utility)
    private var frame=0, last="", saves=0
    init(_ root:URL, _ x0:Int, _ y0:Int, _ cx:Int) {
        self.root=root;self.x0=x0;self.y0=y0;self.cx=cx
    }
    func finish() { save.sync{} }
    func stream(_ stream:SCStream,didOutputSampleBuffer sample:CMSampleBuffer,of type:SCStreamOutputType) {
        let received=nowMS()
        guard type == .screen, let pix=sample.imageBuffer,
              let a=CMSampleBufferGetSampleAttachmentsArray(sample,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]],
              let st=a.first?[.status] as? Int,st==SCFrameStatus.complete.rawValue else{return}
        let w=CVPixelBufferGetWidth(pix), h=CVPixelBufferGetHeight(pix)
        guard CVPixelBufferLockBaseAddress(pix,.readOnly)==kCVReturnSuccess else{return}
        defer {CVPixelBufferUnlockBaseAddress(pix,.readOnly)}
        guard let base=CVPixelBufferGetBaseAddress(pix) else{return}
        var white=0,green=0,black=0,teal=0,shaft=0,button=0,left=0,right=0,above=0,below=0,greenInk=0,busy=0
        var residual=0
        var glyph:UInt64=1469598103934665603
        var tx=0,ty=0,tw=0,th=0
        let stride=CVPixelBufferGetBytesPerRow(pix)
        for y in 0..<min(h,y0+335) {
            let p=base.advanced(by:y*stride).assumingMemoryBound(to:UInt8.self)
            for x in 0..<w {
                let b=Int(p[x*4]),g=Int(p[x*4+1]),r=Int(p[x*4+2])
                let mint = g>177 && b>142 && g-r>55 && g-b<73
                let leaf = g>128 && g-r>65 && g-b>68
                if y>=132 && y<y0+320 && g-r>22 && g-b>2 {residual+=1}
                if y<130 {
                    if x>cx+100 && x<cx+213 && y>82 && y<115 && mint {busy+=1}
                } else if y<y0-8 {
                    if leaf {green+=1}
                    if min(r,g,b)>169 {
                        white+=1
                        glyph = (glyph ^ UInt64(x+4096*y)) &* 1099511628211
                    }
                    if max(r,g,b)<12 {black+=1}
                } else {
                    let dx=x-x0,dy=y-y0
                    if leaf {greenInk+=1}
                    if mint {
                        if teal==0 {tx=dx;ty=dy;tw=dx;th=dy}
                        teal+=1;tx=min(tx,dx);ty=min(ty,dy);tw=max(tw,dx);th=max(th,dy)
                        if dx>148 && dy>45 {shaft+=1}
                        if dx>=24 && dx<128 && dy>=90 && dy<120 {button+=1}
                        if dx<24 && dy>78 && dy<132 {left+=1}
                        if dx>128 && dx<148 && dy>78 && dy<132 {right+=1}
                        if dy<90 && dy>72 && dx>12 && dx<140 {above+=1}
                        if dy>120 && dy<138 && dx>12 && dx<140 {below+=1}
                    }
                }
            }
        }
        frame+=1
        var row:[String:Any]=["residual":residual,"n":frame,"uptime_ms":received,"w":w,"h":h,"x0":x0,"y0":y0,"white":white,
             "green":green,"black":black,"glyph":String(glyph),"mint":teal,"outside":shaft,"inside":button,
             "edges":[left,right,above,below],"green_ink":greenInk,"bounds":[tx,ty,tw,th],"busy":busy]
        let category="\(residual>60)-\(teal>100)-\(shaft>80)-\(white>30)-\(green>200)-\(black>120)-\(white/180)-\(green/1800)"
        if category != last && saves<16 {
            saves+=1;last=category
            let filename="scoped-\(frame).png"
            row["image"]=filename
            let image = CIImage(cvPixelBuffer:pix)
            let url=root.appendingPathComponent(filename)
            save.async { [ci] in
                try? ci.writePNGRepresentation(of:image,to:url,format:.RGBA8,colorSpace:CGColorSpace(name:CGColorSpace.sRGB)!)
            }
        }
        write(row)
    }
}

@main private struct ReadOverlay {
    private static let backdrop=CGColor(red:0.11,green:0.15,blue:0.18,alpha:1)
    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let args=CommandLine.arguments
        guard args.count==5,let aid=Int32(args[1]),let pid=Int32(args[2]),let wid=UInt32(args[3]),
              CGPreflightScreenCaptureAccess() else {quit("Require scoped runner and Screen Recording permission")}
        let folder=URL(fileURLWithPath:args[4]).deletingLastPathComponent()
        let scenario=try JSONSerialization.jsonObject(with:Data(contentsOf:folder.appendingPathComponent("scenario.json"))) as! [String:Any]
        guard let duration=scenario["duration"] as? Int,duration<=21000 else{quit("Invalid duration")}
        let start=nowMS()
        // Wait for registration and window animation to settle.
        try await Task.sleep(for:.milliseconds(580))
        let source=try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
        let apps=source.applications.filter{$0.processID==pid || $0.processID==aid}
        guard apps.count==2, let app=NSRunningApplication(processIdentifier:aid),
              app.executableURL?.lastPathComponent=="Takeoff",
              NSRunningApplication(processIdentifier:pid)?.executableURL?.lastPathComponent=="Takeoff Notebook",
              let win=source.windows.first(where:{$0.windowID==wid && $0.owningApplication?.processID==pid && $0.title=="Takeoff Notebook"}),
              let screen=source.displays.first(where:{$0.displayID==CGMainDisplayID()}) else {quit("Missing exact fixture or app")}
        let frame=win.frame
        let rect=CGRect(x:frame.minX-30,y:0,width:frame.width+60,height:frame.maxY+20).intersection(CGDisplayBounds(screen.displayID))
        let config=SCStreamConfiguration()
        config.sourceRect=rect;config.width=Int(rect.width);config.height=Int(rect.height)
        config.pixelFormat=kCVPixelFormatType_32BGRA;config.minimumFrameInterval=CMTime(value:1,timescale:60)
        config.queueDepth=3;config.showsCursor=false;config.capturesAudio=false
        config.backgroundColor=backdrop
        let filter=SCContentFilter(display:screen,including:apps,exceptingWindows:[])
        let obs=Observer(folder,Int(frame.minX-rect.minX),Int(frame.minY),Int(rect.width/2))
        let cap=SCStream(filter:filter,configuration:config,delegate:nil)
        let queue=DispatchQueue(label:"scoped.pixels",qos:.userInteractive)
        try cap.addStreamOutput(obs,type:.screen,sampleHandlerQueue:queue)
        try await cap.startCapture()
        while nowMS()-start < Double(duration)+200 && !app.isTerminated {try await Task.sleep(for:.milliseconds(40))}
        try? await cap.stopCapture()
        queue.sync{};obs.finish()
    }
}
