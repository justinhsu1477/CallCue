import CallCueCore
import SwiftUI

/// What CallCue is doing about a call, with the buttons to stop listening or keep it out.
struct CallStatusBar: View {
    let monitor: CallMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(monitor.status.text, systemImage: monitor.status.symbol)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if !monitor.isAskingToDecline { buttons }
            }
            if monitor.isAskingToDecline { question }
            // Here rather than on the call page, so that every page and the menu bar show it.
            if let problem = monitor.problem { warning(problem) }
            if let reason = monitor.stopReason { warning(reason) }
            if let message = monitor.session.recognitionMessage { warning(message) }
            ForEach([Speaker.other, .user], id: \.self) { speaker in
                if let message = monitor.session.message(about: speaker) { warning(message) }
            }
        }
    }

    @ViewBuilder
    private var buttons: some View {
        if monitor.session.isListening {
            Button("停止") { monitor.stopListening() }
        }
        switch monitor.phase {
        case .countdown, .listening:
            Button("這通不要") { monitor.declineCurrentCall() }
        case .idle, .skipped:
            if !monitor.session.isListening {
                Button("手動開始") { monitor.startManually() }
            }
        }
    }

    /// Part of the bar, because a system dialog can close the menu bar window.
    private var question: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("不要這通的話，「通話」頁的文字會全部刪除，也不會再聽這通。")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("刪除文字") { monitor.skipCurrentCall() }
                // Last, where 「這通不要」 was, so that a double click does not delete.
                Button("繼續聽") { monitor.keepListening() }
            }
        }
    }

    private func warning(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension ListeningSession {
    /// Why no words can appear. One that cannot recover stays after the call, to explain it.
    fileprivate var recognitionMessage: String? {
        switch recognition {
        case .preparing, .ready: nil
        case .retrying(let problem): isListening ? "\(problem)\nCallCue 會自動重試。" : nil
        case .unavailable(let problem): problem
        }
    }

    /// Says that words are missing before the first line, when capture could not open at once.
    fileprivate var missedStart: String? {
        let sides = [Speaker.other, .user].compactMap { speaker in
            channels[speaker].flatMap {
                $0.missedAtStart >= 3 ? "\(speaker.label)約 \(Int($0.missedAtStart)) 秒" : nil
            }
        }
        // Only the last start of listening is known. Its part may have no words yet.
        let hasEarlierWords = transcript.parts.dropLast().contains { !$0.transcript.isEmpty }
        let start = hasEarlierWords ? "最後一段的開頭" : "開頭"
        return sides.isEmpty ? nil : "\(start)沒聽到：\(sides.joined(separator: "、"))。"
    }

    /// What the user should know about a side that is not being heard.
    fileprivate func message(about speaker: Speaker) -> String? {
        guard let channel = channels[speaker] else { return nil }
        switch channel.hearing {
        case .opening, .heard: return nil
        case .lost(let problem):
            // After the call it no longer matters that a side was lost.
            guard isListening else { return nil }
            return "\(speaker.label)的聲音停了。\(problem)\nCallCue 會自動重試，接上後繼續聽。"
        case .wordless:
            guard isListening else { return nil }
            return """
                有收到\(speaker.label)的聲音，但聽不出文字。可能是背景聲音或音樂，那就不用處理。
                如果有人在講話，可能是雜音太大、聲音太小或變調。請檢查耳機，或把耳機重新接上。
                """
        case .silent: break
        }
        if channel.wasHeardBefore {
            return isListening ? "重新接上後，\(speaker.label)那邊一直沒有聲音。請檢查耳機。" : nil
        }
        return switch speaker {
        case .other:
            // Silence looks the same whatever the reason is.
            """
            還沒聽到對方的聲音。對方可能還沒講話，或關了麥克風。
            如果你聽得到對方講話，可能是沒有錄音權限（到「系統設定 → 隱私權與安全性 → 螢幕與系統錄音」允許 CallCue），\
            或 LINE 用了 CallCue 沒在聽的程式播放。\(unheardPlayersNote)
            """
        case .user:
            "你那邊一直沒有聲音。請檢查耳機麥克風是否靜音。"
        }
    }
}

extension ListeningSession {
    private var unheardPlayersNote: String {
        guard !unheardPlayers.isEmpty else { return "" }
        let names = unheardPlayers.joined(separator: "、")
        return "\n現在 LINE 的 \(names) 正在使用聲音輸出，但 CallCue 沒有在聽它。它不一定跟通話有關。"
    }

    /// Which sides are not followed right now, for the headline. Nil when all is well.
    fileprivate var troubleSummary: String? {
        let sides = [Speaker.other, .user].filter { channels[$0] != nil }
        let unheard = sides.filter {
            switch channels[$0]?.hearing {
            case .opening, .lost, .silent: true
            default: false
            }
        }
        let wordless = sides.filter { channels[$0]?.hearing == .wordless }
        let parts = [("聽不到", unheard), ("聽不懂", wordless)].compactMap { problem, sides in
            sides.isEmpty ? nil : problem + sides.map(\.label).joined(separator: "和")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "，也")
    }
}

extension CallMonitor {
    typealias Status = (text: String, symbol: String)

    fileprivate var status: Status {
        if session.isListening {
            return switch session.recognition {
            case .preparing: ("正在準備語音辨識，還沒開始聽", "hourglass")
            case .ready:
                if let trouble = session.troubleSummary {
                    ("正在聽，但\(trouble)", "waveform.badge.exclamationmark")
                } else {
                    ("正在聽", "waveform")
                }
            case .retrying, .unavailable: ("語音辨識不能用，沒有在聽", "waveform.slash")
            }
        }
        return switch phase {
        case .idle: ("等待 LINE 通話", "phone")
        case .countdown: ("偵測到通話，3 秒後開始聽", "phone.badge.waveform")
        case .listening: ("正在聽", "waveform")
        case .skipped where isStopped: ("已停止聽這通", "stop.circle")
        case .skipped: ("這通不聽", "phone.down")
        }
    }

    /// Set from the countdown until listening ends. Every page and the menu bar must show it,
    /// because the user can only decline a call they know about (ADR-0003).
    var activeStatus: Status? {
        if session.isListening { return status }
        return switch phase {
        case .countdown, .listening: status
        case .idle, .skipped: nil
        }
    }

    /// Whether every page and the menu bar must show the status, also when there is a problem.
    var needsStatusBar: Bool { activeStatus != nil || problem != nil || stopReason != nil }
}

struct CallView: View {
    let monitor: CallMonitor
    let summary: CallSummary
    /// Whether the user went back from the picked lines to all words.
    @State private var showsAllWords = false

    private var session: ListeningSession { monitor.session }
    private var hasSummary: Bool { !summary.parts.isEmpty }
    private var showsPickedLines: Bool { hasSummary && !showsAllWords }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Nothing is being heard while there is a summary, and in a small window it needs the room.
            if hasSummary {
                viewChoice
            } else {
                DeviceNames(devices: monitor.devices)
                if !session.channels.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ChannelRow(speaker: .other, channel: session.channels[.other])
                        ChannelRow(speaker: .user, channel: session.channels[.user])
                    }
                }
                Divider()
            }
            if showsPickedLines {
                SummaryNote(summary: summary)
            } else if let problem = summary.problem {
                SummaryProblem(problem: problem)
            }
            if let note = session.missedStart {
                Text(note).font(.callout).foregroundStyle(.secondary)
            }
            if showsPickedLines {
                ScrollView {
                    PickedLines(summary: summary)
                }
            } else {
                TranscriptView(transcript: session.transcript)
            }
            footer
        }
        .padding()
    }

    private var viewChoice: some View {
        Picker("要看的文字", selection: $showsAllWords) {
            Text("摘要").tag(false)
            Text("全部文字").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    private var footer: some View {
        HStack {
            if summary.isPicking {
                SummaryProgress()
            } else {
                Text("文字不會存檔。開始聽下一通（隔一分鐘以上）或結束 CallCue 就會刪除。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("摘要") {
                showsAllWords = false
                summary.start(with: session.finishedParts)
            }
            .disabled(
                session.isListening || session.transcript.isEmpty || summary.isPicking
                    || showsPickedLines
            )
            .help("用 AI 挑出這通重要的句子")
            Button("清除文字") { session.clearTranscript() }
                .disabled(session.transcript.isEmpty)
        }
    }
}

private struct DeviceNames: View {
    let devices: AudioDevices

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("麥克風：\(devices.microphone ?? "沒有")", systemImage: "mic")
            Label("聲音輸出：\(devices.output ?? "沒有")", systemImage: "speaker.wave.2")
            if devices.outputIsBuiltInSpeaker {
                Label(
                    "聲音會從電腦的喇叭放出來，麥克風也會收到對方的聲音。請改用耳機。",
                    systemImage: "exclamationmark.triangle"
                )
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.callout)
    }
}

private struct ChannelRow: View {
    let speaker: Speaker
    let channel: ListeningSession.Channel?

    var body: some View {
        HStack {
            Text(speaker.label).frame(width: 40, alignment: .leading)
            ProgressView(value: Double(min(channel?.peak ?? 0, 1)))
                .accessibilityLabel("\(speaker.label)的音量")
        }
    }
}

private struct TranscriptView: View {
    let transcript: CallTranscript

    private var parts: [CallTranscript.Part] {
        transcript.parts.filter { !$0.transcript.isEmpty }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(parts) { part in
                    if part.id != parts.first?.id { InterruptionDivider() }
                    lines(of: part.transcript)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .defaultScrollAnchor(.bottom)
        .overlay {
            if transcript.isEmpty {
                Text("還沒有文字").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func lines(of transcript: Transcript) -> some View {
        ForEach(Array(transcript.lines.enumerated()), id: \.offset) { _, line in
            SpokenRow(speaker: line.speaker, text: line.text)
        }
        ForEach(Speaker.allCases, id: \.self) { speaker in
            if let text = transcript.inProgress[speaker] {
                SpokenRow(speaker: speaker, text: text).foregroundStyle(.secondary)
            }
        }
    }
}

/// Marks where listening was interrupted. What follows can also be another call, when that began
/// within a minute.
struct InterruptionDivider: View {
    static let text = "中間斷過，或是另一通電話"

    var body: some View {
        HStack {
            VStack { Divider() }
            Text(Self.text).font(.caption).foregroundStyle(.secondary)
            VStack { Divider() }
        }
        .accessibilityElement(children: .combine)
    }
}

struct SpokenRow: View {
    let speaker: Speaker
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(speaker.label).bold().frame(width: 40, alignment: .leading)
            Text(text)
        }
        .accessibilityElement(children: .combine)
    }
}

extension Speaker {
    var label: String {
        switch self {
        case .user: "你"
        case .other: "對方"
        }
    }
}
