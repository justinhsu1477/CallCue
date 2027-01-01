import AVFAudio
import CallCueCore
import CoreAudio
import Darwin
import Foundation
import PretendClock
import Speech

// The app's own files are compiled together with this one. What is declared here hides Apple's
// functions of the same name, so the app asks a pretend Mac about pretend calls.

/// What CallCue is told about LINE when it looks for a call.
enum Signs { case unreadable, quiet, sound, microphone }

/// LINE, the calls in it, and the Mac it runs on. One program plays one replay, so there is only one.
final class PretendMac: @unchecked Sendable {
    struct Process {
        let name: String
        var usesMicrophone = false
        var playsAudio = false
        var isUnreadable = false
    }
    static let lineCall: AudioObjectID = 11
    var processes: [AudioObjectID: Process] = [
        10: Process(name: "jp.naver.line.mac"),
        lineCall: Process(name: "jp.naver.line.mac.LineCall"),
        // Somebody else is always using sound. That must not count as a call.
        20: Process(name: "com.example.other", usesMicrophone: true, playsAudio: true),
    ]
    var listFails = false
    /// False while it only rings.
    var isConnected = false
    var headset: AudioObjectID = 30
    /// Seconds that the Mac spent asleep. Nothing runs in that time, but the clock on the wall does.
    var slept = 0.0
    var now: Double { PretendClock.now + slept }

    /// Every look for a call, with what CallCue was told.
    var looks: [(time: Double, signs: Signs)] = []
    /// The sides that are captured right now, and with which headset.
    var open: [ObjectIdentifier: (side: Speaker, headset: AudioObjectID)] = [:]
    /// The words that reached an open capture, and when.
    var heard: [Word: Double] = [:]

    var isReadable: Bool { !listFails && !processes.values.contains(where: \.isUnreadable) }
    var signs: Signs {
        guard isReadable, let call = processes[Self.lineCall] else { return .unreadable }
        return call.usesMicrophone ? .microphone : call.playsAudio ? .sound : .quiet
    }
}
let mac = PretendMac()

/// One word every 0.3 seconds, ten in a row, then a pause and the other person's turn. Its number
/// says when it was spoken.
struct Word: Hashable, Comparable {
    let number: Int
    var start: Double { Double(number) * 0.3 }
    var speaker: Speaker { (number / 14).isMultiple(of: 2) ? .other : .user }

    static func < (a: Word, b: Word) -> Bool { a.number < b.number }
    static func spoken(by speaker: Speaker, inChunk chunk: Int) -> Word? {
        let word = Word(number: chunk / 3)
        return word.speaker == speaker && word.number % 14 < 10 ? word : nil
    }
    static func all(in text: String) -> [Word] {
        text.split(whereSeparator: { "<>".contains($0) }).compactMap { Int($0).map(Word.init) }
    }
}

// MARK: - Time

// Not zero, which the app takes for "never".
private let firstTick: UInt64 = 1 << 40
private func hostTime(atTick tick: Int) -> UInt64 {
    firstTick + UInt64(tick) * AVAudioTime.hostTime(forSeconds: 0.05)
}
func mach_absolute_time() -> UInt64 { hostTime(atTick: PretendClock.ticks) }

/// Asking through the protocol reaches Apple's own clock.
private func appleNow<C: Clock>(_ clock: C) -> C.Instant { clock.now }
private let firstInstant = appleNow(ContinuousClock())
extension ContinuousClock {
    var now: Instant { .now }
    static var now: Instant { .now }
}
extension ContinuousClock.Instant {
    static var now: Self {
        firstInstant.advanced(by: .milliseconds(PretendClock.ticks * 50) + .seconds(mac.slept))
    }
}
extension Task where Success == Never, Failure == Never {
    static func sleep(for duration: Duration) async throws {
        try await PretendClock.sleep(duration / .seconds(1))
    }
}

// MARK: - Core Audio

func AudioObjectGetPropertyDataSize(
    _: AudioObjectID, _: UnsafePointer<AudioObjectPropertyAddress>, _: UInt32,
    _: UnsafeRawPointer?, _ size: UnsafeMutablePointer<UInt32>
) -> OSStatus {
    // Only the list of processes is asked for its size. CallCue looks for a call in the tasks that
    // this program has given a name. In its own tasks it asks because it wants to open the sound.
    if Task.name != nil, mac.looks.last.map({ $0 != (mac.now, mac.signs) }) ?? true {
        mac.looks.append((mac.now, mac.signs))
    }
    size.pointee = UInt32(mac.processes.count * MemoryLayout<AudioObjectID>.size)
    return mac.listFails ? -308 : noErr
}

func AudioObjectGetPropertyData(
    _ object: AudioObjectID, _ address: UnsafePointer<AudioObjectPropertyAddress>, _: UInt32,
    _: UnsafeRawPointer?, _: UnsafeMutablePointer<UInt32>, _ data: UnsafeMutableRawPointer
) -> OSStatus {
    func give(_ text: String) {
        data.storeBytes(of: Unmanaged.passRetained(text as CFString), as: Unmanaged<CFString>.self)
    }
    let selector = address.pointee.mSelector
    if object == kAudioObjectSystemObject {
        mac.processes.keys.sorted().withUnsafeBytes {
            data.copyMemory(from: $0.baseAddress!, byteCount: $0.count)
        }
        return noErr
    }
    if object == mac.headset, selector == kAudioObjectPropertyName {
        give("耳機")
        return noErr
    }
    guard let process = mac.processes[object], !process.isUnreadable else { return -308 }
    switch selector {
    case kAudioProcessPropertyBundleID: give(process.name)
    case kAudioProcessPropertyPID: data.storeBytes(of: pid_t(object), as: pid_t.self)
    case kAudioProcessPropertyIsRunningInput:
        data.storeBytes(of: process.usesMicrophone ? 1 : 0, as: UInt32.self)
    case kAudioProcessPropertyIsRunningOutput:
        data.storeBytes(of: process.playsAudio ? 1 : 0, as: UInt32.self)
    default: return -1
    }
    return noErr
}

// MARK: - Captures

/// Delivers ten chunks of sound a second until it is stopped.
class PretendCapture: Capture {
    let sink = AudioSink()
    let statedRate = 1000.0
    let device = CaptureDevice(id: mac.headset, rate: 1000)
    var isOnCurrentDevice: Bool { device.id == mac.headset }
    private var talking: Task<Void, Never>?

    init(_ side: Speaker) {
        mac.open[ObjectIdentifier(self)] = (side, device.id)
        talking = Task { [sink, device] in
            var chunk = PretendClock.ticks / 2 + 1
            while !Task.isCancelled {
                try? await PretendClock.sleep(Double(chunk + 1) / 10 - PretendClock.now)
                // The old headset goes on, but nobody speaks into it any more.
                let isHeard = device.id == mac.headset && (side == .user || mac.isConnected)
                let word = isHeard ? Word.spoken(by: side, inChunk: chunk) : nil
                if !Task.isCancelled { sink.yield(Self.sound(of: word, chunk: chunk)) }
                chunk += 1
            }
        }
    }

    private static func sound(of word: Word?, chunk: Int) -> CapturedAudio {
        let format = AVAudioFormat(standardFormatWithSampleRate: 1000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 100)!
        buffer.frameLength = 100
        var loudness: Float = 0
        if let word {
            loudness = PretendWord.loudness(of: word.number)
            mac.heard[word] = mac.now - 0.1
        }
        for sample in 0..<100 { buffer.floatChannelData![0][sample] = loudness }
        return CapturedAudio(
            copying: buffer.audioBufferList, format: format, hostTime: hostTime(atTick: chunk * 2))!
    }

    func stop() {
        talking?.cancel()
        mac.open[ObjectIdentifier(self)] = nil
        sink.finish()
    }
    deinit { stop() }
}

final class ProcessTapCapture: PretendCapture {
    init(processes: [AudioObjectID]) throws { super.init(.other) }
    static func defaultOutput() throws -> AudioObjectID { mac.headset }
}
final class MicrophoneCapture: PretendCapture {
    init() throws { super.init(.user) }
    static func requestAccess() async throws {}
    static func connectedMicrophone() throws -> AudioObjectID? { mac.headset }
}
