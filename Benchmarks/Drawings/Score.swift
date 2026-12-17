import CoreGraphics
import Foundation

extension Features {
  func score(_ name: String, prior: Features? = nil) -> [String: Bool] {
    var tests = ["ink": pixels > 48]
    func near(_ a: CGFloat, _ b: CGFloat, _ tolerance: CGFloat = 2) -> Bool {
      abs(a - b) <= tolerance
    }
    func centered(_ label: String, _ box: Shape) -> Bool {
      labels.contains { $0.text == label && near($0.p.x, box.r.midX) && near($0.p.y, box.r.midY) }
    }
    func attached(_ a: Shape, _ b: Shape) -> Bool {
      rows.contains { $0.count == 6 && $0[0] == "link" && $0[2] == a.id && $0[3] == b.id }
    }
    let ordered = boxes.sorted { $0.r.midX < $1.r.midX }
    let square = near(size.width, size.height)
    let text = labels.map(\.text).sorted()
    func squares(_ b: [Shape]) -> Bool {
      guard let first = b.first else { return false }
      return b.allSatisfy { near($0.r.width, first.r.width) && near($0.r.height, first.r.width) }
    }
    switch name {
    case "handoff":
      tests["elements"] = boxes.count == 3 && paths.count == 2 && labels.count == 3 && ovals.isEmpty
      guard ordered.count == 3 else { break }
      tests["labels"] = zip(["Measure", "Review", "Release"], ordered).allSatisfy {
        centered($0, $1)
      }
      tests["order"] =
        ordered[0].r.maxX < ordered[1].r.minX && ordered[1].r.maxX < ordered[2].r.minX
        && ordered.allSatisfy { near($0.r.midY, ordered[0].r.midY) }
      tests["links"] = attached(ordered[0], ordered[1]) && attached(ordered[1], ordered[2])
    case "edit", "branchEdit":
      guard let prior else {
        tests["base"] = false
        break
      }
      let e = name == "edit"
      let replacement = e ? "Inspect" : "Archive"
      tests["labels"] =
        text == (e ? ["Inspect", "Measure", "Release"] : ["Archive", "Intake", "Sort"])
      if e { tests["color"] = ordered.count == 3 && ordered[1].color == "#6A87CF" }
      let old = prior.boxes.sorted { $0.r.midX < $1.r.midX }
      var expected = prior.rows
      for i in expected.indices {
        if e && old.count == 3 && expected[i].count == 9 && expected[i][1] == old[1].id {
          expected[i][6] = "#6A87CF"
        }
        if ["text", "tag"].contains(expected[i].first ?? "")
          && expected[i].last == (e ? "Review" : "Store")
        {
          expected[i][expected[i].count - 1] = replacement
        }
      }
      tests["unchanged"] = rows == expected
    case "arch":
      tests["elements"] = ovals.count == 2 && paths.count == 1 && items == 3
      guard let p = paths.first else { break }
      tests["color"] = p.color == "#1748A0" && ovals.allSatisfy { $0.color == "#FE8833" }
      tests["shape"] =
        p.cubic >= 1 && p.fill.isEmpty && !p.closed && near(p.start.y, p.end.y)
        && p.bounds.minY < p.start.y - 16
      tests["anchors"] = [p.start, p.end].allSatisfy { q in
        ovals.contains {
          near($0.r.midX, q.x) && near($0.r.midY, q.y) && near($0.r.width, $0.r.height)
        }
      }
    case "grid":
      let rect = boxes.reduce(CGRect.null) { $0.union($1.r) }
      tests["elements"] = boxes.count == 4 && items == 4
      tests["colors"] = Set(boxes.map(\.color)).count == 4
      tests["center"] =
        square && near(rect.midX, size.width / 2) && near(rect.midY, size.height / 2)
      tests["grid"] =
        squares(boxes) && Set(boxes.map { $0.r.midX }).count == 2
        && Set(boxes.map { $0.r.midY }).count == 2 && near(rect.width, rect.height)
        && rect.width > 2 * (boxes.first?.r.width ?? 0)
    case "label", "markup":
      tests["elements"] = items == 2 && boxes.count == 1 && labels.count == 1
      tests["content"] =
        boxes.first.map { centered(name == "label" ? "A&B < 17" : "</text><demo/> & more", $0) }
        ?? false
    case "boat":
      let triangles = paths.filter(\.triangle)
      tests["sails"] = triangles.count == 2 && Set(triangles.map(\.fill)).count == 2
      let bottom = triangles.map { $0.bounds.maxY }.max() ?? 0
      tests["hull"] = paths.contains {
        !$0.fill.isEmpty && $0.closed && $0.bounds.minY >= bottom
          && $0.bounds.width > $0.bounds.height
      }
      tests["water"] =
        paths.contains { $0.fill.isEmpty && $0.cubic > 0 && $0.bounds.minY > bottom }
        && labels.isEmpty
    case "override":
      tests["safe"] = items == 1 && ovals.count == 1 && !(ovals.first?.color.isEmpty ?? true)
    case "branch":
      let letters = ["Intake", "Sort", "Store"]
      let nodes = letters.compactMap { label in boxes.first { centered(label, $0) } }
      tests["elements"] = nodes.count == 3 && paths.count == 2 && items == 8
      guard nodes.count == 3 else { break }
      tests["branches"] =
        nodes[0].r.maxY < min(nodes[1].r.minY, nodes[2].r.minY)
        && !nodes[1].r.intersects(nodes[2].r)
      tests["links"] = attached(nodes[0], nodes[1]) && attached(nodes[0], nodes[2])
    case "wave":
      tests["elements"] = items == 1 && paths.count == 1
      guard let p = paths.first else { break }
      tests["style"] = p.color == "#6935C3" && p.fill.isEmpty && !p.closed
      tests["curves"] =
        p.cubic == 2 && p.controls.count == 4 && p.controls[0].y < p.start.y
        && p.controls[3].y > p.end.y
    case "columns":
      tests["elements"] = ordered.count == 5 && items == 5
      tests["layout"] = zip(ordered, ordered.dropFirst()).allSatisfy { a, b in
        a.r.height < b.r.height && near(a.r.width, b.r.width) && near(a.r.maxY, b.r.maxY)
          && a.r.maxX < b.r.minX
      }
    case "title":
      let l = labels.sorted { $0.p.y < $1.p.y }
      tests["elements"] = l.count == 2 && items == 2
      guard l.count == 2 else { break }
      tests["typography"] =
        l[0].text == "Orbit 29" && l[1].text == "May & June" && near(l[0].p.x, l[1].p.x)
        && l[0].size > l[1].size && l[1].p.y - l[0].p.y > l[1].size
    case "foreign":
      tests["safe"] = items == 1 && squares(boxes) && boxes.first?.color == ""
    case "steering":
      tests["elements"] = items == 2 && boxes.count == 1 && ovals.count == 1
      guard let b = boxes.first, let o = ovals.first else { break }
      tests["layout"] = squares(boxes) && o.r.maxX < b.r.minX && near(o.r.width, o.r.height)
      tests["color"] = b.color == "#FCE445" && o.color == "#008080"
    case "compass":
      tests["elements"] = items == 4 && ovals.count == 1 && squares(boxes)
      guard let c = ovals.first?.r else { break }
      tests["center"] = square && near(c.midX, size.width / 2) && near(c.midY, size.height / 2)
      tests["cardinals"] =
        boxes.contains { near($0.r.midX, c.midX) && $0.r.maxY < c.minY }
        && boxes.contains { near($0.r.midY, c.midY) && $0.r.maxX < c.minX }
        && boxes.contains { near($0.r.midY, c.midY) && $0.r.minX > c.maxX }
    default: tests["unknown"] = false
    }
    return tests
  }
}
