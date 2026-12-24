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
        try AudioObjectID.system.readObjects(kAudioHardwarePropertyProcessObjectList).filter {
            // A process can exit between listing and reading it; treat it as not matching.
            switch self {
            case .line:
                (try? $0.readString(kAudioProcessPropertyBundleID))?
                    .hasPrefix(Self.lineBundlePrefix) ?? false
            case .process(let pid):
                (try? $0.read(kAudioProcessPropertyPID, initial: pid_t(-1))) == pid
            }
        }
    }

    func activity() throws -> CallActivity {
        try audioProcesses().reduce(into: CallActivity.none) { activity, process in
            let input = try? process.read(kAudioProcessPropertyIsRunningInput, initial: UInt32(0))
            let output = try? process.read(kAudioProcessPropertyIsRunningOutput, initial: UInt32(0))
            activity.usesMicrophone = activity.usesMicrophone || input == 1
            activity.playsAudio = activity.playsAudio || output == 1
        }
    }
}
