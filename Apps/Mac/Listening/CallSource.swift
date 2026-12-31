import CallCueCore
import CoreAudio
import Foundation

/// The app whose audio carries the other person's voice.
enum CallSource: Equatable {
    /// LINE for Mac, including its separate call process `jp.naver.line.mac.LineCall`.
    case line
    /// Any process, for trying the pipeline with synthetic speech.
    case process(pid_t)

    fileprivate static let lineBundlePrefix = "jp.naver.line.mac"
    /// LINE's helper processes, such as `LINE.MediaService`. They are not listened to.
    fileprivate static let lineServicePrefix = "LINE."

    fileprivate func matches(_ process: AudioObjectID) throws -> Bool {
        switch self {
        case .line:
            try process.readString(kAudioProcessPropertyBundleID).hasPrefix(Self.lineBundlePrefix)
        case .process(let pid):
            try process.read(kAudioProcessPropertyPID, initial: pid_t(-1)) == pid
        }
    }
}

/// Finds the source's processes and remembers them, so that an unrelated app that cannot be read
/// does not get in the way.
@MainActor
final class SourceProcesses {
    let source: CallSource
    private var known: Set<AudioObjectID> = []
    /// What each of LINE's processes does with sound, by bundle ID, also those not listened to.
    private(set) var lineStates: [String: CallActivity] = [:]

    init(source: CallSource) {
        self.source = source
    }

    /// The Core Audio objects for the source's processes. Empty when it is not running.
    ///
    /// Throws when a known process is running but could not be read.
    func current() throws -> [AudioObjectID] {
        let running = try Self.allRunning()
        known.formIntersection(running)
        return try running.filter { process in
            do {
                let matches = try source.matches(process)
                if matches { known.insert(process) } else { known.remove(process) }
                return matches
            } catch {
                guard known.contains(process), try Self.isRunning(process) else { return false }
                throw error
            }
        }
    }

    /// Throws when a known process could not be read, because not knowing is not silence.
    func activity() throws -> CallActivity {
        try current().reduce(into: CallActivity.none) { activity, process in
            do {
                let state = try Self.activity(of: process)
                activity.usesMicrophone = activity.usesMicrophone || state.usesMicrophone
                activity.playsAudio = activity.playsAudio || state.playsAudio
            } catch {
                if try Self.isRunning(process) { throw error }
            }
        }
    }

    /// For the log and for hints only, so whatever cannot be read is left out.
    func readLineStates() {
        guard source == .line, let running = try? Self.allRunning() else { return }
        lineStates = running.reduce(into: [:]) { states, process in
            guard
                let name = try? process.readString(kAudioProcessPropertyBundleID),
                name.hasPrefix(CallSource.lineBundlePrefix)
                    || name.hasPrefix(CallSource.lineServicePrefix),
                let activity = try? Self.activity(of: process)
            else { return }
            states[name] = activity
        }
    }

    /// LINE's processes that play sound CallCue does not listen to.
    var unheardPlayers: [String] {
        lineStates.filter { !$0.key.hasPrefix(CallSource.lineBundlePrefix) && $0.value.playsAudio }
            .keys.sorted()
    }

    private static func activity(of process: AudioObjectID) throws -> CallActivity {
        let input = try process.read(kAudioProcessPropertyIsRunningInput, initial: UInt32(0))
        let output = try process.read(kAudioProcessPropertyIsRunningOutput, initial: UInt32(0))
        return CallActivity(usesMicrophone: input == 1, playsAudio: output == 1)
    }

    private static func allRunning() throws -> [AudioObjectID] {
        try AudioObjectID.system.readObjects(kAudioHardwarePropertyProcessObjectList)
    }

    /// False when the process exited after it was listed.
    private static func isRunning(_ process: AudioObjectID) throws -> Bool {
        try allRunning().contains(process)
    }
}
