import CallCueCore
import SwiftUI

struct MainView: View {
    let monitor: CallMonitor
    let desk: SuggestionDesk
    let summary: CallSummary
    /// A summary for each sample conversation, by its ID.
    let sampleSummaries: [SampleCall.ID: CallSummary]
    @State private var page: Page? = .call

    private enum Page: Hashable {
        case call
        case pending
        case sample(SampleCall)
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $page) {
                Label("通話", systemImage: "phone").tag(Page.call)
                Label("待處理", systemImage: "tray")
                    .badge(desk.pending.suggestions.count)
                    .tag(Page.pending)
                Section("試試範例對話") {
                    ForEach(SampleCall.all) { sample in
                        Label(sample.name, systemImage: "text.bubble").tag(Page.sample(sample))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
        } detail: {
            VStack(spacing: 0) {
                // Outside the switch, so that no page can leave out a lost list or a call in progress.
                if let problem = desk.loadProblem {
                    LoadProblemBar(problem: problem, dismiss: desk.dismissLoadProblem).padding()
                    Divider()
                }
                if monitor.needsStatusBar || (page ?? .call) == .call {
                    CallStatusBar(monitor: monitor).padding()
                    Divider()
                }
                switch page ?? .call {
                case .call:
                    CallView(monitor: monitor, summary: summary).navigationTitle("通話")
                case .pending:
                    PendingView(desk: desk)
                case .sample(let sample):
                    if let summary = sampleSummaries[sample.id] {
                        SampleCallView(sample: sample, desk: desk, summary: summary).id(sample.id)
                    }
                }
            }
            // Without these limits the split view measures wrapped text in a very narrow column and
            // grows past the window, which cuts off the buttons at the top.
            .frame(minWidth: 460, minHeight: 0, maxHeight: .infinity, alignment: .top)
        }
        .frame(minWidth: 720, minHeight: 480)
    }
}

/// Why the pending list from the last launch is missing. It stays until the user has read it.
private struct LoadProblemBar: View {
    let problem: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Label(problem, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("知道了", action: dismiss)
        }
        .font(.callout)
    }
}

private struct PendingView: View {
    let desk: SuggestionDesk

    var body: some View {
        ScrollView {
            PendingCards(desk: desk)
                .frame(maxWidth: 560)
                .padding(24)
                .frame(maxWidth: .infinity)
        }
        .overlay {
            if desk.pending.suggestions.isEmpty {
                ContentUnavailableView(
                    "沒有待處理的建議", systemImage: "checkmark.circle",
                    description: Text("還沒決定的建議會留在這裡，直到約定日期過了為止。"))
            }
        }
        .navigationTitle("待處理")
    }
}

/// The pending list itself, shared by the window and the menu bar.
private struct PendingCards: View {
    let desk: SuggestionDesk

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let problem = desk.saveProblem {
                Label(problem, systemImage: "exclamationmark.triangle").font(.callout)
            }
            if let title = desk.lastAddedTitle {
                Label("已加入行事曆：\(title)", systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(desk.pending.suggestions) { suggestion in
                SuggestionCard(suggestion: suggestion, desk: desk)
            }
        }
        .animation(.default, value: desk.pending.suggestions.map(\.id))
    }
}

struct MenuBarView: View {
    let monitor: CallMonitor
    let desk: SuggestionDesk
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if monitor.needsStatusBar {
                CallStatusBar(monitor: monitor)
                Divider()
            }
            if let problem = desk.loadProblem {
                LoadProblemBar(problem: problem, dismiss: desk.dismissLoadProblem)
                Divider()
            }
            Text("待處理").font(.headline)
            if desk.pending.suggestions.isEmpty {
                Text("沒有待處理的建議").foregroundStyle(.secondary)
            }
            ScrollView {
                PendingCards(desk: desk)
            }
            .frame(maxHeight: 420)
            .fixedSize(horizontal: false, vertical: true)
            .scrollBounceBehavior(.basedOnSize)
            Divider()
            HStack {
                Button("打開 CallCue") {
                    openWindow(id: "main")
                    NSApp.activate()
                }
                Spacer()
                Button("結束") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
        }
        .padding()
        .frame(width: 400)
    }
}
