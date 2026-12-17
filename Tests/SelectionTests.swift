// Isolated checks only. No window, app launch, AXUIElement connection or posted event.
import Cocoa

private let empty = NSRange(location: 0, length: 0)
private struct Layout {
    let origin: CGPoint
    let unit: CGFloat
    let text: String
    let rtl: Bool
    var scope: CGRect {
        CGRect(x: origin.x + 10, y: origin.y + 11, width: unit * CGFloat(text.count) + 20, height: 80)
    }
    var stops: [Int] {
        var result = [0]
        for x in text { result.append(result.last! + x.utf16.count) }
        return result
    }
    func caret(_ index: Int) -> CGRect {
        let x = rtl ? CGFloat(text.count - index) : CGFloat(index)
        return CGRect(x: scope.minX + 10 + x * unit, y: scope.minY + 8, width: 0, height: 20)
    }
    func range(_ i: Int) -> NSRange {
        NSRange(location: stops[i], length: stops[i + 1] - stops[i])
    }
    func glyph(_ i: Int) -> CGRect { caret(i).union(caret(i + 1)) }
    func point(_ i: Int, trailing: Bool = false) -> CGPoint {
        let x = caret(trailing ? i + 1 : i).minX
        return CGPoint(x: x + (trailing != rtl ? -1 : 1), y: glyph(i).midY)
    }
    func position(_ p: CGPoint) -> NSRange? {
        (0..<text.count).first(where: { glyph($0).contains(p) }).map(range)
    }
    func bounds(_ range: NSRange) -> CGRect? {
        guard let i = stops.firstIndex(of: range.location) else { return nil }
        return range.length == 0 ? caret(i) : (i < text.count ? glyph(i) : nil)
    }
    func plan(_ a: CGPoint, _ b: CGPoint? = nil, selection: NSRange = empty, text override: String? = nil,
              clip: CGRect? = nil, access: TextGesture.Access = .enabled, at: ((CGPoint) -> NSRange?)? = nil, frame: ((NSRange) -> CGRect?)? = nil) -> TextGesture? {
        TextGesture(text: override ?? text, selection: selection, scope: clip ?? scope, from: a, to: b, access: access,
                    character: at ?? position, bounds: frame ?? bounds)
    }
}

private enum Trouble: Error { case stop }
@main @MainActor enum SelectionTests {
    static func main() async throws {
        precondition(NSApp == nil)
        let shifted = CGRect(x: 144, y: 105, width: 540, height: 300)
        let main = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let left = main.offsetBy(dx: -main.width, dy: 0)
        let other = shifted.offsetBy(dx: -main.width, dy: 0)
        func display(_ frame: CGRect = shifted, selected: CGRect? = nil, protected: CGRect? = nil,
                     screens: [CGRect] = [main]) -> CGRect? {
            TextSelection.display(for: frame, selected: selected, protected: protected, screens: screens, main: main)
        }
        precondition(display() == main)
        precondition(display(screens: [left]) == nil)
        precondition(display(screens: [main.offsetBy(dx: 10, dy: 0)]) == nil)
        precondition(display(screens: []) == nil)
        precondition(display(screens: [main, left]) == nil)
        precondition(display(selected: main, screens: [main, left]) == main)
        precondition(display(selected: left, screens: [main, left]) == nil)
        precondition(display(other, selected: left, screens: [main, left]) == left)
        precondition(display(other, protected: other, screens: [main, left]) == left)
        precondition(display(other, protected: other.insetBy(dx: 20, dy: 20), screens: [main, left]) == left)
        precondition(display(other, protected: shifted, screens: [main, left]) == nil)
        precondition(display(protected: shifted, screens: [main, main]) == nil)
        precondition(display(protected: .zero) == nil)
        precondition(display(protected: shifted.insetBy(dx: -1, dy: 0)) == nil)
        precondition(display(other, protected: other) == nil)
        let split = CGRect(x: -40, y: 10, width: 80, height: 40)
        precondition(display(split, protected: split, screens: [main, left]) == nil)
        let straddling = split.offsetBy(dx: 10, dy: 0)
        precondition(display(straddling, protected: straddling, screens: [main, left]) == nil)
        precondition(display(straddling, selected: main, protected: straddling, screens: [main, left]) == nil)
        precondition(display(selected: main, protected: shifted) == main)
        precondition(display(selected: main, protected: other) == nil)
        for role in [kAXTextAreaRole, kAXTextFieldRole] {
            for op in ["click", "drag"] {
                precondition(TextSelection.eligible(op, role: role, frame: shifted))
                precondition(!TextSelection.eligible(op, role: role, frame: CGRect(origin: .zero, size: shifted.size)))
                precondition(!TextSelection.eligible(op, role: role, frame: nil))
            }
            for op in ["hit", "double", "right", "track", "move", "stroke"] {
                precondition(!TextSelection.eligible(op, role: role, frame: shifted))
            }
        }
        for role in [kAXGroupRole, kAXLayoutAreaRole, kAXStaticTextRole, kAXButtonRole] {
            precondition(!TextSelection.eligible("click", role: role, frame: shifted))
            precondition(!TextSelection.eligible("drag", role: role, frame: shifted))
        }
        var handoffs = 0
        // Equal Unicode strings can differ in their exact AX representations.
        let original = EditCursor("AÅB", selection: NSRange(location: 1, length: 1))!
        let alternate = EditCursor("AÅB", selection: NSRange(location: 1, length: 1))!
        precondition(original == alternate && !"AÅB".utf8.elementsEqual("AÅB".utf8))
        precondition(!alternate.matches(bytes: Array("AÅB".utf8), range: NSRange(location: 1, length: 1)))
        var placements = 0, drags = 0, refused = 0, dispatches = 0, decodes = 0
        func invalid(_ plan: TextGesture?, line: Int = #line) {
            precondition(plan == nil, "accepted invalid plan at \(line)")
            refused += 1
        }
        let origins: [CGPoint] = [.zero, CGPoint(x: 144, y: 105), CGPoint(x: -1620, y: -910),
            CGPoint(x: -0.5, y: -0.5), CGPoint(x: 0, y: 5), CGPoint(x: -1200, y: 0), CGPoint(x: 1700.25, y: 450.75)]
        for origin in origins {
            for width: CGFloat in [6, 9.5, 23] {
                for (text, rtl) in [("Plan 01", false), ("אבדהזכ", true), ("A👩🏻‍🔧BéC", false), ("Xe\u{301}🇯🇵Z", false)] {
                    let l = Layout(origin: origin, unit: width, text: text, rtl: rtl)
                    var points = [(CGPoint, Int)]()
                    for i in 0..<l.text.count {
                        for trailing in [false, true] {
                            let p = l.point(i, trailing: trailing)
                            let target = l.stops[i + (trailing ? 1 : 0)]
                            points.append((p, target))
                            precondition(l.plan(p)?.desired == NSRange(location: target, length: 0))
                            placements += 1
                        }
                        let g = l.glyph(i)
                        invalid(l.plan(CGPoint(x: g.midX, y: g.midY)))
                        invalid(l.plan(l.point(i), clip: g.insetBy(dx: 0.25, dy: 0)))
                        invalid(l.plan(l.point(i), at: { _ in nil }))
                        invalid(l.plan(l.point(i), frame: { _ in nil }))
                        invalid(l.plan(l.point(i), frame: { r in l.bounds(r)?.offsetBy(dx: 360, dy: 23) }))
                        invalid(l.plan(l.point(i), frame: { r in l.bounds(r)?.offsetBy(dx: 0, dy: r.length == 0 && r.location == l.stops[i] ? 23 : 0) }))
                        invalid(l.plan(l.point(i), frame: { r in r.length == 0 ? g : l.bounds(r) }))
                    }
                    for (p, i) in points {
                        for (q, j) in points {
                            let result = l.plan(p, q)
                            if i == j { invalid(result); continue }
                            precondition(result?.desired == NSRange(location: min(i, j), length: abs(i - j)))
                            drags += 1
                        }
                    }
                    let p = l.point(1), q = l.point(2, trailing: true)
                    decodes += checkValues(l, from: p, to: q)
                    // A displaced caret row can be corroborated using three
                    // adjacent, independently hit-tested composed characters.
                    for dy: CGFloat in [-35, 0, 27] {
                        func boxes(_ r: NSRange) -> CGRect? {
                            l.bounds(r)?.offsetBy(dx: 0, dy: r.length == 0 ? dy : 0)
                        }
                        let inferred = l.plan(p, q, access: .focusedEditable, frame: boxes)
                        precondition(inferred?.desired == NSRange(location: l.stops[1], length: l.stops[3] - l.stops[1]))
                        invalid(l.plan(l.point(0), access: .focusedEditable, frame: boxes))
                        invalid(l.plan(p, access: .focusedEditable, at: { _ in l.range(1) }, frame: boxes))
                        invalid(l.plan(p, access: .focusedEditable, frame: { r in
                            boxes(r)?.offsetBy(dx: r.location == 0 ? 4 : 0, dy: 0)
                        }))
                        invalid(l.plan(p, access: .focusedEditable, frame: { r in
                            boxes(r)?.offsetBy(dx: 0, dy: r.location == 0 ? 24 : 0)
                        }))
                    }
                    for bad in [NSRange(location: -1, length: 1), NSRange(location: 0, length: -1),
                                NSRange(location: .max, length: 1), NSRange(location: 1, length: .max)] {
                        invalid(l.plan(p, selection: bad))
                        invalid(l.plan(p, at: { _ in bad }))
                    }
                    for bad: CGFloat in [.infinity, -.infinity, .nan] {
                        invalid(l.plan(CGPoint(x: bad, y: p.y)))
                        invalid(l.plan(CGPoint(x: p.x, y: bad)))
                        invalid(l.plan(p, frame: { _ in CGRect(x: bad, y: 0, width: 150, height: 15) }))
                    }
                    invalid(l.plan(p, clip: CGRect.infinite))
                    invalid(l.plan(p, clip: CGRect.null))
                    invalid(l.plan(p, text: String(repeating: "x", count: 5001)))
                    invalid(l.plan(p, text: ""))
                    invalid(l.plan(p, at: { _ in NSRange(location: 0, length: l.stops[2]) }))
                    if l.range(1).length > 1 {
                        invalid(l.plan(p, at: { _ in NSRange(location: 1, length: 1) }))
                        invalid(l.plan(p, selection: NSRange(location: 2, length: 0)))
                    }
                    for endpoint in [nil, q] as [CGPoint?] {
                        let plan = l.plan(p, endpoint)!
                        let confirmed = l.plan(p, endpoint, selection: plan.desired)!
                        precondition(plan.confirms(confirmed) && !plan.confirms(plan))
                        precondition(plan.matches(EditCursor(text, selection: plan.desired)))
                        precondition(!plan.matches(nil) && !plan.matches(EditCursor(text, selection: empty)))
                        precondition(!plan.matches(EditCursor(text + "x", selection: plan.desired)))
                        let wrong = NSRange(location: plan.desired.location, length: endpoint == nil ? l.range(1).length : 0)
                        precondition(!plan.matches(EditCursor(text, selection: wrong)))
                        precondition(!plan.confirms(l.plan(p, endpoint, selection: wrong)!))
                        precondition(!plan.confirms(l.plan(p, endpoint, selection: plan.desired,
                                                           clip: l.scope.insetBy(dx: 1, dy: 1))!))
                        precondition(!plan.confirms(l.plan(p, endpoint, selection: plan.desired,
                                                           access: .focusedEditable)!))
                        handoffs += 1
                        for mode in ["success", "lost", "blocked", "before_text", "after_text", "before_caret",
                                     "after_caret", "before_geometry", "after_geometry", "timeout", "missing", "declined",
                                     "existing", "cancelled", "postCancelled"] {
                            var writes = 0, reads = 0, succeeded = false
                            let initial = mode == "existing" ? NSRange(location: 0, length: 1) : empty
                            let original = l.plan(p, endpoint, selection: initial)!
                            var state = initial
                            func run() async throws {
                                try await original.apply(read: {
                                    reads += 1
                                    if mode == "missing" || (mode == "timeout" && writes > 0) { throw Trouble.stop }
                                    let stage = writes > 0 ? "after_" : "before_"
                                    let text = mode == stage + "text" ? "T" + l.text.dropFirst() : l.text
                                    let clip = mode == stage + "geometry" ? l.scope.insetBy(dx: 1, dy: 1) : l.scope
                                    let caret = mode == stage + "caret" ? NSRange(location: l.stops.last!, length: 0) : state
                                    return l.plan(p, endpoint, selection: caret, text: String(text), clip: clip)!
                                }, authorize: {
                                    if mode == "blocked" { throw Trouble.stop }
                                    if mode == "cancelled" { withUnsafeCurrentTask { $0?.cancel() } }
                                }, set: { value in
                                    writes += 1
                                    if mode == "postCancelled" { withUnsafeCurrentTask { $0?.cancel() } }
                                    if mode == "declined" { return false }
                                    if mode != "lost" { state = value }
                                    return true
                                })
                            }
                            do {
                                try await Task { try await run() }.value
                                succeeded = true
                            } catch {}
                            let attempted = ["success", "lost", "after_text", "after_caret", "after_geometry", "timeout", "declined", "postCancelled"].contains(mode)
                            precondition(succeeded == (mode == "success") && writes == (attempted ? 1 : 0), "mode \(mode)")
                            precondition(reads <= 2)
                            if succeeded { precondition(state == plan.desired) }
                            dispatches += 1
                        }
                    }
                }
            }
        }
        precondition(NSApp == nil)
        print("Pass. caret=\(placements), selection=\(drags), invalid=\(refused), transaction=\(dispatches), AXValue=\(decodes), handoff=\(handoffs)")
    }
}

private func checkValues(_ layout: Layout, from p: CGPoint, to q: CGPoint) -> Int {
    let caret = SelectionValues.value(NSRange(location: 0, length: 0))!
    let other = SelectionValues.value(NSRange(location: 0, length: 1))!
    func code(_ e: AXError) -> AXValue {
        var value = e
        return AXValueCreate(.axError, &value)!
    }
    let array = [layout.text as CFString, caret, [caret] as CFArray] as [AnyObject]
    func decode(_ fields: CFArray?, replacing: Int = -1, with replacement: CFTypeRef? = nil) -> TextGesture? {
        var call = 0
        return SelectionValues.decode(fields, scope: layout.scope, from: p, to: q) { name, value in
            defer { call += 1 }
            if call == replacing { return replacement }
            if name == kAXRangeForPositionParameterizedAttribute {
                var point = CGPoint.zero
                precondition(AXValueGetType(value) == .cgPoint && AXValueGetValue(value, .cgPoint, &point))
                precondition(point == (call == 0 ? p : q))
                return SelectionValues.value(layout.position(point)!)
            }
            precondition(name == kAXBoundsForRangeParameterizedAttribute)
            var result = layout.bounds(SelectionValues.range(value)!)!
            return AXValueCreate(.cgRect, &result)
        }
    }
    var total = 0
    let expected = layout.plan(p, q)!
    precondition(decode(array as CFArray) == expected)
    precondition(decode([array[0], caret, code(.attributeUnsupported)] as CFArray) == expected)
    total += 2
    for fields: CFArray? in [nil, [] as CFArray, array.dropLast().map { $0 } as CFArray, [kCFNull!, caret, array[2]] as CFArray] {
        precondition(decode(fields) == nil)
        total += 1
    }
    let wrong: [AnyObject] = [NSNull(), "x" as NSString, code(.noValue), code(.cannotComplete), [] as NSArray,
        [other] as CFArray, [caret, other] as CFArray, [kCFNull] as CFArray]
    for item in wrong {
        for index in 1...2 {
            var v = array
            v[index] = item
            precondition(decode(v as CFArray) == nil)
            total += 1
        }
        for i in 0..<8 {
            precondition(decode(array as CFArray, replacing: i, with: item) == nil)
            total += 1
        }
    }
    for i in 0..<8 {
        precondition(decode(array as CFArray, replacing: i) == nil)
        total += 1
    }
    return total
}
