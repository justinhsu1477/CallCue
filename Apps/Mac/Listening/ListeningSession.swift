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
        var problem: String?
    }

    private(set) var isListening = false
    private(set) var transcript = Transcript()
    private(set) var channels: [Speaker: Channel] = [:]

    private let source: CallSource
    private let logger = Logger(subsystem: "CallCue", category: "listening")
    private var captures: [any Capture] = []
    private var work: Task<Void, Never>?
    /// Recognition outlives listening by a moment. Words from any other run are dropped.
    private var currentRun = 0

    init(source: CallSource) {
        self.source = source
    }

    func start() {
        guard !isListening else { return }
        isListening = true
        currentRun += 1
        transcript = Transcript()
        let hearsUser = source == .line
        channels = [.other: Channel()]
        if hearsUser { channels[.user] = Channel() }
        logger.info("Listening started")
        work = Task {
            // The two sides are independent: one failing must not silence the other.
            async let other: Void = listen(to: .other) { [source] in
                let processes = try source.audioProcesses()
                guard !processes.isEmpty else { throw ListeningError.sourceNotRunning }
                return try ProcessTapCapture(processes: processes)
            }
            if hearsUser {
                await listen(to: .user) {
                    try await MicrophoneCapture.requestAccess()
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
        for capture in captures { capture.stop() }
        captures = []
        logger.info("Listening stopped")
    }

    /// Stops and forgets everything heard, including words still being recognized.
    func discard() {
        stop()
        clearTranscript()
    }

    func clearTranscript() {
        if !isListening {
            // The last words may still be on their way. Drop them too.
            currentRun += 1
            work?.cancel()
            for speaker in channels.keys { channels[speaker]?.peak = 0 }
        }
        transcript = Transcript()
    }

    /// Waits for the last words after listening stops.
    func waitUntilFinished() async {
        await work?.value
    }

    private func listen(
        to speaker: Speaker, open: () async throws -> any Capture
    ) async {
        let run = currentRun
        do {
            let capture = try await open()
            defer { capture.stop() }
            // The call may have ended while a permission prompt was open.
            guard isListening, run == currentRun else { return }
            captures.append(capture)
            try await SpeechPipeline.run(audio: capture.audio) { [weak self] peak, seconds in
                await self?.updateLevel(of: speaker, peak: peak, seconds: seconds, in: run)
            } onUpdate: { [weak self] update in
                await self?.add(update, from: speaker, in: run)
            }
        } catch {
            if run == currentRun {
                channels[speaker]?.problem = error.localizedDescription
            }
            logger.error("Capture or recognition failed: \(type(of: error), privacy: .public)")
        }
        if run == currentRun { channels[speaker]?.peak = 0 }
    }

    private func updateLevel(
        of speaker: Speaker, peak: Float, seconds: Double, in run: Int
    ) {
        guard run == currentRun else { return }
        channels[speaker]?.peak = peak
        channels[speaker]?.watch.add(peak: peak, seconds: seconds)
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
