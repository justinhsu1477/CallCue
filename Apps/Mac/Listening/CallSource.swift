import CallCueCore
import CoreAudio
import Foundation

/// The app whose audio carries the other person's voice.
enum CallSource: Equatable {
    /// LINE for Mac, including its separate call process `jp.naver.line.mac.LineCall`.
    case line
    /// Any process, for trying the pipeline with synthetic speech.
    case process(pid_t)

    private static let lineBundlePrefix = "jp.naver.line.mac"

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
                let input = try process.read(
                    kAudioProcessPropertyIsRunningInput, initial: UInt32(0))
                let output = try process.read(
                    kAudioProcessPropertyIsRunningOutput, initial: UInt32(0))
                activity.usesMicrophone = activity.usesMicrophone || input == 1
                activity.playsAudio = activity.playsAudio || output == 1
            } catch {
                if try Self.isRunning(process) { throw error }
            }
        }
    }

    private static func allRunning() throws -> [AudioObjectID] {
        try AudioObjectID.system.readObjects(kAudioHardwarePropertyProcessObjectList)
    }

    /// False when the process exited after it was listed.
    private static func isRunning(_ process: AudioObjectID) throws -> Bool {
        try allRunning().contains(process)
    }
}
