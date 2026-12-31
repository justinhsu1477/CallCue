import AppKit
import CallCueCore
import SwiftUI

/// Says where the picked lines come from, and copies them.
struct SummaryNote: View {
    let summary: CallSummary

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(summary.hasPicks ? "這些句子是 AI 挑的，可能有漏。" : "本地模型讀不了這些句子，所以沒有挑，直接列出來。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("複製") { summary.copy() }
                // A copy made now would miss the rest.
                .disabled(summary.isPicking)
        }
    }
}

/// The lines that matter, in the words that were said. A gap shows where lines were left out.
struct PickedLines: View {
    let summary: CallSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(Array(summary.parts.enumerated()), id: \.offset) { index, part in
                if index > 0 { InterruptionDivider() }
                ForEach(Array(part.groups.enumerated()), id: \.offset) { _, lines in
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            SpokenRow(speaker: line.speaker, text: line.text)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SummaryProgress: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("正在挑重要的句子…").foregroundStyle(.secondary)
        }
    }
}

struct SummaryProblem: View {
    let problem: String

    var body: some View {
        Label(problem, systemImage: "info.circle")
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension CallSummary {
    /// Puts the lines on the pasteboard of this Mac only. Without the option they would also reach
    /// the user's other devices.
    fileprivate func copy() {
        let pasteboard = NSPasteboard.general
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        pasteboard.setString(text, forType: .string)
    }

    private var text: String {
        let parts = parts.map { part in
            part.groups.map { lines in
                lines.map { "\($0.speaker.label)：\($0.text)" }.joined(separator: "\n")
            }.joined(separator: "\n\n")
        }
        let note = hasPicks ? "AI 挑的，可能有漏" : "AI 讀不了，沒有挑過"
        return note + "\n\n" + parts.joined(separator: "\n\n（\(InterruptionDivider.text)）\n\n")
    }
}
