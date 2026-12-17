// A disposable AppKit receiver. Uses the original Grid.swift board or one simple drawing surface.
import AppKit

@MainActor private final class Drawing: NSView {
    var paths = [[CGPoint]](), phases = [Record](), limit = 1
    var held = false
    override var isFlipped: Bool { true }
    override func draw(_ rect: NSRect) {
        NSColor.white.setFill()
        bounds.fill()
        NSColor(srgbRed: 0.10, green: 0.83, blue: 0.15, alpha: 1).setFill()
        CGRect(x: 9, y: 9, width: 18, height: 18).fill() // Orient the sampled rows.
        NSColor(srgbRed: 0.62, green: 0.12, blue: 0.78, alpha: 1).setStroke()
        let path = NSBezierPath()
        for points in paths {
            guard let first = points.first else { continue }
            path.move(to: first)
            for p in points.dropFirst() { path.line(to: p) }
        }
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.lineWidth = 7
        path.stroke()
    }
    func receive(_ event: NSEvent, _ phase: String) {
        let p = convert(event.locationInWindow, from: nil)
        guard bounds.contains(p), event.window === window,
              phase == "down" ? !held && paths.count < limit : held else { exit(3) }
        held = phase != "up"
        if phase == "down" { paths.append([]) }
        paths[paths.count-1].append(p)
        phases.append(["phase": phase, "x": p.x, "y": p.y, "ms": ms(), "event": event.eventNumber])
        needsDisplay = true
    }
    override func mouseDown(with event: NSEvent) { receive(event, "down") }
    override func mouseDragged(with event: NSEvent) { receive(event, "drag") }
    override func mouseUp(with event: NSEvent) { receive(event, "up") }

    // Render only this view in memory. Retain sampled ink locations, never an image.
    func evidence() -> Record {
        guard let bitmap = bitmapImageRepForCachingDisplay(in: bounds) else { exit(3) }
        cacheDisplay(in: bounds, to: bitmap)
        guard let image = bitmap.cgImage, let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 560, height: 560, bitsPerComponent: 8, bytesPerRow: 2240,
                                      space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { exit(3) }
        context.draw(image, in: bounds)
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { exit(3) }
        var ink = [(Int, Int)](), green = 0, top = 0
        for y in 0..<280 {
            for x in 0..<280 {
                let i = ((2*y+1)*560 + (2*x+1))*4
                let r = data[i], g = data[i+1], b = data[i+2]
                if g > 138 && r < 120 && b < 120 { green += 1; if y < 140 { top += 1 } }
                if b > 150 && r > 90 && g < 112 { ink.append((x, y)) }
            }
        }
        guard green > 24, top == 0 || top == green else { exit(3) }
        let cells = ink.map { x, y in 280 * (top > 0 ? y : 279-y) + x }
        return ["phases": phases, "tracking": held, "cells": cells]
    }
}

private final class TestWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func constrainFrameRect(_ rect: NSRect, to screen: NSScreen?) -> NSRect { rect }
}

@MainActor final class CustomReceiver: NSObject, NSApplicationDelegate {
    private var board: Board?, drawing: Drawing?, monitor: Any?
    private var events = [Record](), armed = false
    private let area = CGRect(x: 20, y: 28, width: 560, height: 560)

    // Keep the scored, inert board alive until the controller exits.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        board?.finished == true ? .terminateCancel : .terminateNow
    }
    private func setup(_ mode: ViewTrial, parent: pid_t) {
        guard let screen = NSScreen.screens.first, screen.frame.width >= 1340, screen.frame.height >= 900 else { exit(2) }
        let view = NSView(frame: CGRect(x: 0, y: 0, width: 600, height: 700))
        let w = TestWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
        w.title = "Takeoff Grid"
        w.isMovable = false
        w.contentView = view
        w.backgroundColor = .darkGray
        if mode.drawing {
            let pad = Drawing(frame: area)
            pad.limit = mode == .pair ? 2 : 1
            drawing = pad
            pad.setAccessibilityElement(true)
            pad.setAccessibilityRole(.group)
            pad.setAccessibilityLabel("Freehand drawing pad")
            view.addSubview(pad)
        } else {
            let grid = Board(side: 560, options: Options(seconds: mode.seconds, trial: mode))
            board = grid
            grid.frame = area
            view.addSubview(grid)
            w.delegate = grid
        }
        let top = screen.frame.maxY
        w.setFrameTopLeftPoint(CGPoint(x: mode.origin.x, y: top - mode.origin.y))
        let pad = w.convertToScreen(area)
        guard screen.frame.contains(w.frame), screen.visibleFrame.contains(pad) else { exit(2) }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [
            .keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseDragged, .leftMouseUp,
            .rightMouseDown, .rightMouseUp, .scrollWheel, .otherMouseDown, .otherMouseUp,
        ]) { [weak self] event in
            guard let self, self.armed, mode.origin == .zero, event.window === w, event.windowNumber == w.windowNumber,
                  [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains(event.type), event.buttonNumber == 0,
                  event.eventNumber > 0, let cg = event.cgEvent,
                  cg.getIntegerValueField(.eventSourceUserData) == 0x54_414b_454f_4646 else { exit(3) }
            let p = w.convertPoint(toScreen: event.locationInWindow)
            let expected = CGPoint(x: cg.location.x, y: top - cg.location.y)
            let error = hypot(p.x - expected.x, p.y - expected.y)
            guard pad.contains(expected), pad.contains(p), error < 0.005 else { exit(3) }
            self.events.append(["kind": event.type.rawValue, "id": event.eventNumber, "ms": ms(),
                                "created": event.timestamp * 1000, "dx": p.x - pad.minX, "dy": pad.maxY - p.y,
                                "err": error, "count": event.clickCount])
            return event
        }
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        func quartz(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)
        }
        let state = Window(pid: getpid(), id: CGWindowID(w.windowNumber), frame: quartz(w.frame), board: quartz(pad))
        do { try send(state, to: "ready") } catch { exit(2) }
        let until = ms() + 76000
        Timer.scheduledTimer(withTimeInterval: 0.015, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard getppid() == parent, ms() < until, w.convertToScreen(self.area) == pad else { exit(3) }
                if !self.armed {
                    guard let start = read("start", as: Double.self), ms() >= start else { return }
                    verifyActive(w)
                    self.armed = true
                    self.board?.ready()
                }
                verifyActive(w)
                if FileManager.default.fileExists(atPath: "done") {
                    guard self.board?.finished != false else { exit(3) }
                    var result: Record = ["mode": mode.rawValue, "raw": self.events]
                    result["canvas"] = self.drawing?.evidence()
                    do { try encoded(result).write(to: file("view"), options: .withoutOverwriting) } catch { exit(2) }
                    exit(0)
                }
            }
        }
    }
    static func run() {
        let args = CommandLine.arguments
        guard args.count == 5, args[1] == "--view-receiver", Int32(args[2]) == getppid(),
              UUID(uuidString: args[3]) != nil, let mode = ViewTrial(rawValue: args[4]) else { exit(2) }
        let app = NSApplication.shared, receiver = CustomReceiver()
        app.setActivationPolicy(.regular)
        app.delegate = receiver
        receiver.setup(mode, parent: getppid())
        withExtendedLifetime(receiver) { app.run() }
    }
}
