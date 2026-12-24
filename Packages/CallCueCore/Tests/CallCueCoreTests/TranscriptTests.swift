import Testing

@testable import CallCueCore

struct TranscriptTests {
    @Test func ordersLinesByWhenTheyWereSpoken() {
        var transcript = Transcript()
        transcript.add(.init(speaker: .user, start: 5, text: "好啊"), isFinal: true)
        transcript.add(.init(speaker: .other, start: 1, text: "禮拜五吃飯？"), isFinal: true)
        transcript.add(.init(speaker: .other, start: 8, text: "那七點見"), isFinal: true)
        #expect(transcript.lines.map(\.start) == [1, 5, 8])
    }

    @Test func aFinishedLineReplacesWhatWasInProgress() {
        var transcript = Transcript()
        transcript.add(.init(speaker: .user, start: 0, text: "禮拜"), isFinal: false)
        transcript.add(.init(speaker: .other, start: 0, text: "喂"), isFinal: false)
        transcript.add(.init(speaker: .user, start: 0, text: "禮拜五"), isFinal: true)
        #expect(transcript.inProgress == [.other: "喂"])
        #expect(transcript.lines.map(\.text) == ["禮拜五"])
    }

    @Test(arguments: ["", " ", "\n"])
    func dropsBlankLines(text: String) {
        var transcript = Transcript()
        transcript.add(.init(speaker: .user, start: 0, text: text), isFinal: true)
        #expect(transcript.lines.isEmpty)
    }
}
