import AVFAudio
import CoreAudio
import Foundation

/// Captures what another app plays, which during a call is the other person's voice.
final class ProcessTapCapture: Capture {
    /// Marks the devices made here, which macOS also lists as inputs.
    static let deviceUIDPrefix = "CallCue-"

    let sink = AudioSink()

    private var outputID = AudioObjectID(kAudioObjectUnknown)
    private var tapFormat = AudioStreamBasicDescription()
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?

    init(processes: [AudioObjectID]) throws {
        do {
            try start(processes: processes)
        } catch {
            stop()
            throw error
        }
    }

    deinit { stop() }

    var isOnCurrentDevice: Bool {
        guard
            let output = try? Self.defaultOutput(),
            let format = try? tapID.read(
                kAudioTapPropertyFormat, initial: AudioStreamBasicDescription())
        else { return false }
        return output == outputID && format.mSampleRate == tapFormat.mSampleRate
            && format.mChannelsPerFrame == tapFormat.mChannelsPerFrame
    }

    private static func defaultOutput() throws -> AudioObjectID {
        try AudioObjectID.system.read(
            kAudioHardwarePropertyDefaultOutputDevice, initial: AudioObjectID(0))
    }

    private func start(processes: [AudioObjectID]) throws {
        let tap = CATapDescription(monoMixdownOfProcesses: processes)
        tap.name = "CallCue"
        tap.isPrivate = true
        tap.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(tap, &tapID), "擷取 App 聲音")

        // The aggregate device needs a real output device to drive its clock. With only a tap in
        // it, everything succeeds but the samples stay silent.
        outputID = try Self.defaultOutput()
        let outputUID = try outputID.readString(kAudioDevicePropertyDeviceUID)
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "CallCue",
            kAudioAggregateDeviceUIDKey: Self.deviceUIDPrefix + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            // Start at once instead of waiting for the app's first sound. Otherwise a quiet app
            // looks the same as a device that stopped working.
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tap.uuid.uuidString,
                    kAudioSubTapDriftCompensationKey: true,
                ]
            ],
        ]
        try check(
            AudioHardwareCreateAggregateDevice(description as CFDictionary, &deviceID), "建立收音裝置")

        tapFormat = try tapID.read(
            kAudioTapPropertyFormat, initial: AudioStreamBasicDescription())
        guard let format = AVAudioFormat(streamDescription: &tapFormat) else {
            throw AudioError(step: "讀取聲音格式", status: kAudioHardwareUnsupportedOperationError)
        }

        let queue = DispatchQueue(label: "CallCue.tap", qos: .userInitiated)
        try check(
            AudioDeviceCreateIOProcIDWithBlock(
                &ioProcID, deviceID, queue, Self.receiver(format: format, sink: sink)),
            "接收聲音")
        try check(AudioDeviceStart(deviceID, ioProcID), "開始收音")
    }

    /// Built outside any actor because Core Audio calls it on its own queue.
    private static func receiver(
        format: AVAudioFormat, sink: AudioSink
    ) -> AudioDeviceIOBlock {
        { _, input, inputTime, _, _ in
            // A headset that is both output and microphone adds its own input streams first.
            // The tap is always last.
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let tapped = buffers.last else { return }
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: tapped)
            let time = inputTime.pointee
            let hostTime = time.mFlags.contains(.hostTimeValid) ? time.mHostTime : nil
            if let chunk = CapturedAudio(copying: &list, format: format, hostTime: hostTime) {
                sink.yield(chunk)
            }
        }
    }

    /// Safe to call more than once, and after a partial start.
    func stop() {
        if let ioProcID {
            AudioDeviceStop(deviceID, ioProcID)
            AudioDeviceDestroyIOProcID(deviceID, ioProcID)
        }
        ioProcID = nil
        if deviceID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(deviceID) }
        deviceID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
        sink.finish()
    }
}
