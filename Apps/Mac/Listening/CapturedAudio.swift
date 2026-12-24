import AVFAudio

/// One chunk of sound on its way from a capture callback to speech recognition.
struct CapturedAudio: @unchecked Sendable {
    // Safe because every buffer is a fresh copy with a single owner: the callback that makes it
    // never touches it again after yielding it to the stream.
    let buffer: AVAudioPCMBuffer

    /// Copies samples that are only valid during the callback.
    init?(copying source: UnsafePointer<AudioBufferList>, format: AVAudioFormat) {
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

/// A running capture. Sound arrives in `audio` until `stop()` is called.
protocol Capture: AnyObject {
    var audio: AsyncStream<CapturedAudio> { get }
    func stop()
}
