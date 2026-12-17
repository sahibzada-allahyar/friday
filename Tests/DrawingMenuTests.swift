import AppKit
import UniformTypeIdentifiers

/// Check the real menu and layout with a hidden app-owned panel. Never
/// present a window, open a file panel or depend on a registered editor.
@main private struct DrawingMenuTests {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let prior = Set(app.windows.map(ObjectIdentifier.init))
        let sample = try Drawing(#"["320 200","box a 20 30 80 40 #FF0000 none 0"]"#)
        let preview = try DrawingPreview(sample, report: { _ in preconditionFailure() },
                                         dismiss: { preconditionFailure() })
        defer { preview.close() }
        let panels = app.windows.filter { !prior.contains(ObjectIdentifier($0)) && $0 is NSPanel }
        func find(_ root: NSView) -> [NSPopUpButton] {
            if let button = root as? NSPopUpButton { return [button] }
            return root.subviews.flatMap(find)
        }
        let buttons = panels.compactMap(\.contentView).flatMap(find)
        precondition(buttons.count == 1)
        let button = buttons[0]
        guard let panel = button.window, let strip = button.superview?.superview else {
            preconditionFailure("Missing Export control")
        }
        precondition(!panel.isVisible && button.pullsDown && button.title == "Export")
        strip.layoutSubtreeIfNeeded()
        precondition(strip.bounds.contains(button.convert(button.bounds, to: strip)))
        precondition(button.frame.width >= button.fittingSize.width - 1)
        let formats = DrawingExport.Format.allCases
        let copy = Drawing.CopyFormat.allCases
        precondition(button.numberOfItems == formats.count + copy.count + 2)
        for (item, format) in zip(button.itemArray.dropFirst(), copy) {
            precondition(item.representedObject as? Drawing.CopyFormat == format && item.title == format.rawValue)
            precondition(item.target === preview && item.action != nil && item.isEnabled)
        }
        precondition(button.itemArray[copy.count + 1].isSeparatorItem)
        for (item, format) in zip(button.itemArray.suffix(formats.count), formats) {
            precondition(item.representedObject as? DrawingExport.Format == format)
            precondition(item.target === preview && item.action != nil && item.isEnabled)
            precondition(item.title == "Save \(format.name)…")
            precondition(UTType(filenameExtension: format.rawValue) != nil)
        }
        for busy in [true, false, true, false] {
            preview.busy = busy
            precondition(button.isEnabled != busy && !preview.saving && !panel.isVisible)
        }
        // Only the editable scene choices approximate curves. Verify the
        // warning is present before the user can choose either action.
        let curve = try Drawing(#"["320 200","path p none #225588 2 M 10 90 Q 90 10 170 90"]"#)
        let curved = try DrawingPreview(curve, report: { _ in preconditionFailure() },
                                        dismiss: { preconditionFailure() })
        defer { curved.close() }
        let menus = app.windows.filter { !prior.contains(ObjectIdentifier($0)) && $0 !== panel && $0 is NSPanel }
            .compactMap(\.contentView).flatMap(find)
        precondition(menus.count == 1 && menus[0].window?.isVisible == false)
        for busy in [false, true, false] {
            curved.busy = busy
            precondition(menus[0].isEnabled != busy)
            let marked = menus[0].itemArray.filter { $0.title.contains("curves as segments") }
            precondition(marked.count == 2)
            precondition(marked[0].representedObject as? Drawing.CopyFormat == .elements)
            precondition(marked[1].representedObject as? DrawingExport.Format == .excalidraw)
        }
        // Exercise the real macOS pasteboard service, never the user's clipboard.
        let board = NSPasteboard.withUniqueName()
        guard !board.name.rawValue.isEmpty else {
            throw Problem("This test needs a private pasteboard in a macOS login session.")
        }
        defer { board.releaseGlobally() }
        let image = try sample.representations(.artwork)
        try DrawingPreview.publish(image, to: board)
        precondition(board.pasteboardItems?.count == 1 && board.string(forType: .string) == nil)
        precondition(board.data(forType: .pdf) == sample.preview)
        precondition(board.data(forType: .init(UTType.svg.identifier)) == sample.svg)
        let bitmap = NSBitmapImageRep(data: board.data(forType: .png)!)!
        precondition(bitmap.pixelsWide == 320 && bitmap.pixelsHigh == 200)
        precondition(bitmap.colorAt(x: 48, y: 50)!.redComponent > 0.99)
        precondition(bitmap.colorAt(x: 48, y: 150)!.alphaComponent == 0)
        let generation = board.changeCount
        do {
            try DrawingPreview.publish([(.png, Data())], to: board)
            preconditionFailure("Invalid data replaced clipboard")
        } catch {}
        precondition(board.changeCount == generation)
        try DrawingPreview.publish(sample.representations(.vector), to: board)
        precondition(board.data(forType: .png) == nil && board.string(forType: .string) == nil)
        precondition(board.data(forType: .pdf) == sample.preview)
        precondition(board.data(forType: .init(UTType.svg.identifier)) == sample.svg)
        let vector = board.readObjects(forClasses: [NSImage.self], options: nil)?.first as? NSImage
        precondition(vector?.size == sample.size && vector?.isValid == true)
        precondition(vector?.representations.contains { !($0 is NSBitmapImageRep) } == true)
        try DrawingPreview.publish(sample.representations(.elements), to: board)
        precondition(board.data(forType: .png) == nil && board.data(forType: .pdf) == nil)
        let json = board.string(forType: .string)!
        let scene = try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
        precondition(scene["type"] as? String == "excalidraw/clipboard")
        precondition((scene["elements"] as? [Any])?.count == 1)
        print("Hidden drawing menu, bounds, busy state and private macOS pasteboard passed (PDF, SVG, PNG and editable elements).")
    }
}
