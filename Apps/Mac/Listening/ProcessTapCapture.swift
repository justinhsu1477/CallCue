import AVFAudio
import CoreAudio
import Foundation

/// Captures what another app plays, which during a call is the other person's voice.
final class ProcessTapCapture: Capture {
    /// Marks the devices made here, which macOS also lists as inputs.
    static let deviceUIDPrefix = "CallCue-"

    let audio: AsyncStream<CapturedAudio>

    private let continuation: AsyncStream<CapturedAudio>.Continuation
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?

    init(processes: [AudioObjectID]) throws {
        (audio, continuation) = AsyncStream.makeStream()
        do {
            try start(processes: processes)
        } catch {
            stop()
            throw error
        }
    }

    deinit { stop() }

    private func start(processes: [AudioObjectID]) throws {
        let tap = CATapDescription(monoMixdownOfProcesses: processes)
        tap.name = "CallCue"
        tap.isPrivate = true
        tap.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(tap, &tapID), "擷取 App 聲音")

        // The aggregate device needs a real output device to drive its clock. With only a tap in
        // it, everything succeeds but the samples stay silent.
        let output = try AudioObjectID.system.read(
            kAudioHardwarePropertyDefaultOutputDevice, initial: AudioObjectID(0))
        let outputUID = try output.readString(kAudioDevicePropertyDeviceUID)
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "CallCue",
            kAudioAggregateDeviceUIDKey: Self.deviceUIDPrefix + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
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

        var streamFormat = try tapID.read(
            kAudioTapPropertyFormat, initial: AudioStreamBasicDescription())
        guard let format = AVAudioFormat(streamDescription: &streamFormat) else {
            throw AudioError(step: "讀取聲音格式", status: kAudioHardwareUnsupportedOperationError)
        }

        let queue = DispatchQueue(label: "CallCue.tap", qos: .userInitiated)
        try check(
            AudioDeviceCreateIOProcIDWithBlock(
                &ioProcID, deviceID, queue, Self.receiver(format: format, sink: continuation)),
            "接收聲音")
        try check(AudioDeviceStart(deviceID, ioProcID), "開始收音")
    }

    /// Built outside any actor because Core Audio calls it on its own queue.
    private static func receiver(
        format: AVAudioFormat, sink: AsyncStream<CapturedAudio>.Continuation
    ) -> AudioDeviceIOBlock {
        { _, input, _, _, _ in
            // A headset that is both output and microphone adds its own input streams first.
            // The tap is always last.
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let tapped = buffers.last else { return }
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: tapped)
            if let chunk = CapturedAudio(copying: &list, format: format) {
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
        continuation.finish()
    }
}
