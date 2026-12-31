import AVFAudio
import Synchronization

/// One chunk of sound on its way from a capture callback to speech recognition.
struct CapturedAudio: @unchecked Sendable {
    // Safe because every buffer is a fresh copy with a single owner: the callback that makes it
    // never touches it again after yielding it to the stream.
    let buffer: AVAudioPCMBuffer
    /// When the first sample was captured, on `HostClock`.
    let start: Double

    /// Copies samples that are only valid during the callback.
    /// - Parameter hostTime: When the first sample was captured, or nil if the device did not say.
    init?(copying source: UnsafePointer<AudioBufferList>, format: AVAudioFormat, hostTime: UInt64?)
    {
        guard
            let view = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: source),
            let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: view.frameLength),
            view.frameLength > 0
        else { return nil }
        copy.frameLength = view.frameLength
        let from = UnsafeMutableAudioBufferListPointer(view.mutableAudioBufferList)
        let to = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for (input, output) in zip(from, to) {
            guard let inputData = input.mData, let outputData = output.mData else { return nil }
            outputData.copyMemory(
                from: inputData, byteCount: Int(min(input.mDataByteSize, output.mDataByteSize)))
        }
        buffer = copy
        start =
            hostTime.map(AVAudioTime.seconds(forHostTime:))
            ?? HostClock.now - Double(copy.frameLength) / format.sampleRate
    }

    var seconds: Double { Double(buffer.frameLength) / buffer.format.sampleRate }

    /// The loudest sample, from 0 to 1.
    var peak: Float {
        guard let channels = buffer.floatChannelData else { return 0 }
        let samples = Int(buffer.frameLength) * buffer.stride
        return (0..<(buffer.format.isInterleaved ? 1 : Int(buffer.format.channelCount)))
            .reduce(0) { peak, channel in
                UnsafeBufferPointer(start: channels[channel], count: samples)
                    .reduce(peak) { max($0, abs($1)) }
            }
    }
}

/// The clock audio devices stamp their sound with. Both speakers share it.
enum HostClock {
    /// Seconds since an arbitrary moment.
    static var now: Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }
}

/// Passes sound from a capture callback to `audio` and remembers when it last did.
final class AudioSink: Sendable {
    let audio: AsyncStream<CapturedAudio>
    private let continuation: AsyncStream<CapturedAudio>.Continuation
    /// Host time, or 0 before the first sound. Atomic so the audio thread never waits.
    private let lastArrival = Atomic<UInt64>(0)

    init() {
        (audio, continuation) = AsyncStream.makeStream()
    }

    var lastSound: Double? {
        let time = lastArrival.load(ordering: .relaxed)
        return time == 0 ? nil : AVAudioTime.seconds(forHostTime: time)
    }

    func yield(_ chunk: CapturedAudio) {
        lastArrival.store(mach_absolute_time(), ordering: .relaxed)
        continuation.yield(chunk)
    }

    func finish() { continuation.finish() }
}

/// A running capture. Sound arrives in `sink.audio` until `stop()` is called.
protocol Capture: AnyObject {
    var sink: AudioSink { get }
    /// False once the device it was opened on has changed. It then has to be opened again.
    var isOnCurrentDevice: Bool { get }
    func stop()
}
