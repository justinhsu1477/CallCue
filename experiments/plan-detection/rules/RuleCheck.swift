import CallCueCore
import Foundation

/// Checks the rules in CallCueCore without the model, by giving the model's answers itself. README.md
/// says what the results mean.
@main
struct RuleCheck {
    typealias Call = (name: String, call: Exam.Call, today: PlanDay)

    static func main() async throws {
        let arguments = CommandLine.arguments.dropFirst()
        var calls: [Call] = []
        for file in arguments where !file.hasPrefix("--") {
            let url = URL(filePath: file)
            let exam = try JSONDecoder().decode(Exam.self, from: Data(contentsOf: url))
            calls += try exam.calls.map {
                ("\(url.lastPathComponent) \($0.id)", $0, try exam.today(of: $0))
            }
        }
        // With more plans, the file does not say which lines are about which.
        let withPlan = calls.filter { $0.call.plans.count == 1 }
        let findings = await inParallel(withPlan, check)
        for finding in findings.joined()
        where arguments.contains("--all") || finding.contains(/^(RED|REPAIRED)/) { print(finding) }
        let counts = ["RED", "KNOWN", "REPAIRED", "YELLOW", "ASKS"].map { kind in
            "\(kind) \(findings.joined().count { $0.hasPrefix(kind) })"
        }
        print("\(withPlan.count) calls with one plan: \(counts.joined(separator: ", "))")
        if arguments.contains("--mixed") {
            let talk = calls.filter(\.call.plans.isEmpty).flatMap(\.call.lines).map { $0[1] }
            let fine = zip(withPlan, findings).filter { !$1.contains(where: isWrong) }.map(\.0)
            await mix(Set(talk).sorted(), into: fine)
        }
        exit(findings.joined().contains { $0.hasPrefix("RED") } ? 1 : 0)
    }

    @Sendable static func check(_ call: Call) -> [String] {
        Trial(call.name, call.call, today: call.today).findings
    }

    @Sendable static func isWrong(_ finding: String) -> Bool {
        finding.hasPrefix("RED") || finding.hasPrefix("KNOWN")
    }

    /// Puts each line of the calls without a plan into twelve calls, always the same ones, before the
    /// goodbye. Most lines should change nothing.
    static func mix(_ talk: [String], into calls: [Call]) async {
        let harm = await inParallel(Array(talk.enumerated())) { index, remark in
            let wrong = (0..<12).compactMap {
                var mixed = calls[(index * 7 + $0 * 13) % calls.count]
                mixed.call.lines.insert(["對方", remark], at: max(mixed.call.lines.count - 1, 1))
                return check(mixed).first(where: isWrong)
            }
            return (remark: remark, wrong: wrong)
        }.filter { !$0.wrong.isEmpty }.sorted { $0.wrong.count > $1.wrong.count }
        for (remark, wrong) in harm { print("\(wrong.count) of 12: \(remark)\n\(wrong[0])") }
        print("\(harm.count) of \(talk.count) lines make a call wrong.")
    }

    /// In the order of the items.
    static func inParallel<Item: Sendable, Value: Sendable>(
        _ items: [Item], _ body: @escaping @Sendable (Item) -> Value
    ) async -> [Value] {
        await withTaskGroup(of: (Int, Value).self) { group in
            for (index, item) in items.enumerated() { group.addTask { (index, body(item)) } }
            return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
                .sorted { $0.key < $1.key }.map(\.value)
        }
    }
}
