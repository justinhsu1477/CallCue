import CallCueCore
import Foundation
import OSLog
import Observation

/// Listens to both sides of a call and keeps the words in memory only.
///
/// Opens the microphone only for a LINE call. The self-test source must never hear the user.
@MainActor
@Observable
final class ListeningSession {
    /// How well one side can be followed right now.
    enum Hearing: Equatable {
        /// No sound has arrived yet since the side was opened.
        case opening
        case heard
        /// Capture stopped for this reason and will be tried again.
        case lost(String)
        case silent
        /// There is sound, but no words come out of it.
        case wordless
    }

    struct Channel {
        /// Whether sound is arriving, even if it is silent.
        var isOpen = false
        var peak: Float = 0
        var watch = SignalWatch()
        /// Why this side is not being heard right now.
        var problem: String?
        /// Whether this side was heard during this run before capture was opened again. `watch`
        /// covers only the time since.
        var wasHeardBefore = false
        /// Seconds between the start of listening and the first capture of this side.
        var missedAtStart = 0.0

        var hearing: Hearing {
            if let problem { return .lost(problem) }
            if watch.looksDead { return .silent }
            if watch.lacksWords { return .wordless }
            return isOpen ? .heard : .opening
        }
    }

    /// Whether sound can be turned into text. Nothing is captured until it is `ready`.
    enum Recognition: Equatable {
        case preparing
        case ready
        /// Not ready yet, for a reason that may pass, such as a failed download.
        case retrying(String)
        /// Will not work during this run.
        case unavailable(String)
    }

    private(set) var isListening = false
    private(set) var transcript = CallTranscript()
    private(set) var channels: [Speaker: Channel] = [:]
    private(set) var recognition: Recognition = .preparing
    /// LINE's processes that play sound CallCue does not listen to.
    private(set) var unheardPlayers: [String] = []
    /// Called when listening starts again and when the words are deleted. What was made from the
    /// words does not fit them any more then.
    @ObservationIgnored var onWordsOutdated: () -> Void = {}

    private let processes: SourceProcesses
    private let logger = Logger(subsystem: "CallCue", category: "listening")
    private var captures: [Speaker: any Capture] = [:]
    private var work: Task<Void, Never>?
    /// Recognition outlives listening by a moment. Words from any other run are dropped.
    private var currentRun = 0
    /// Runs that may still deliver words, also after listening stopped.
    private var unfinishedRuns = 0
    /// Counts how often the text was cleared, so that words from before can be told apart.
    private var clears = 0
    private var clearedAt = -Double.infinity

    init(processes: SourceProcesses) {
        self.processes = processes
    }

    /// - Parameter inSameCall: Keeps the words from before, however long ago listening stopped.
    func start(inSameCall: Bool = false) {
        guard !isListening else { return }
        onWordsOutdated()
        isListening = true
        currentRun += 1
        let run = currentRun
        let origin = HostClock.now
        transcript.start(run, at: .now, inSameCall: inSameCall)
        recognition = .preparing
        unheardPlayers = []
        let summary = RunSummary()
        let hearsUser = processes.source == .line
        channels = [.other: Channel()]
        if hearsUser { channels[.user] = Channel() }
        logger.notice(
            "Listening started, run \(run), parts of text: \(self.transcript.parts.count)")
        unfinishedRuns += 1
        work = Task {
            defer {
                summary.write(to: logger, run: run)
                unfinishedRuns -= 1
            }
            guard let speech = await prepareRecognition(in: run) else { return }
            // The two sides are independent: one failing must not silence the other.
            async let other: Void = listen(
                to: .other, in: run, since: origin, with: speech, summary: summary
            ) { [processes] in
                let running = try await processes.current()
                guard !running.isEmpty else { throw ListeningError.sourceNotRunning }
                return try ProcessTapCapture(processes: running)
            }
            if hearsUser {
                await listen(
                    to: .user, in: run, since: origin, with: speech, summary: summary
                ) {
                    try await MicrophoneCapture.requestAccess()
                    // The call may have ended while a permission prompt was open.
                    guard isActive(run) else { throw CancellationError() }
                    return try MicrophoneCapture()
                }
            }
            await other
        }
    }

    /// Ends the captures. Recognition then finishes the last words on its own.
    func stop(because reason: StopReason) {
        guard isListening else { return }
        isListening = false
        for capture in captures.values { capture.stop() }
        captures = [:]
        transcript.end(at: .now)
        logger.notice(
            "Listening stopped, run \(self.currentRun): \(reason.rawValue, privacy: .public)")
    }

    /// Stops and forgets everything heard, including words still being recognized and the text from
    /// before a short gap.
    func discard() {
        stop(because: .declined)
        clearTranscript()
        channels = [:]
    }

    func clearTranscript() {
        onWordsOutdated()
        if !isListening {
            // The last words may still be on their way. Drop them too.
            currentRun += 1
            work?.cancel()
            for speaker in channels.keys { channels[speaker]?.peak = 0 }
        }
        for speaker in channels.keys { channels[speaker]?.missedAtStart = 0 }
        clears += 1
        clearedAt = HostClock.now
        transcript.clear()
    }

    /// Waits for the last words after listening stops.
    func waitUntilFinished() async {
        await work?.value
    }

    /// The parts of the call with the words that arrive just after listening stops. An open
    /// permission prompt can hold the run up, so this does not wait for long.
    func finishedParts() async -> [Transcript] {
        let end = HostClock.now + 10
        while unfinishedRuns > 0, HostClock.now < end, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return transcript.parts.map(\.transcript)
    }

    private func isActive(_ run: Int) -> Bool { isListening && run == currentRun }

    /// - Returns: Nil when the run ended first or recognition cannot work on this Mac.
    private func prepareRecognition(in run: Int) async -> SpeechPipeline.Setup? {
        while isActive(run) {
            do {
                let setup = try await SpeechPipeline.prepare()
                guard isActive(run) else { break }
                recognition = .ready
                return setup
            } catch {
                logger.error("Recognition not ready: \(error.logDescription, privacy: .public)")
                guard isActive(run) else { break }
                if error is SpeechError {
                    recognition = .unavailable(error.localizedDescription)
                    return nil
                }
                recognition = .retrying(error.localizedDescription)
                await wait(5, in: run)
            }
        }
        return nil
    }

    private func wait(_ seconds: Double, in run: Int) async {
        let end = HostClock.now + seconds
        while isActive(run), HostClock.now < end {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Keeps one side open until the run ends, opening it again whenever it is lost.
    private func listen(
        to speaker: Speaker, in run: Int, since origin: Double, with speech: SpeechPipeline.Setup,
        summary: RunSummary, open: () async throws -> any Capture
    ) async {
        var recovery = CaptureRecovery()
        var wasOpened = false
        var lastFailure: String?
        var device: CaptureDevice?
        var doubtedRates: [Double] = []
        var expectedRate: Double?
        summary.sides[speaker] = RunSummary.Side()
        while isActive(run) {
            var isOpen = false
            do {
                let capture = try await open()
                defer { capture.stop() }
                guard isActive(run) else { break }
                captures[speaker] = capture
                summary.sides[speaker]?.statedRate = capture.statedRate
                if capture.device != device {
                    doubtedRates = []
                    expectedRate = nil
                }
                device = capture.device
                if !wasOpened {
                    let missed = HostClock.now - origin
                    channels[speaker]?.missedAtStart = missed
                    summary.sides[speaker]?.missedAtStart = missed
                }
                logger.notice(
                    """
                    Capture \(wasOpened ? "reopened" : "opened", privacy: .public), run \(run), \
                    \(speaker.logName, privacy: .public), stated rate \(Int(capture.statedRate))
                    """)
                wasOpened = true
                isOpen = true
                lastFailure = nil
                recovery.opened(at: HostClock.now)
                let watcher = Task { [recovery] in
                    await watch(capture, of: speaker, in: run, recovery: recovery)
                }
                defer { watcher.cancel() }
                var intake = SoundIntake()
                intake.doubtedRates = doubtedRates
                intake.expectedRate = expectedRate
                var ending: SpeechPipeline.Ending
                repeat {
                    let clears = clears
                    intake.notBefore = clearedAt
                    ending = try await SpeechPipeline.run(
                        speech, audio: capture.sink.audio, origin: origin, intake: intake
                    ) { [weak self] sound in
                        await self?.add(sound, from: speaker, in: run, to: summary)
                        return await self?.clears == clears
                    } onUpdate: { [weak self] update in
                        await self?.add(update, from: speaker, in: run, after: clears, to: summary)
                    }
                    if case .textCleared(let next) = ending { intake = next }
                } while ending.isTextCleared
                if case .rateChanged(let before, let after) = ending {
                    doubtedRates.append(before)
                    expectedRate = after
                    if isActive(run) { lose(speaker, because: "聲音的取樣率變了。") }
                }
            } catch {
                if run == currentRun, !(error is CancellationError) {
                    lose(speaker, because: error.localizedDescription)
                }
                // Without a microphone this fails every few seconds. Once in the log is enough.
                if error.logDescription != lastFailure {
                    lastFailure = error.logDescription
                    logger.error(
                        """
                        Capture or recognition failed, run \(run), \
                        \(speaker.logName, privacy: .public): \
                        \(error.logDescription, privacy: .public)
                        """)
                }
            }
            if isOpen, isActive(run) { summary.sides[speaker]?.timesLost += 1 }
            await wait(recovery.failed(at: HostClock.now), in: run)
            if isActive(run), let watch = channels[speaker]?.watch {
                if watch.hasHeardSound { channels[speaker]?.wasHeardBefore = true }
                channels[speaker]?.watch = SignalWatch()
            }
        }
        if run == currentRun { channels[speaker]?.peak = 0 }
    }

    /// Ends a capture that stopped working. Its device may have changed without any error, so the
    /// only signs are a different default device or sound no longer arriving.
    private func watch(
        _ capture: any Capture, of speaker: Speaker, in run: Int, recovery: CaptureRecovery
    ) async {
        while !Task.isCancelled, isActive(run) {
            if speaker == .other, unheardPlayers != processes.unheardPlayers {
                unheardPlayers = processes.unheardPlayers
            }
            let deviceChanged = !capture.isOnCurrentDevice
            if deviceChanged
                || recovery.isStalled(lastSound: capture.sink.lastSound, now: HostClock.now)
            {
                logger.error(
                    "\(deviceChanged ? "Device or format changed" : "No sound arriving", privacy: .public)"
                )
                lose(speaker, because: "收音裝置有變動，或沒有回應。")
                capture.stop()
                return
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private func lose(_ speaker: Speaker, because problem: String) {
        if captures.removeValue(forKey: speaker) != nil {
            logger.error(
                "Capture lost, run \(self.currentRun), \(speaker.logName, privacy: .public)")
        }
        channels[speaker]?.isOpen = false
        channels[speaker]?.peak = 0
        channels[speaker]?.problem = problem
    }

    private func add(
        _ sound: SpeechPipeline.Sound, from speaker: Speaker, in run: Int, to summary: RunSummary
    ) {
        if let rate = sound.rate, let before = summary.sides[speaker]?.realRate, rate != before {
            logger.notice(
                """
                Real rate, run \(run), \(speaker.logName, privacy: .public): \
                from \(Int(before)) to \(Int(rate))
                """)
        }
        summary.sides[speaker]?.add(sound)
        guard run == currentRun else { return }
        channels[speaker]?.watch.add(peak: sound.peak, seconds: sound.seconds)
        // Sound captured before a loss can still arrive here. It does not mean the side is back.
        guard captures[speaker] != nil else { return }
        channels[speaker]?.peak = sound.peak
        channels[speaker]?.problem = nil
        channels[speaker]?.isOpen = true
    }

    private func add(
        _ update: SpeechPipeline.Update, from speaker: Speaker, in run: Int,
        after clears: Int, to summary: RunSummary
    ) {
        guard clears == self.clears else { return }
        // Recognition can also deliver a full stop on its own.
        let hasWords = update.text.contains { $0.isLetter || $0.isNumber }
        if update.isFinal, hasWords { summary.sides[speaker]?.lines += 1 }
        // Words can still belong to a run from before a short gap.
        transcript.add(
            .init(speaker: speaker, start: update.start, text: update.text),
            isFinal: update.isFinal, to: run)
        guard run == currentRun, hasWords else { return }
        channels[speaker]?.watch.addWords()
    }
}

enum ListeningError: LocalizedError {
    case sourceNotRunning

    var errorDescription: String? { "找不到要聽的 App。請先打開 LINE。" }
}
