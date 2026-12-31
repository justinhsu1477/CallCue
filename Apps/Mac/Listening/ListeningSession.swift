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
    struct Channel {
        var peak: Float = 0
        var watch = SignalWatch()
        /// Why this side is not being heard right now.
        var problem: String?
        /// Whether this side was heard during this run before capture was opened again. `watch`
        /// covers only the time since.
        var wasHeardBefore = false
        /// Seconds between the start of listening and the first capture of this side.
        var missedAtStart = 0.0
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
    private(set) var transcript = Transcript()
    private(set) var channels: [Speaker: Channel] = [:]
    private(set) var recognition: Recognition = .preparing

    private let processes: SourceProcesses
    private let logger = Logger(subsystem: "CallCue", category: "listening")
    private var captures: [Speaker: any Capture] = [:]
    private var work: Task<Void, Never>?
    /// Recognition outlives listening by a moment. Words from any other run are dropped.
    private var currentRun = 0

    init(processes: SourceProcesses) {
        self.processes = processes
    }

    func start() {
        guard !isListening else { return }
        isListening = true
        currentRun += 1
        let run = currentRun
        let origin = HostClock.now
        transcript = Transcript()
        recognition = .preparing
        let hearsUser = processes.source == .line
        channels = [.other: Channel()]
        if hearsUser { channels[.user] = Channel() }
        logger.info("Listening started")
        work = Task {
            guard let speech = await prepareRecognition(in: run) else { return }
            // The two sides are independent: one failing must not silence the other.
            async let other: Void = listen(to: .other, in: run, since: origin, with: speech) {
                [processes] in
                let running = try await processes.current()
                guard !running.isEmpty else { throw ListeningError.sourceNotRunning }
                return try ProcessTapCapture(processes: running)
            }
            if hearsUser {
                await listen(to: .user, in: run, since: origin, with: speech) {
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
    func stop() {
        guard isListening else { return }
        isListening = false
        for capture in captures.values { capture.stop() }
        captures = [:]
        logger.info("Listening stopped")
    }

    /// Stops and forgets everything heard, including words still being recognized.
    func discard() {
        stop()
        clearTranscript()
        channels = [:]
    }

    func clearTranscript() {
        if !isListening {
            // The last words may still be on their way. Drop them too.
            currentRun += 1
            work?.cancel()
            for speaker in channels.keys { channels[speaker]?.peak = 0 }
        }
        for speaker in channels.keys { channels[speaker]?.missedAtStart = 0 }
        transcript = Transcript()
    }

    /// Waits for the last words after listening stops.
    func waitUntilFinished() async {
        await work?.value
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
                logger.error("Recognition not ready: \(type(of: error), privacy: .public)")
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
        open: () async throws -> any Capture
    ) async {
        var recovery = CaptureRecovery()
        var wasOpened = false
        while isActive(run) {
            do {
                let capture = try await open()
                defer { capture.stop() }
                guard isActive(run) else { break }
                captures[speaker] = capture
                if !wasOpened { channels[speaker]?.missedAtStart = HostClock.now - origin }
                wasOpened = true
                recovery.opened(at: HostClock.now)
                let watcher = Task { [recovery] in
                    await watch(capture, of: speaker, in: run, recovery: recovery)
                }
                defer { watcher.cancel() }
                try await SpeechPipeline.run(speech, audio: capture.sink.audio, origin: origin) {
                    [weak self] peak, seconds in
                    await self?.updateLevel(of: speaker, peak: peak, seconds: seconds, in: run)
                } onUpdate: { [weak self] update in
                    await self?.add(update, from: speaker, in: run)
                }
            } catch {
                if run == currentRun, !(error is CancellationError) {
                    lose(speaker, because: error.localizedDescription)
                }
                logger.error(
                    "Capture or recognition failed: \(type(of: error), privacy: .public)")
            }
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
            if !capture.isOnCurrentDevice
                || recovery.isStalled(lastSound: capture.sink.lastSound, now: HostClock.now)
            {
                logger.info("Capture lost, opening it again")
                lose(speaker, because: "收音裝置有變動，或沒有回應。")
                capture.stop()
                return
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private func lose(_ speaker: Speaker, because problem: String) {
        captures[speaker] = nil
        channels[speaker]?.peak = 0
        channels[speaker]?.problem = problem
    }

    private func updateLevel(
        of speaker: Speaker, peak: Float, seconds: Double, in run: Int
    ) {
        guard run == currentRun else { return }
        channels[speaker]?.watch.add(peak: peak, seconds: seconds)
        // Sound captured before a loss can still arrive here. It does not mean the side is back.
        guard captures[speaker] != nil else { return }
        channels[speaker]?.peak = peak
        channels[speaker]?.problem = nil
    }

    private func add(_ update: SpeechPipeline.Update, from speaker: Speaker, in run: Int) {
        guard run == currentRun else { return }
        transcript.add(
            .init(speaker: speaker, start: update.start, text: update.text),
            isFinal: update.isFinal)
    }
}

enum ListeningError: LocalizedError {
    case sourceNotRunning

    var errorDescription: String? { "找不到要聽的 App。請先打開 LINE。" }
}
