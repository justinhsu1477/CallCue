import AVFoundation
import CoreAudio

enum MicrophoneError: LocalizedError {
    case notAllowed
    case notConnected

    var errorDescription: String? {
        switch self {
        case .notAllowed: "沒有麥克風權限。請到「系統設定 → 隱私權與安全性 → 麥克風」允許 CallCue。"
        case .notConnected: "找不到麥克風。請接上有麥克風的耳機。"
        }
    }
}

/// Captures the user's own voice.
final class MicrophoneCapture: Capture {
    let audio: AsyncStream<CapturedAudio>

    private let continuation: AsyncStream<CapturedAudio>.Continuation
    private let engine = AVAudioEngine()
    private var isTapInstalled = false

    init() throws {
        (audio, continuation) = AsyncStream.makeStream()
        // Without a real microphone the engine raises an exception instead of throwing.
        guard try Self.isMicrophoneConnected() else { throw MicrophoneError.notConnected }
        let format = engine.inputNode.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw MicrophoneError.notConnected
        }
        do {
            try engine.inputNode.installAudioTap(
                onBus: 0, bufferSize: 4096, format: format,
                tapProvider: Self.receiver(sink: continuation))
            isTapInstalled = true
            engine.prepare()
            try engine.start()
        } catch {
            stop()
            throw error
        }
    }

    deinit { stop() }

    /// With no microphone attached, macOS can pick CallCue's own tap device as the default input.
    private static func isMicrophoneConnected() throws -> Bool {
        let device = try AudioObjectID.system.read(
            kAudioHardwarePropertyDefaultInputDevice, initial: AudioObjectID(0))
        guard device != kAudioObjectUnknown else { return false }
        return try !device.readString(kAudioDevicePropertyDeviceUID)
            .hasPrefix(ProcessTapCapture.deviceUIDPrefix)
    }

    /// Asks only when there is a microphone to use.
    static func requestAccess() async throws {
        guard try isMicrophoneConnected() else { throw MicrophoneError.notConnected }
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw MicrophoneError.notAllowed
        }
    }

    /// Built outside any actor because the audio engine calls it on its own thread.
    private static func receiver(
        sink: AsyncStream<CapturedAudio>.Continuation
    ) -> @Sendable (AVReadOnlyAudioPCMBuffer, AVAudioTime) -> Void {
        { buffer, _ in
            let chunk = buffer.withUnsafeAudioBufferList {
                CapturedAudio(copying: $0, format: buffer.format)
            }
            if let chunk { sink.yield(chunk) }
        }
    }

    func stop() {
        // Reaching for `inputNode` without a microphone can crash, so leave it alone if unused.
        if isTapInstalled { engine.inputNode.removeTap(onBus: 0) }
        isTapInstalled = false
        engine.stop()
        continuation.finish()
    }
}
