import ApplicationServices
import Foundation

/// A model proposes movements, never keyboard shortcuts. Reject other
/// payloads before any request reaches a reviewer or a desktop action.
enum SelectionRoute {
    enum Arrow: String, CaseIterable { case left, right, up, down }
    struct Path {
        let keys: [Arrow]
        let indices: [Int]
    }
    private static let uncertain = Problem("The route needs a clear row, column or grid. No keys sent.")

    // Keep malformed suffixes and incomplete requests on this route. An
    // invalid request must never fall back to the general visual planner.
    private static let command = #"(?:/arrows|plan\s+arrow\s+keys|use\s+(?:the\s+)?arrow\s+keys(?:\s+to)?)\b"#
    private static let pattern = #"^(?:please[\s,]+)?"# + command + "(.*)$"
    static func claims(_ text: String) -> Bool {
        // A negation or conflicting instruction must not escape to the
        // general planner. A local literal still owns its complete payload.
        text.groups(#"(?:^|[\s,.:;!?])"# + command) != nil && Local.commands(text) == nil
    }

    static func request(_ text: String) throws -> String? {
        guard let m = text.trim.groups(pattern) else { return nil }
        try Local.checkSharing(text)
        let separator = #"^(?:\s*(?:[.!?;…]+(?=\s|$)|[–—])|[\s,:]+)(.*)$"#
        let goal = m[1].groups(separator)?[1].trim ?? ""
        guard !goal.isEmpty, goal.utf8.count <= 1500, !Local.stop(goal), !Local.mute(goal), !Local.risk(goal),
              !Local.mentionsConversation(goal),
              text.unicodeScalars.allSatisfy({ $0.properties.generalCategory != .control && !$0.properties.isBidiControl }),
              !Guidance.readOnly(goal), WatchRequest(goal) == nil,
              goal.groups(#"\b(?:not|no|don['’]?t|never|without|stop|cancel|pause|press|type|click|open|launch)\b"#) == nil else {
            throw Problem("Describe only the selection to move within the focused list or grid.")
        }
        return goal
    }

    static func decode(_ payload: String) throws -> [Arrow] {
        let invalid = Problem("No safe arrow sequence. Check the visible selection.")
        guard payload.utf8.count <= 180,
              let words = try? JSONDecoder().decode([String].self, from: Data(payload.utf8)) else { throw invalid }
        if words == ["ask"] { throw Problem("Which selection or destination did you mean?") }
        if words == ["already"] { throw Problem("That may already be selected. Check the result.") }
        guard (2...13).contains(words.count), words.first == "keys" else { throw invalid }
        let keys = words.dropFirst().compactMap(Arrow.init(rawValue:))
        guard keys.count == words.count - 1 else { throw invalid }
        return keys
    }

    /// Predict the next selected child from visible bounds, with no wrapping,
    /// crossing gaps, ties or loops. Recheck its *identity* after each key.
    static func path(_ keys: [Arrow], boxes: [CGRect], from start: Int) throws -> [Int] {
        guard boxes.indices.contains(start), (1...12).contains(keys.count), boxes.count <= 64,
              boxes.allSatisfy(Target.validTextBounds)
        else { throw uncertain }
        var visited = [start]
        for key in keys {
            guard let next = neighbor(key, boxes: boxes, from: visited[visited.count - 1]), !visited.contains(next)
            else { throw uncertain }
            visited.append(next)
        }
        return visited
    }

    // Bind a model's visible destination to exactly one real child.
    // Equal length paths do not establish a unique route.
    static func path(to point: CGPoint, boxes: [CGRect], from start: Int, limit: Int) throws -> Path {
        guard boxes.indices.contains(start), boxes.count <= 64, (1...12).contains(limit),
              boxes.allSatisfy(Target.validTextBounds) else { throw uncertain }
        let targets = boxes.indices.filter { index in
            let box = boxes[index]
            let margin = max(1, min(box.width, box.height) * 0.10)
            let inner = box.insetBy(dx: margin, dy: margin)
            return !inner.isEmpty && inner.contains(point)
        }
        guard targets.count == 1, let target = targets.first else { throw uncertain }
        var depth = [start: 0], ways = [start: 1]
        var predecessor = [Int: (Int, Arrow)]()
        var queue = [start], cursor = 0
        while cursor < queue.count {
            let from = queue[cursor]
            guard let distance = depth[from], let paths = ways[from] else { throw uncertain }
            cursor += 1
            if from == target { break }
            guard distance < limit else { continue }
            for arrow in Arrow.allCases {
                guard let to = neighbor(arrow, boxes: boxes, from: from) else { continue }
                if depth[to] == nil {
                    depth[to] = distance + 1
                    ways[to] = paths
                    predecessor[to] = (from, arrow)
                    queue.append(to)
                } else if depth[to] == distance + 1 {
                    ways[to] = min(2, (ways[to] ?? 0) + paths)
                }
            }
        }
        guard ways[target] == 1 else { throw uncertain }
        var keys = [Arrow](), indices = [target]
        while let (from, arrow) = predecessor[indices[indices.count - 1]] {
            keys.append(arrow)
            indices.append(from)
        }
        return Path(keys: keys.reversed(), indices: indices.reversed())
    }

    private static func neighbor(_ key: Arrow, boxes: [CGRect], from: Int) -> Int? {
        let vertical = key == .up || key == .down
        func axis(_ box: CGRect) -> CGRect {
            vertical ? CGRect(x: box.minY, y: box.minX, width: box.height, height: box.width) : box
        }
        let origin = axis(boxes[from]), forward = key == .right || key == .down
        let possible = boxes.indices.filter { i in
            let box = axis(boxes[i])
            let gap = forward ? box.minX - origin.maxX : origin.minX - box.maxX
            return gap >= 0 && gap < min(origin.width, box.width) &&
                abs(origin.midY - box.midY) < min(origin.height, box.height) / 2
        }
        return possible.count == 1 ? possible.first : nil
    }
}

/// Only capture timestamps can confirm a stable highlight. Repeated polls
/// of a single frame cannot establish progress while capture is stalled.
struct SelectionEvidence {
    private var candidate: Frame?
    private var checked: Frame?

    mutating func settled(_ frame: Frame, from prior: Frame, since sent: Double, window: CGRect,
                          source: CGRect, destination: CGRect, now: Double = clockMS()) throws -> Bool {
        let previous = checked ?? prior
        guard frame.number >= previous.number, frame.rect == previous.rect,
              frame.fresh(since: previous.latestObservationMS, at: now) else { throw VisibleSelection.changed }
        if frame.number == previous.number {
            guard frame.buffer === previous.buffer, frame.ms == previous.ms else { throw VisibleSelection.changed }
        } else {
            // Refuse even transient unrelated changes that later disappear.
            guard frame.ms >= previous.freshnessMS,
                  frame.retainsSurface(prior, area: window, moved: (source, destination)) else {
                throw Problem("The window changed outside the selection. Check the result.")
            }
            if frame.evidenceMS <= prior.latestObservationMS || !frame.confirmsChange(from: prior, after: sent, in: source)
                || !frame.confirmsChange(from: prior, after: sent, in: destination) {
                candidate = nil
            } else if candidate.map({ frame.retainsSurface($0, area: window) }) != true {
                candidate = frame
            }
        }
        checked = frame
        // One frame interval at 30 Hz. An idle callback can confirm the
        // same post-input pixels, never promote a pre-input image.
        return candidate.map { frame.freshnessMS - $0.ms >= 30 } ?? false
    }
}

/// Bind movement to real selected and visible AX elements. No inference of
/// selection from animation alone, and no text from other elements is read.
struct VisibleSelection: @unchecked Sendable {
    let focus: KeyboardTarget
    let window, control: CGRect
    let role, label: String
    let children: [AXUIElement]
    let boxes: [CGRect]
    let index: Int

    static let changed = Problem("Selection or focus changed. Check the result before continuing.")

    static func supports(_ role: String) -> Bool {
        [kAXTableRole, kAXListRole, kAXGridRole].contains(role)
    }

    static func read(_ pid: pid_t, verifying destination: Int? = nil) throws -> Self {
        let focus = KeyboardTarget.read(pid)
        guard !focus.secure, let root = focus.window, let field = focus.field,
            let window = AX.frame(root), let control = AX.frame(field), Target.validTextBounds(window),
            Target.validTextBounds(control), window.contains(control),
            AX.value(root, kAXModalAttribute) as? Bool == false,
            AX.value(field, kAXEnabledAttribute) as? Bool == true,
            let role = AX.value(field, kAXRoleAttribute) as? String else { throw changed }
        for node in [root, field] {
            var owner: pid_t = 0
            guard AXUIElementGetPid(node, &owner) == .success, owner == pid else { throw changed }
        }
        let attributes: (String, String)
        switch role {
        case kAXTableRole: attributes = (kAXVisibleRowsAttribute, kAXSelectedRowsAttribute)
        case kAXListRole: attributes = (kAXVisibleChildrenAttribute, kAXSelectedChildrenAttribute)
        case kAXGridRole: attributes = (kAXVisibleCellsAttribute, kAXSelectedCellsAttribute)
        default: throw Problem("Focus a visible list, grid or table and select one item.")
        }
        func elements(_ attribute: String, cap: Int) throws -> [AXUIElement] {
            var raw: CFArray?
            guard AXUIElementCopyAttributeValues(field, attribute as CFString, 0, cap+1, &raw) == .success,
                  let values = raw as? [AXUIElement], (1...cap).contains(values.count),
                  values.allSatisfy({ CFGetTypeID($0) == AXUIElementGetTypeID() }) else { throw changed }
            return values
        }
        let label = AX.controlName(field, role: role)
        guard label.utf8.count <= 512, !Local.sensitiveInput(label, field: true) else { throw changed }
        let children = try elements(attributes.0, cap: 64), active = try elements(attributes.1, cap: 1)
        guard children.count > 1, let index = children.firstIndex(where: { CFEqual($0, active[0]) }) else {
            throw changed
        }
        let began = clockMS()
        var boxes = [CGRect]()
        for (i, child) in children.enumerated() {
            try Task.checkCancellation()
            var owner: pid_t = 0
            guard clockMS() - began <= 150, AXUIElementGetPid(child, &owner) == .success, owner == pid,
                  !children.prefix(i).contains(where: { CFEqual($0, child) }),
                  let frame = AX.frame(child), Target.validTextBounds(frame), control.contains(frame),
                  !boxes.contains(where: { !$0.intersection(frame).isEmpty }),
                  AX.value(child, kAXEnabledAttribute) as? Bool != false else { throw changed }
            boxes.append(frame)
        }
        let current = Self(focus: focus, window: window, control: control, role: role, label: label,
                           children: children, boxes: boxes, index: index)
        // The selected element can be hidden beneath a different view in
        // the same window. Follow only its own visible accessibility ancestry.
        func visible(_ i: Int) -> Bool {
            guard children.indices.contains(i) else { return false }
            var hit = AX.element(at: current.center(i))
            for _ in 0..<6 {
                guard let element = hit else { return false }
                if CFEqual(element, children[i]) { return true }
                guard let parent = AX.value(element, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID()
                else { return false }
                hit = (parent as! AXUIElement)
            }
            return false
        }
        guard visible(index), destination.map(visible) != false,
              CFEqual(try elements(attributes.1, cap: 1)[0], children[index]) else { throw changed }
        let latest = KeyboardTarget.read(pid)
        guard focus.permits(latest), focus.fieldSubrole == latest.fieldSubrole else { throw changed }
        return current
    }

    func matches(_ next: Self) -> Bool {
        focus.permits(next.focus) && focus.fieldSubrole == next.focus.fieldSubrole &&
            window == next.window && control == next.control && role == next.role && label == next.label &&
            boxes == next.boxes && children.count == next.children.count &&
            zip(children, next.children).allSatisfy { CFEqual($0, $1) }
    }

    func center(_ i: Int) -> CGPoint { CGPoint(x: boxes[i].midX, y: boxes[i].midY) }
}
