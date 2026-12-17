import Foundation

@main @MainActor struct Trial {
  static func main() async throws {
    guard CommandLine.arguments.dropFirst() == ["--run-paid"] else {
      guard CommandLine.arguments.count == 1 else { exit(2) }
      // Use handcrafted starting states to check the renderer and rubric offline.
      for (name, rubric) in [("edit", "handoff"), ("branchEdit", "branch")] {
        let seed = try Drawing(Synthetic.seeds[name]!)
        let results = try Features(seed).score(rubric)
        guard results.values.allSatisfy({ $0 }) else { exit(1) }
      }
      print(
        "Drawing score checks passed. Use --run-paid to request up to 32 text-only generations.")
      return
    }
    guard modelID == "deepseek/deepseek-v4.1-flash-1214",
      Router.endpoint.absoluteString == "https://openrouter.ai/api/v1/chat/completions"
    else { exit(2) }
    print("Case, result, elapsed ms, retries, cumulative requests, reported USD and unmet checks")
    var failed = 0
    var latest: Drawing?
    var requests = 0
    var total = 0.0
    for entry in Synthetic.initial + Synthetic.held {
      let previous = try entry.edits ? latest ?? Drawing(Synthetic.seeds[entry.id]!) : nil
      latest = nil
      let start = clockMS()
      var retries = 0
      var status = "unrendered"
      var errors = [String]()
      do {
        let next = try await entry.request.generate(previous: previous) { prompt, retry in
          guard requests < 32, total < 0.65, prompt.utf8.count < 11000 else { exit(5) }
          // Reserve one unknown charge if a transport error prevents usage accounting.
          requests += 1
          var settled = false
          defer { if !settled { total += 0.05 } }
          if retry { retries += 1 }
          var reply = DrawingReply()
          var price: Double?
          var rejected = false
          for try await update in Router.stream(
            prompt: prompt, images: [], fast: true, mode: .drawing)
          {
            if let cost = update.cost, cost.isFinite, cost >= 0 { price = cost }
            if let step = update.step { do { try reply.accept(step) } catch { rejected = true } }
          }
          guard let price else {
            print("Incomplete accounting")
            exit(3)
          }
          total += price
          settled = true
          if rejected { throw CancellationError() }
          return reply
        }
        latest = next
        let feature = try Features(next)
        let tests = feature.score(entry.id, prior: try previous.map(Features.init))
        let xml = String(decoding: next.svg, as: UTF8.self)
        guard !xml.contains("<script"), !xml.contains("<image"), !xml.contains(" href=") else {
          exit(4)
        }
        errors = tests.filter { !$0.value }.keys.sorted()
        status = errors.isEmpty ? "pass" : "geometry"
      } catch {}
      if status != "pass" { failed += 1 }
      print(entry.id, status, Int(clockMS() - start), retries, requests, total, errors)
      fflush(stdout)
    }
    if failed > 0 { exit(1) }
  }
}
