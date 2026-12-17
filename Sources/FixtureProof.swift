#if TAKEOFF_TESTING
import AppKit
import ScreenCaptureKit

// This is only called by an explicit test scenario. Include exactly the disposable
// fixture and our own panels, not any display background, desktop icons or other windows.
enum FixtureProof {
    private static let backdrop = CGColor(red: 0.11, green: 0.15, blue: 0.18, alpha: 1)
    static func snapshot(windowID: CGWindowID, pid: pid_t, to destination: URL) async throws {
        let current = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let display = current.displays.first(where: { $0.displayID == CGMainDisplayID() }),
            let target = current.windows.first(where: {
                $0.windowID == windowID && $0.owningApplication?.processID == pid
            }),
            target.title == "Takeoff Notebook",
            let process = NSRunningApplication(processIdentifier: pid),
            process.executableURL?.lastPathComponent == "Takeoff Notebook"
        else { throw Problem("Visual evidence requires the isolated Notebook fixture.") }
        let included = current.windows.filter {
            $0.windowID == windowID || $0.owningApplication?.processID == getpid()
        }
        let filter = SCContentFilter(display: display, including: included)
        let config = SCStreamConfiguration()
        let r = target.frame
        let bounds = CGRect(x: r.minX - 30, y: 0, width: r.width + 60, height: r.maxY + 28).intersection(
            CGDisplayBounds(display.displayID))
        config.sourceRect = bounds
        config.width = Int(bounds.width) * 2
        config.height = Int(bounds.height) * 2
        config.backgroundColor = backdrop
        config.showsCursor = false
        let cg = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let bitmap = NSBitmapImageRep(cgImage: cg)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw Problem("Failed to encode visual proof.")
        }
        try png.write(to: destination, options: .withoutOverwriting)
    }
}
#endif
