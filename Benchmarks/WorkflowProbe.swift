import Foundation

/// Compare the local parser with the same display names on any branch. No app lookup or execution.
@main struct WorkflowProbe {
    static func main() throws {
        let data = try String(contentsOfFile: "Benchmarks/Workflows/apps.tsv", encoding: .utf8)
        let lines = data.split(separator: "\n")
        precondition(lines.first?.hasPrefix("app\tname\t") == true)
        for (prefix, expected) in [("Open ", "open"), ("Switch to ", "switch")] {
            var outcomes = [String: [String]]()
            for line in lines.dropFirst() {
                let name = String(line.split(separator: "\t")[1])
                let steps = Local.commands(prefix + name) ?? []
                let outcome: String
                if steps.count != 1 { outcome = steps.isEmpty ? "unparsed" : "multiple" }
                else if steps[0].arg != name.lowercased() { outcome = "changed target" }
                else { outcome = steps[0].op }
                outcomes[outcome, default: []].append(name)
            }
            print("\(prefix)· \(outcomes[expected]?.count ?? 0)/\(lines.count - 1) expected parses")
            for key in outcomes.keys.sorted() where key != expected {
                let names = outcomes[key] ?? []
                print("  \(key) · \(names.count) · \(names.prefix(5).joined(separator: ", "))")
            }
        }
    }
}
