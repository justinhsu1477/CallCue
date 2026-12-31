import CallCueCore
import Foundation
import OSLog
import Observation

/// Finds the lines of a finished call that matter, once the user asks for them, and keeps them in
/// memory only (ADR-0007).
///
/// It belongs to the words it was made from and is discarded together with them.
@MainActor
@Observable
final class CallSummary {
    /// The parts of the call that have lines to show so far, in call order.
    private(set) var parts: [KeyLines] = []
    /// Whether the model picked any of the lines so far. Those it could not read are listed too, and
    /// must not be called picked when there are no others.
    var hasPicks: Bool { parts.contains(where: \.hasPicks) }
    private(set) var isPicking = false
    /// Why there are no lines, after the user asked for them.
    private(set) var problem: String?

    /// Answers with the positions of the lines that matter in one window, or nil when the model
    /// could not read it. `App` connects it to the model.
    typealias Pick = (KeyLines.Window, Transcript) async throws -> [Int]?

    private let pick: Pick
    private let logger = Logger(subsystem: "CallCue", category: "summary")
    private let clock = ContinuousClock()
    private var work: Task<Void, Never>?

    init(pick: @escaping Pick) {
        self.pick = pick
    }

    /// Does nothing while it works or when the lines are already there.
    ///
    /// - Parameter words: Returns the parts of the call once all words have arrived.
    func start(with words: @escaping () async -> [Transcript]) {
        guard !isPicking, parts.isEmpty else { return }
        isPicking = true
        problem = nil
        work = Task {
            let problem: String?
            do {
                problem = try await pickLines(from: words)
            } catch {
                logger.notice("Summary ended early")
                problem = error.localizedDescription
            }
            // After `discard()` this run must not touch anything, because another may have begun.
            guard !Task.isCancelled else { return }
            if problem != nil { parts = [] }
            self.problem = problem
            isPicking = false
        }
    }

    /// Forgets the lines and stops looking for them.
    func discard() {
        work?.cancel()
        work = nil
        parts = []
        isPicking = false
        problem = nil
    }

    /// - Returns: Why there is nothing to show, or nil when `parts` has lines.
    private func pickLines(from words: () async -> [Transcript]) async throws -> String? {
        let start = clock.now
        var windows = 0
        var unread = 0
        let calls = await words()
        try Task.checkCancellation()
        for call in calls {
            var part = KeyLines(call.withWholeSentences)
            let position = parts.count
            while let window = part.nextWindow {
                let picks = try await pick(window, part.transcript)
                // The words may have been deleted while the model was reading them.
                try Task.checkCancellation()
                part.add(picks)
                windows += 1
                if picks == nil { unread += 1 }
                if !part.shown.isEmpty { parts[position...] = [part] }
            }
        }
        logger.notice(
            """
            Summary: windows \(windows), not read \(unread), \
            lines \(self.parts.reduce(0) { $0 + $1.shown.count }), \
            seconds \((self.clock.now - start) / .seconds(1), format: .fixed(precision: 1))
            """)
        guard parts.isEmpty else { return nil }
        return windows > 0 && unread == windows
            ? "本地模型讀不了這通，所以沒有挑出句子。" : "AI 在這通沒有挑出重要的句子。"
    }
}
