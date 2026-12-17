import AppKit

/// Supervised receiver only. The operator starts and steers FRIDAY separately.
@main @MainActor struct BoardReceiver {
    struct Settings {
        let grid: CGRect
        let empty: Int

        init?(_ args: [String]) {
            guard args.count == 7, args[1] == "--observe-board", let empty = Int(args[6]),
                  (0..<16).contains(empty) else { return nil }
            let values = args[2...5].compactMap(Double.init)
            guard values.count == 4, values.allSatisfy({ $0.isFinite && (0...1).contains($0) }),
                  min(values[2], values[3]) >= 0.15, values[0] + values[2] <= 1, values[1] + values[3] <= 1
            else { return nil }
            grid = CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
            self.empty = empty
        }

        func crop(in canvas: CGRect) -> CGRect? {
            let rect = CGRect(x: canvas.minX + grid.minX * canvas.width,
                              y: canvas.minY + grid.minY * canvas.height,
                              width: grid.width * canvas.width, height: grid.height * canvas.height).integral
            guard canvas.contains(rect), min(rect.width, rect.height) >= 100,
                  (0.90...1.10).contains(rect.width / rect.height) else { return nil }
            return rect
        }
    }

    struct ReceiverError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    struct Capture {
        let requested: Double
        let completed: Double
        let image: CGImage
    }

    private static func status(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }

    private static func pause(_ ms: Double) async throws {
        try await Task.sleep(for: .seconds(max(1, ms) / 1000))
    }

    private static func capture(_ board: Board, rect: CGRect) async -> Capture? {
        let requested = Board.clock()
        guard board.receivingKeyboard, let image = await board.snapshot(rect, width: 192),
              board.receivingKeyboard else { return nil }
        let completed = Board.clock()
        guard completed > requested, (120...512).contains(image.width), (120...512).contains(image.height),
              let context = CGContext(data: nil, width: 192, height: 192, bitsPerComponent: 8, bytesPerRow: 768,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: 192, height: 192))
        guard let raster = context.makeImage() else { return nil }
        return Capture(requested: requested, completed: completed, image: raster)
    }

    private static func calibrate(_ board: Board, settings: Settings) async throws -> (CGRect, CGRect, BoardTiles) {
        let deadline = Board.clock() + 20_000
        while Board.clock() < deadline {
            if let canvas = await board.canvas(unobscured: true), let bounds = settings.crop(in: canvas),
               let first = await capture(board, rect: bounds),
               let tiles = try? BoardTiles(calibrating: first.image, emptyCell: settings.empty),
               let values = try? tiles.read(first.image), values.count == 16,
               values.allSatisfy({ $0 != nil }), values[settings.empty] == 0,
               values.compactMap({ $0 }).filter({ $0 > 0 }).count >= 2,
               let second = await capture(board, rect: bounds),
               (try? tiles.read(second.image)) == values, await board.canvas(unobscured: true) == canvas {
                return (canvas, bounds, tiles)
            }
            try await pause(125)
        }
        throw ReceiverError("Could not identify a stable board in the supplied crop. Check the grid and empty cell.")
    }

    private static func run(_ settings: Settings) async throws -> Bool {
        let lock = NSTemporaryDirectory() + "/takeoff-desktop-test-\(getuid()).lock"
        let fd = open(lock, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw ReceiverError("Could not open the desktop trial lock.") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw ReceiverError("Another desktop trial already holds the lock.") }

        let board = Board()
        defer { board.close() }
        let (layout, rect, tiles) = try await calibrate(board, settings: settings)
        var start, stop: Double?
        var firstKey = 0, firstCount = 0
        var intact = true
        var samples = [Capture]()
        let startBy = Board.clock() + 45_000
        status("Board calibrated. Ctrl–Shift–S marks the start. Ctrl–Shift–X marks observed Stop. Ctrl–Shift–A aborts.")
        board.control = { event, stamp in
            let modifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
            guard event.modifierFlags.intersection(modifiers) == [.control, .shift],
                  let choice = event.charactersIgnoringModifiers?.lowercased(),
                  ["s", "x", "a"].contains(choice) else { return false }
            guard !event.isARepeat else { return true }
            switch choice {
            case "s":
                if start == nil, stamp < startBy, board.receivingKeyboard {
                    firstKey = board.keys.count
                    firstCount = board.delivered
                    start = stamp
                    board.trackFocus(strict: true)
                    status("Start marked.")
                }
            case "x":
                if let start, stop == nil, stamp > start, stamp < start + 30_000, board.receivingKeyboard {
                    stop = stamp
                    status("Stop marked. Keep the board in focus for five seconds.")
                }
            default: intact = false
            }
            return true
        }

        while start == nil && intact && Board.clock() < startBy { try await pause(10) }
        guard let start else { throw ReceiverError("No start marker received. No receipt was generated.") }
        var lastVerified = start
        while intact {
            guard board.receivingKeyboard, board.delivered - firstCount <= 512 else { intact = false; break }
            let until = stop.map { $0 + 5_000 } ?? start + 30_000
            let now = Board.clock()
            if now >= until { break }
            guard samples.count < 1200, await board.canvas(unobscured: true) == layout,
                  let frame = await capture(board, rect: rect),
                  await board.canvas(unobscured: true) == layout, board.receivingKeyboard else { intact = false; break }
            let checked = Board.clock()
            // A stalled receiver cannot silently bridge keys or the Stop hold.
            guard checked - lastVerified <= 250 else { intact = false; break }
            lastVerified = checked
            guard frame.completed <= (stop.map { $0 + 5_000 } ?? start + 30_000) else { continue }
            samples.append(frame)
            try await pause(32 - (Board.clock() - now))
        }
        if intact {
            try await pause(20)
            let finalLayout = await board.canvas(unobscured: true)
            intact = board.receivingKeyboard && finalLayout == layout && Board.clock() - lastVerified <= 250
        }
        let end = Board.clock()
        let keys = Array(board.keys.dropFirst(firstKey))
        let keydownCount = board.delivered - firstCount
        intact = intact && board.receivingKeyboard
        board.control = nil
        board.close()

        // Decode crops only after the receiver stops. No frame is written to disk.
        var previous: CFData?
        var cells = [Int?](repeating: nil, count: 16)
        let readings = samples.map { sample in
            let pixels = sample.image.dataProvider?.data
            var identical = false
            if let pixels, let previous { identical = CFEqual(pixels, previous) }
            if !identical {
                cells = (try? tiles.read(sample.image)) ?? Array(repeating: nil, count: 16)
                previous = pixels
            }
            return BoardReceipts.Sample(requested: sample.requested, completed: sample.completed, cells: cells, playing: true)
        }
        let output = try BoardReceipts.jsonl(start: start, keys: keys, samples: readings, stop: stop,
                                             end: end, keydownCount: keydownCount, intact: intact, verifiesUnchangedInput: false)
        FileHandle.standardOutput.write(output)
        guard intact, !keys.isEmpty, keydownCount == keys.count else {
            status("Observation incomplete. Keep the receipt for diagnosis.")
            return false
        }
        guard let stop, end - stop >= 5_000, keys.allSatisfy({ $0.1 < stop }) else {
            status("The receiver did not verify a quiet five-second Stop hold. Keep the receipt.")
            return false
        }
        return true
    }

    static func main() {
        guard let settings = Settings(CommandLine.arguments) else {
            status("Usage: BoardReceiver --observe-board X Y WIDTH HEIGHT EMPTY_CELL_INDEX")
            exit(2)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        Task {
            do { exit(try await run(settings) ? 0 : 1) }
            catch { status(error.localizedDescription); exit(1) }
        }
        app.run()
    }
}
