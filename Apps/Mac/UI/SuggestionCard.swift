import CallCueCore
import SwiftUI

/// One plan with everything needed to decide: what, when, where, and the words that prove it.
struct SuggestionCard: View {
    let suggestion: Suggestion
    let desk: SuggestionDesk

    private var plan: Plan { suggestion.plan }
    private var progress: SuggestionDesk.Progress? { desk.progress[suggestion.id] }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            DayTile(day: plan.day)
            VStack(alignment: .leading, spacing: 8) {
                details
                if let time = plan.time, time.isUnclear, !isSettled {
                    timeChoice(time)
                }
                if case .failed(let message) = progress {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                actions
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.separator) }
        .accessibilityElement(children: .contain)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(plan.title).font(.headline)
                if suggestion.sampleID != nil {
                    Text("範例")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: .capsule)
                }
            }
            Label(when, systemImage: "clock")
            if let place = plan.place {
                Label(place, systemImage: "mappin.and.ellipse")
            }
            Text("「\(plan.quote)」")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
                .accessibilityLabel("原句：\(plan.quote)")
        }
    }

    private var when: String {
        let day = plan.day.formatted(
            .dateTime.month().day().weekday(.abbreviated).locale(Locale(identifier: "zh_TW")))
        guard let time = plan.time else { return "\(day) 整天" }
        guard let hour = time.hour else { return "\(day) 時段不確定" }
        return "\(day) \(PlanTime.label(hour: hour, minute: time.minute))"
    }

    /// Provisional: how to read "七點" is still an open question in the README.
    private func timeChoice(_ time: PlanTime) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("通話中沒說清楚是哪個時段，請選一個", systemImage: "questionmark.circle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
            Picker("時段", selection: chosenHour) {
                ForEach(time.hours, id: \.self) { hour in
                    Text(PlanTime.label(hour: hour, minute: time.minute)).tag(Int?.some(hour))
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(progress == .adding)
        }
    }

    private var chosenHour: Binding<Int?> {
        Binding {
            plan.time?.hour
        } set: { hour in
            if let hour { desk.chooseHour(hour, for: suggestion.id) }
        }
    }

    private var isSettled: Bool { progress == .added || progress == .ignored }

    @ViewBuilder private var actions: some View {
        switch progress {
        case .added:
            Label("已加入行事曆", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .ignored:
            Label("已忽略", systemImage: "minus.circle").foregroundStyle(.secondary)
        case nil, .adding, .failed:
            HStack {
                Spacer()
                if progress == .adding { ProgressView().controlSize(.small) }
                Button("忽略") { desk.ignore(suggestion.id) }
                    .accessibilityLabel("忽略\(plan.title)")
                Button("加入") { desk.add(suggestion.id) }
                    .buttonStyle(.borderedProminent)
                    .disabled(plan.needsTimeChoice)
                    .accessibilityLabel("加入\(plan.title)")
            }
            .disabled(progress == .adding)
        }
    }
}

private struct DayTile: View {
    let day: Date

    var body: some View {
        VStack(spacing: 0) {
            Text(day, format: .dateTime.month().locale(Locale(identifier: "zh_TW")))
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 3)
                .background(.red)
            Text(day, format: .dateTime.day(.defaultDigits).locale(Locale(identifier: "en_US")))
                .font(.title2.bold())
                .padding(.vertical, 5)
        }
        .frame(width: 48)
        .background(.background)
        .clipShape(.rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.separator) }
        .accessibilityHidden(true)
    }
}
