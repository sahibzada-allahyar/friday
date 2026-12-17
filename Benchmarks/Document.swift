import AppKit
// Query only the disposable TextEdit file, refusing to read any other window or document.
let file=URL(fileURLWithPath:CommandLine.arguments[1]).standardizedFileURL
guard file.lastPathComponent.hasPrefix("Takeoff-"),file.pathExtension=="txt" else {exit(2)}
func ax(_ node:AXUIElement,_ key:String)->CFTypeRef? {
    var v:CFTypeRef?
    return AXUIElementCopyAttributeValue(node,key as CFString,&v) == .success ? v:nil
}
func text(_ el:AXUIElement,depth:Int=0)->String? {
    if depth>8 {return nil}
    if ax(el,kAXRoleAttribute) as? String == kAXTextAreaRole {return ax(el,kAXValueAttribute) as? String}
    for child in ax(el,kAXChildrenAttribute) as? [AXUIElement] ?? [] {
        if let s=text(child,depth:depth+1) {return s}
    }
    return nil
}
guard let app=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.TextEdit").first,app.isActive else {exit(3)}
let root=AXUIElementCreateApplication(app.processIdentifier)
guard let ref=ax(root,kAXFocusedWindowAttribute) else {exit(4)}
let win=ref as! AXUIElement
guard let doc=ax(win,kAXDocumentAttribute) as? String,
      let url=URL(string:doc),url.standardizedFileURL==file,
      let windows=CGWindowListCopyWindowInfo(.optionOnScreenOnly,kCGNullWindowID) as? [[String:Any]],
      let row=windows.first(where:{($0[kCGWindowOwnerPID as String] as? Int32)==app.processIdentifier && ($0[kCGWindowName as String] as? String)?.hasPrefix(file.deletingPathExtension().lastPathComponent)==true}),
      let id=row[kCGWindowNumber as String] as? Int,let value=text(win) else {exit(5)}
let result:[String:Any]=["pid":app.processIdentifier,"window_id":id,"text":value,"uptime_ms":ProcessInfo.processInfo.systemUptime*1000]
FileHandle.standardOutput.write(try! JSONSerialization.data(withJSONObject:result,options:[.sortedKeys])+Data([10]))
if CommandLine.arguments.contains("--close-test-document"),value==CommandLine.arguments.last,
   let button=ax(win,kAXCloseButtonAttribute) {
    // Only close this specific document. Wait until autosave wrote the expected data first.
    if (try? String(contentsOf:file,encoding:.utf8))==value {AXUIElementPerformAction(button as! AXUIElement,kAXPressAction as CFString)}
}
