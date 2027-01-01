import Foundation

/// Time that moves on only when nobody has anything left to do. So minutes pass in seconds, and a
/// busy Mac makes a replay slower but never different.
///
/// All work is done on the main thread, one piece after the other, because several threads would do
/// it in another order every time. That is also why nothing in this program needs a lock.
public enum PretendClock {
    /// Twentieths of a second since the program began. Whole numbers, so that nothing is rounded.
    nonisolated(unsafe) public private(set) static var ticks = 0
    public static var now: Double { Double(ticks) / 20 }

    /// The program ends when time stands still for so many real seconds, because then it hangs.
    private static let patience: UInt32 = 20

    private struct Sleeper {
        let id: Int
        let wakes: Int
        let continuation: CheckedContinuation<Void, any Error>
    }
    nonisolated(unsafe) private static var sleepers: [Sleeper] = []
    nonisolated(unsafe) private static var lastID = 0

    public static func sleep(_ seconds: Double) async throws {
        lastID += 1
        let id = lastID
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Void, any Error>) in
                let wakes = ticks + Int((seconds * 20 - 0.001).rounded(.up))
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    sleepers.append(Sleeper(id: id, wakes: wakes, continuation: continuation))
                }
            }
        } onCancel: {
            for sleeper in takeOut(where: { $0.id == id }) {
                sleeper.continuation.resume(throwing: CancellationError())
            }
        }
    }

    private static func takeOut(where isWanted: (Sleeper) -> Bool) -> [Sleeper] {
        defer { sleepers.removeAll(where: isWanted) }
        return sleepers.filter(isWanted)
    }

    /// The Swift runtime lets a program take over where work goes, but has no declared API for it.
    public static func start() {
        let hook: Hook = { job, _ in
            jobs += 1
            MainActor.shared.enqueue(job)
        }
        dlsym(dlopen(nil, 0), "swift_task_enqueueGlobal_hook")
            .assumingMemoryBound(to: Hook?.self).pointee = hook
        alarm(patience)
        waitInLine(behind: 0, quietTurns: 0)
    }

    /// Goes to the end of the line of work again and again. When nothing new has come in meanwhile,
    /// everybody sleeps, and time moves on to the next one who wakes up.
    private static func waitInLine(behind before: Int, quietTurns: Int) {
        DispatchQueue.main.async {
            let quietTurns = jobs == before ? quietTurns + 1 : 0
            if quietTurns == 3, let next = sleepers.map(\.wakes).min() {
                if next > ticks {
                    ticks = next
                    alarm(patience)
                }
                for sleeper in takeOut(where: { $0.wakes <= next }) {
                    sleeper.continuation.resume()
                }
            }
            waitInLine(behind: jobs, quietTurns: quietTurns % 3)
        }
    }
}

private typealias Original = @convention(thin) (UnownedJob) -> Void
private typealias Hook = @convention(thin) (UnownedJob, Original) -> Void
private nonisolated(unsafe) var jobs = 0
