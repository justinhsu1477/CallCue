import AppKit
import CallCueCore

/// Runs every sample conversation through the open app and prints the suggestions and the summary.
///
/// It never listens, never adds an event and never touches the user's pending list. Everything it prints about a call was invented.
struct SampleTest {
    /// Expects `--sample-test`. Returns nil when the flag is absent.
    init?(arguments: [String]) {
        guard arguments.contains("--sample-test") else { return nil }
    }

    @MainActor
    func run(_ desk: SuggestionDesk, _ summaries: [SampleCall.ID: CallSummary]) async {
        for sample in SampleCall.all {
            // At the same time, because the user can also press both buttons.
            desk.review(sample)
            summaries[sample.id]?.start { [sample.transcript] }
            while case .finding = desk.reviews[sample.id] {
                try? await Task.sleep(for: .milliseconds(100))
            }
            while summaries[sample.id]?.isPicking == true {
                try? await Task.sleep(for: .milliseconds(100))
            }
            print("\n[\(sample.id)]")
            switch desk.reviews[sample.id] {
            case .found(let suggestions, let undated):
                print("suggestions = \(suggestions.count), without a day = \(undated)")
                for suggestion in suggestions { show(suggestion.plan) }
            case .failed(let message): print("failed: \(message)")
            case .finding, nil: break
            }
            if let summary = summaries[sample.id] { show(summary) }
        }
        NSApp.terminate(nil)
    }

    @MainActor
    private func show(_ summary: CallSummary) {
        if let problem = summary.problem { print("summary: \(problem)") }
        for line in summary.parts.flatMap(\.groups).joined() {
            print("summary | \(line.speaker.label)：\(line.text)")
        }
    }

    private func show(_ plan: Plan) {
        let time = plan.time.map { time in
            time.options.map(\.label)
                .joined(separator: " or ")
        }
        let days = plan.days.map { "\($0.year)-\($0.month)-\($0.day)" }
        print(plan.title, "|", days.joined(separator: " or "), "|", terminator: " ")
        print(time ?? "all day", "|", plan.place ?? "no place", "|", plan.quote)
    }
}
