import CallCueCore
import SwiftUI

/// What CallCue is doing about a call, with the button to keep it out.
struct CallStatusBar: View {
    let monitor: CallMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(monitor.status.text, systemImage: monitor.status.symbol)
                    .font(.headline)
                Spacer()
                switch monitor.phase {
                case .countdown, .listening:
                    Button("這通不要") { monitor.skipCurrentCall() }
                case .idle, .skipped:
                    if monitor.session.isListening {
                        Button("停止") { monitor.stopManually() }
                    } else {
                        Button("手動開始") { monitor.startManually() }
                    }
                }
            }
            // Here rather than on the call page, so that every page and the menu bar show it.
            if let problem = monitor.problem { warning(problem) }
            if let reason = monitor.stopReason { warning(reason) }
            if let message = monitor.session.recognitionMessage { warning(message) }
            ForEach([Speaker.other, .user], id: \.self) { speaker in
                if let message = monitor.session.message(about: speaker) { warning(message) }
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
        return sides.isEmpty ? nil : "開頭沒聽到：\(sides.joined(separator: "、"))。"
    }

    /// What the user should know about a side that is not being heard.
    fileprivate func message(about speaker: Speaker) -> String? {
        guard let channel = channels[speaker] else { return nil }
        // After the call it no longer matters that a side was lost.
        if isListening, let problem = channel.problem {
            return "\(speaker.label)的聲音停了。\(problem)\nCallCue 會自動重試，接上後繼續聽。"
        }
        guard channel.watch.looksDead else { return nil }
        if channel.wasHeardBefore {
            return isListening ? "重新接上後，\(speaker.label)那邊一直沒有聲音。請檢查耳機。" : nil
        }
        return switch speaker {
        case .other:
            // The other person may simply be quiet. A missing permission looks exactly the same.
            "還沒聽到對方的聲音。如果對方已經在講話，請檢查「系統設定 → 隱私權與安全性 → 螢幕與系統錄音」是否允許 CallCue。"
        case .user:
            "你那邊一直沒有聲音。請檢查耳機麥克風是否靜音。"
        }
    }
}

extension CallMonitor {
    typealias Status = (text: String, symbol: String)

    fileprivate var status: Status {
        if session.isListening {
            return switch session.recognition {
            case .preparing: ("正在準備語音辨識，還沒開始聽", "hourglass")
            case .ready: ("正在聽", "waveform")
            case .retrying, .unavailable: ("語音辨識不能用，沒有在聽", "waveform.slash")
            }
        }
        return switch phase {
        case .idle: ("等待 LINE 通話", "phone")
        case .countdown: ("偵測到通話，3 秒後開始聽", "phone.badge.waveform")
        case .listening: ("正在聽", "waveform")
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

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !monitor.session.channels.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ChannelRow(speaker: .other, channel: monitor.session.channels[.other])
                    ChannelRow(speaker: .user, channel: monitor.session.channels[.user])
                }
            }
            Divider()
            if let note = monitor.session.missedStart {
                Text(note).font(.callout).foregroundStyle(.secondary)
            }
            TranscriptView(transcript: monitor.session.transcript)
            footer
        }
        .padding()
        .frame(minWidth: 480, minHeight: 420)
    }

    private var footer: some View {
        HStack {
            Text("文字只留在這個視窗，不會存檔。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            Button("清除文字") { monitor.session.clearTranscript() }
                .disabled(monitor.session.transcript.isEmpty)
        }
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
    let transcript: Transcript

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(transcript.lines.enumerated()), id: \.offset) { _, line in
                    row(line.speaker, line.text)
                }
                ForEach(Speaker.allCases, id: \.self) { speaker in
                    if let text = transcript.inProgress[speaker] {
                        row(speaker, text).foregroundStyle(.secondary)
                    }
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

    private func row(_ speaker: Speaker, _ text: String) -> some View {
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
