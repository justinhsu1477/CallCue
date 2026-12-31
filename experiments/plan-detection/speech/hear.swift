import AVFAudio
import CallCueCore
import Foundation

/// Speaks a file of invented calls and writes the same file with the words as heard.
///
/// Each speaker has a track of their own, like the two sides of a real call, and both tracks go
/// through the app's `SpeechPipeline`. Nothing is played and nothing is captured.
@main
struct Hearing {
    /// Speech recognition only understands Meijia well. The other built-in voices sound too much
    /// like a robot, so one of them would measure the voice and not the app.
    private static let voices = [
        "我": "Meijia",
        "對方": ProcessInfo.processInfo.environment["OTHER_VOICE"] ?? "Meijia",
    ]
    private static let format = AVAudioFormat(standardFormatWithSampleRate: 22050, channels: 1)!
    /// Seconds between two lines.
    private static let turn = 0.6

    static func main() async throws {
        let arguments = CommandLine.arguments
        let data = try Data(contentsOf: URL(filePath: arguments[1]))
        let only = arguments.count > 3 ? arguments[3].split(separator: ",").map(String.init) : []
        var exam = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let calls = (exam["calls"] as! [[String: Any]]).filter { call in
            only.isEmpty || only.contains((call["id"] as! String))
        }
        let setup = try await SpeechPipeline.prepare()
        var heard: [[String: Any]] = []
        for call in calls {
            var copy = call
            copy["lines"] = try await hear(call["lines"] as! [[String]], with: setup)
            heard.append(copy)
        }
        exam["calls"] = heard
        try JSONSerialization.data(withJSONObject: exam, options: [.prettyPrinted, .sortedKeys])
            .write(to: URL(filePath: arguments[2]))
    }

    private static func hear(
        _ lines: [[String]], with setup: SpeechPipeline.Setup
    ) async throws -> [[String]] {
        var tracks = voices.mapValues { _ in [Float]() }
        var end = 0.5
        for (index, line) in lines.enumerated() {
            let words = index % 3 == 0 ? withPause(line[1]) : line[1]
            let samples = try speak(words, voice: voices[line[0]]!)
            let start = Int(end * format.sampleRate)
            tracks[line[0]]! += Array(repeating: 0, count: start - tracks[line[0]]!.count) + samples
            end += Double(samples.count) / format.sampleRate + turn
        }
        let length = Int((end + 1) * format.sampleRate)
        let ready = tracks.mapValues { $0 + Array(repeating: 0, count: length - $0.count) }
        let transcript = Heard()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (name, samples) in ready {
                group.addTask {
                    let speaker: Speaker = name == "我" ? .user : .other
                    _ = try await SpeechPipeline.run(
                        setup, audio: chunks(of: samples), origin: 0, intake: SoundIntake()
                    ) { _ in
                        true
                    } onUpdate: { update in
                        guard update.isFinal else { return }
                        await transcript.add(
                            .init(speaker: speaker, start: update.start, text: update.text))
                    }
                }
            }
            try await group.waitForAll()
        }
        return await transcript.lines
    }

    /// Every third line hesitates, after its first comma or after its first day.
    private static func withPause(_ text: String) -> String {
        let place =
            text.firstMatch(of: /[，,]/)
            ?? text.firstMatch(of: /(?:禮拜|星期|週)[一二三四五六日天]|明天|後天|月|號/).map { $0 }
        guard let place, place.range.upperBound < text.endIndex else { return text }
        return text[..<place.range.upperBound] + " [[slnc 900]] " + text[place.range.upperBound...]
    }

    /// Uses the voices built into macOS and writes to a temporary file, never to the speakers.
    private static func speak(_ text: String, voice: String) throws -> [Float] {
        let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: file) }
        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = [
            "-v", voice, "-o", file.path(percentEncoded: false),
            "--data-format=LEF32@22050", text,
        ]
        try say.run()
        say.waitUntilExit()
        let audio = try AVAudioFile(forReading: file)
        let buffer = AVAudioPCMBuffer(
            pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length))!
        try audio.read(into: buffer)
        return Array(
            UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }

    /// Hands over the track in pieces, as a capture does.
    private static func chunks(of samples: [Float]) -> AsyncStream<CapturedAudio> {
        AsyncStream { continuation in
            let size = 2048
            for start in stride(from: 0, to: samples.count, by: size) {
                let part = samples[start..<min(start + size, samples.count)]
                let buffer = AVAudioPCMBuffer(
                    pcmFormat: format, frameCapacity: AVAudioFrameCount(part.count))!
                buffer.frameLength = AVAudioFrameCount(part.count)
                _ = UnsafeMutableBufferPointer(
                    start: buffer.floatChannelData![0], count: part.count
                ).update(from: part)
                // Host time 0 is a real time here: both tracks start there.
                let time = AVAudioTime.hostTime(forSeconds: Double(start) / format.sampleRate)
                if let chunk = CapturedAudio(
                    copying: buffer.audioBufferList, format: format, hostTime: time)
                {
                    continuation.yield(chunk)
                }
            }
            continuation.finish()
        }
    }
}

/// The app's own transcript, which puts the lines of both speakers in order.
private actor Heard {
    private var transcript = CallCueCore.Transcript()

    var lines: [[String]] {
        transcript.lines.map { [$0.speaker == .user ? "我" : "對方", $0.text] }
    }

    func add(_ line: CallCueCore.Transcript.Line) { transcript.add(line, isFinal: true) }
}
