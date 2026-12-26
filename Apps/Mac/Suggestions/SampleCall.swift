import CallCueCore

/// An invented conversation for trying CallCue without a call, audio or permissions.
struct SampleCall: Identifiable, Hashable {
    let id: String
    let name: String
    let summary: String
    private let lines: [Line]

    private struct Line: Hashable {
        let speaker: Speaker
        let text: String
    }

    var transcript: Transcript {
        var transcript = Transcript()
        for (index, line) in lines.enumerated() {
            transcript.add(
                .init(speaker: line.speaker, start: Double(index), text: line.text), isFinal: true)
        }
        return transcript
    }

    static let all = [
        SampleCall(
            id: "clear", name: "約好打羽球", summary: "日期、時間和地點都講清楚",
            lines: [
                .init(speaker: .other, text: "喂，最近好嗎？好久沒運動了。"),
                .init(speaker: .user, text: "對啊，要不要找一天去打羽球？"),
                .init(speaker: .other, text: "好啊，下禮拜三晚上六點半可以嗎？"),
                .init(speaker: .user, text: "可以，要在哪裡打？"),
                .init(speaker: .other, text: "河濱球館，我來訂場地。"),
                .init(speaker: .user, text: "沒問題，我會帶球拍。"),
            ]),
        SampleCall(
            id: "none", name: "只是聊聊", summary: "聊到過去的事和「改天」，沒有約定",
            lines: [
                .init(speaker: .other, text: "你上禮拜五去吃的那家火鍋好吃嗎？"),
                .init(speaker: .user, text: "超好吃的，湯頭很讚。"),
                .init(speaker: .other, text: "改天有空再一起去吃啦。"),
                .init(speaker: .user, text: "好啊，最近真的太忙了，再說。"),
                .init(speaker: .other, text: "嗯，那你先忙，掰掰。"),
            ]),
        SampleCall(
            id: "unclear", name: "七點吃飯", summary: "只說「七點」，沒說早上還是晚上",
            lines: [
                .init(speaker: .user, text: "欸，我們禮拜五約吃飯好不好？"),
                .init(speaker: .other, text: "好啊，要約幾點？"),
                .init(speaker: .user, text: "七點可以嗎？"),
                .init(speaker: .other, text: "可以，在公館捷運站見。"),
                .init(speaker: .user, text: "好，到時候見。"),
            ]),
    ]
}
