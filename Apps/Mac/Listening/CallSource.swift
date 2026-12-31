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

    /// The Core Audio objects for the source's processes. Empty when it is not running.
    func audioProcesses() throws -> [AudioObjectID] {
        try Self.allProcesses().filter { process in
            try Self.readUnlessGone(process) {
                switch self {
                case .line:
                    try process.readString(kAudioProcessPropertyBundleID)
                        .hasPrefix(Self.lineBundlePrefix)
                case .process(let pid):
                    try process.read(kAudioProcessPropertyPID, initial: pid_t(-1)) == pid
                }
            } ?? false
        }
    }

    /// Throws when a running process could not be read, because not knowing is not silence.
    func activity() throws -> CallActivity {
        try audioProcesses().reduce(into: CallActivity.none) { activity, process in
            try Self.readUnlessGone(process) {
                let input = try process.read(
                    kAudioProcessPropertyIsRunningInput, initial: UInt32(0))
                let output = try process.read(
                    kAudioProcessPropertyIsRunningOutput, initial: UInt32(0))
                activity.usesMicrophone = activity.usesMicrophone || input == 1
                activity.playsAudio = activity.playsAudio || output == 1
            }
        }
    }

    private static func allProcesses() throws -> [AudioObjectID] {
        try AudioObjectID.system.readObjects(kAudioHardwarePropertyProcessObjectList)
    }

    /// Returns nil when the process exited after it was listed. Any other failure is thrown.
    @discardableResult
    private static func readUnlessGone<Value>(
        _ process: AudioObjectID, _ read: () throws -> Value
    ) throws -> Value? {
        do {
            return try read()
        } catch {
            guard try allProcesses().contains(process) else { return nil }
            throw error
        }
    }
}
