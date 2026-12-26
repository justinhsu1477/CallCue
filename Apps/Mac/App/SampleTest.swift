import AppKit
import CallCueCore

/// Runs every sample conversation through the open app and prints the suggestions.
///
/// It never listens and never adds an event. Everything it prints about a call was invented.
struct SampleTest {
    /// Expects `--sample-test`. Returns nil when the flag is absent.
    init?(arguments: [String]) {
        guard arguments.contains("--sample-test") else { return nil }
    }

    @MainActor
    func run(_ desk: SuggestionDesk) async {
        let samples = desk.pending.suggestions.filter { $0.sampleID != nil }
        print("pending samples from the last launch = \(samples.count)")
        for sample in SampleCall.all {
            desk.review(sample)
            while case .finding = desk.reviews[sample.id] {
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
        }
        NSApp.terminate(nil)
    }

    private func show(_ plan: Plan) {
        let time = plan.time.map { time in
            time.hours.map { PlanTime.label(hour: $0, minute: time.minute) }
                .joined(separator: " or ")
        }
        print(
            plan.title, "|", plan.day.formatted(date: .numeric, time: .omitted), "|",
            terminator: " ")
        print(time ?? "all day", "|", plan.place ?? "no place", "|", plan.quote)
    }
}
