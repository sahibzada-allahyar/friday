// Benchmarks/run.py --operator. The test does not post input. Its samples
// contain only in-fixture pointer locations and the tested app's close control.
import AppKit

typealias Row = [String:Any]
func uptime() -> Double {ProcessInfo.processInfo.systemUptime*1000}
func failure(_ s:String)->Never {FileHandle.standardError.write(Data((s+"\n").utf8));exit(2)}
guard CommandLine.arguments.count==5, let app=Int32(CommandLine.arguments[1]),
      let notebook=Int32(CommandLine.arguments[2]),let id=UInt32(CommandLine.arguments[3]) else {failure("Require run.py")}
let events=URL(fileURLWithPath:CommandLine.arguments[4])
var start:Double?
let initTime=uptime()
while start==nil && uptime()-initTime<4500 {
    let lines=(try? String(contentsOf:events,encoding:.utf8)) ?? ""
    for line in lines.split(separator:"\n") {
        if let row=try? JSONSerialization.jsonObject(with:Data(line.utf8)) as? Row,row["event"] as? String=="scenario_ready" {
            start=row["uptime_ms"] as? Double;break
        }
    }
    if start==nil {Thread.sleep(forTimeInterval:0.03)}
}
guard let zero=start,NSRunningApplication(processIdentifier:app)?.executableURL?.lastPathComponent=="Takeoff",
      NSRunningApplication(processIdentifier:notebook)?.executableURL?.lastPathComponent=="Takeoff Notebook"
else {failure("No registered test session")}
func rect(_ row:Row)->CGRect? {
    guard let b=row[kCGWindowBounds as String] as? [String:CGFloat],
          let x=b["X"],let y=b["Y"],let w=b["Width"],let h=b["Height"] else{return nil}
    return CGRect(x:x,y:y,width:w,height:h)
}
for at in [1660,2080,2900,3190,3610,4180,4670,5410,5890] {
    let remaining=zero+Double(at)-uptime()
    if remaining>0 {Thread.sleep(forTimeInterval:remaining/1000)}
    guard let list=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [Row],
        let fixture=list.first(where:{$0[kCGWindowOwnerPID as String] as? Int32==notebook && $0[kCGWindowNumber as String] as? UInt32==id}),
        let window=rect(fixture),fixture[kCGWindowName as String] as? String=="Takeoff Notebook"
    else{failure("Missing Notebook")}
    let panels=list.filter{$0[kCGWindowOwnerPID as String] as? Int32==app}.compactMap(rect).filter{$0.width==24 && $0.height==24}
    var row:Row=["ms":uptime()-zero,"at":at,"close":panels.map{[$0.minX,$0.minY,$0.width,$0.height]}]
    if let pointer=CGEvent(source:nil)?.location,window.contains(pointer) {row["pointer"]=[pointer.x,pointer.y]}
    let data=try JSONSerialization.data(withJSONObject:row,options:.sortedKeys)
    FileHandle.standardOutput.write(data+Data([10]))
}
