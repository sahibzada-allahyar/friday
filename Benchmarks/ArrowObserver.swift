// Read-only third process for Benchmarks/run.py --operator. Capture only
// Takeoff Notebook's one supplied window. Persist counts, never the image.
// swiftc -O -parse-as-library Benchmarks/ArrowObserver.swift -o /tmp/arrow-observer
import AppKit
import ScreenCaptureKit

private func now() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
private func report(_ row: [String:Any]) {
    if let data = try? JSONSerialization.data(withJSONObject: row, options: .sortedKeys) {
        FileHandle.standardOutput.write(data + Data([10]))
    }
}
private func fail(_ s: String) -> Never {
    FileHandle.standardError.write(Data((s + "\n").utf8))
    exit(2)
}
private final class Observer: NSObject, SCStreamOutput, @unchecked Sendable {
    // Accessed only on a serial sample queue. The four 47.5 × 30 cells
    // occupy the last 218–28 pt horizontally and 77–47 pt vertically.
    private var last = -2
    private var frames = 0
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        let received = now()
        guard type == .screen,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo:Any]],
              let status = attachments.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              let pixels = sample.imageBuffer else { return }
        let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
        guard width > 300, height > 100, CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(pixels, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return }
        let stride = CVPixelBufferGetBytesPerRow(pixels)
        var votes = [Int](repeating: 0, count: 4)
        for i in 0..<4 {
            let x0 = width - 218 + Int(47.5 * Double(i))
            for y in height-72 ..< height-52 {
                let p = base.advanced(by: y * stride).assumingMemoryBound(to: UInt8.self)
                for x in (x0+6)..<(x0+41) {
                    let blue = Int(p[x*4]), green = Int(p[x*4+1]), red = Int(p[x*4+2])
                    if blue - max(green, red) >= 50 && blue > 140 { votes[i] += 1 }
                }
            }
        }
        frames += 1
        let winners = votes.indices.filter { votes[$0] >= 300 }
        let current = winners.count == 1 ? winners[0] : -1
        if current != last {
            report(["event":"pixels", "uptime_ms":received, "number":frames,
                    "word":current == -1 ? "none" : ["left","up","down","right"][current],
                    "indigo_pixels":votes, "width":width, "height":height])
            last = current
        }
    }
}
@main private struct ReadArrows {
    @MainActor static func main() async throws {
        // Initialize the window-server connection without activating or moving focus.
        NSApplication.shared.setActivationPolicy(.prohibited)
        guard CommandLine.arguments.count == 5, let pid = Int32(CommandLine.arguments[2]),
              let windowID = UInt32(CommandLine.arguments[3]), CGPreflightScreenCaptureAccess(),
              let app = NSRunningApplication(processIdentifier: pid),
              app.executableURL?.lastPathComponent == "Takeoff Notebook" else {
            fail("Expected the scoped Notebook runner and Screen Recording permission.")
        }
        let source = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let target = source.windows.first(where: {
            $0.windowID == windowID && $0.owningApplication?.processID == pid && $0.title == "Takeoff Notebook"
        }) else { fail("The named Notebook window is unavailable.") }
        let config = SCStreamConfiguration()
        config.width = Int(target.frame.width)
        config.height = Int(target.frame.height)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.ignoreShadowsSingleWindow = true
        config.queueDepth = 3
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.capturesAudio = false
        config.showsCursor = false
        let observer = Observer()
        let capture = SCStream(filter: SCContentFilter(desktopIndependentWindow: target),
                               configuration: config, delegate: nil)
        try capture.addStreamOutput(observer, type: .screen,
                                     sampleHandlerQueue: DispatchQueue(label: "notebook.arrow.pixels", qos: .userInteractive))
        try await capture.startCapture()
        let started = now()
        while now() - started < 13200 && !app.isTerminated { try await Task.sleep(for: .milliseconds(100)) }
        try? await capture.stopCapture()
    }
}
