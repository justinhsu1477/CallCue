import CallCueCore
import Foundation
import OSLog

/// Why listening ended.
enum StopReason: String {
    case callEnded = "call ended"
    case callUnconfirmed = "call state unknown for too long"
    case declined = "declined by the user"
    case stoppedByUser = "stopped by the user"
}

extension Error {
    /// What the log may say about an error. Never its message, which could quote the call.
    var logDescription: String {
        if let error = self as? AudioError { return "\(error.step), status \(error.status)" }
        let error = self as NSError
        return "\(type(of: self)), \(error.domain) \(error.code)"
    }
}

/// Counts what happened during one run of listening. Numbers only, never words.
@MainActor
final class RunSummary {
    struct Side {
        var receivedSeconds = 0.0
        var audibleSeconds = 0.0
        var lines = 0
        var statedRate = 0.0
        var realRate = 0.0
        var channels = 0
        var missedAtStart: Double?
        var timesLost = 0

        mutating func add(_ sound: SpeechPipeline.Sound) {
            receivedSeconds += sound.seconds
            if sound.peak > 0.003 { audibleSeconds += sound.seconds }
            if let rate = sound.rate { realRate = rate }
            channels = sound.channels
        }
    }

    var sides: [Speaker: Side] = [:]

    func write(to logger: Logger, run: Int) {
        for speaker in [Speaker.other, .user] {
            guard let side = sides[speaker] else { continue }
            logger.notice(
                """
                Summary of run \(run), \(speaker.logName, privacy: .public): \
                received \(side.receivedSeconds, format: .fixed(precision: 1)) s, \
                audible \(side.audibleSeconds, format: .fixed(precision: 1)) s, \
                lines \(side.lines), stated rate \(Int(side.statedRate)), \
                real rate \(Int(side.realRate)), channels \(side.channels), \
                missed at start \(side.missedAtStart ?? -1, format: .fixed(precision: 1)) s, \
                times lost \(side.timesLost)
                """)
        }
    }
}

extension Speaker {
    var logName: String {
        switch self {
        case .user: "user"
        case .other: "other"
        }
    }
}
