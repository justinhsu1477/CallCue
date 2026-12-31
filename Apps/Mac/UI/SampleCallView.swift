import CallCueCore
import SwiftUI

/// Shows an invented conversation, what CallCue suggests once it "hangs up", and its summary.
struct SampleCallView: View {
    let sample: SampleCall
    let desk: SuggestionDesk
    let summary: CallSummary

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Label("這是虛構的對話，不會收音，也不需要錄音權限。", systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    conversation
                    if let review = desk.reviews[sample.id] {
                        hungUp
                        ReviewView(review: review, desk: desk).id("review")
                    }
                    summarized
                    Color.clear.frame(height: 1).id("end")
                }
                .frame(maxWidth: 560)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: isFinding) {
                withAnimation { proxy.scrollTo("review", anchor: .bottom) }
            }
            .onChange(of: summary.isPicking) {
                withAnimation { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
        .navigationTitle(sample.name)
        .navigationSubtitle(sample.summary)
        .toolbar {
            Button("摘要") {
                summary.start { [sample.transcript] }
            }
            .disabled(summary.isPicking || !summary.parts.isEmpty)
            .help("用 AI 挑出這段對話重要的句子")
            Button {
                desk.review(sample)
            } label: {
                Label(
                    desk.reviews[sample.id] == nil ? "模擬掛斷" : "再試一次", systemImage: "phone.down.fill"
                )
                .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!desk.canReview(sample))
            .help("把這段對話當成剛掛斷的通話，找出裡面的約定")
        }
    }

    private var isFinding: Bool {
        if case .finding = desk.reviews[sample.id] { true } else { false }
    }

    private var conversation: some View {
        VStack(spacing: 8) {
            ForEach(Array(sample.transcript.lines.enumerated()), id: \.offset) { _, line in
                Bubble(line: line)
            }
        }
    }

    @ViewBuilder private var summarized: some View {
        if !summary.parts.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("摘要").font(.title3.bold())
                SummaryNote(summary: summary)
                PickedLines(summary: summary)
            }
        }
        if summary.isPicking { SummaryProgress() }
        if let problem = summary.problem { SummaryProblem(problem: problem) }
    }

    private var hungUp: some View {
        HStack {
            VStack { Divider() }
            Text("通話結束").font(.caption).foregroundStyle(.secondary)
            VStack { Divider() }
        }
    }
}

private struct Bubble: View {
    let line: Transcript.Line

    private var isUser: Bool { line.speaker == .user }

    var body: some View {
        Text(line.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                isUser ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.quaternary),
                in: .rect(cornerRadius: 14)
            )
            .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
            .padding(isUser ? .leading : .trailing, 60)
            .accessibilityLabel("\(line.speaker.label)：\(line.text)")
    }
}

/// The suggestions after a call.
private struct ReviewView: View {
    let review: SuggestionDesk.Review
    let desk: SuggestionDesk

    var body: some View {
        switch review {
        case .finding:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在找約定…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
        case .found(let suggestions, let undated):
            VStack(alignment: .leading, spacing: 12) {
                Text(suggestions.isEmpty ? "這通沒有找到約定" : "這通有 \(suggestions.count) 個約定")
                    .font(.title3.bold())
                ForEach(suggestions) { suggestion in
                    SuggestionCard(suggestion: current(suggestion), desk: desk)
                }
                ForEach(undated, id: \.self) { title in
                    Label("「\(title)」聽不出是哪一天，沒有列成建議。", systemImage: "questionmark.circle")
                        .foregroundStyle(.secondary)
                }
                if !suggestions.isEmpty {
                    Text("按「加入」會真的寫進你的行事曆。還沒決定的會留在「待處理」。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// The pending list knows which day and time the user picked.
    private func current(_ suggestion: Suggestion) -> Suggestion {
        desk.pending[suggestion.id] ?? suggestion
    }
}
