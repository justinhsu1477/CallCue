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
                if plan.days.count > 1, !isSettled { dayChoice }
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
        let day = plan.day?.label ?? "日期不確定"
        guard let time = plan.time else { return "\(day) 整天" }
        guard let hour = time.hour else { return "\(day) 時段不確定" }
        return "\(day) \(PlanTime.label(hour: hour, minute: time.minute))"
    }

    private var dayChoice: some View {
        choice("通話中提到不同的日子，請選講好的那天") {
            Picker("日期", selection: chosenDay) {
                ForEach(plan.days, id: \.self) { day in
                    Text(day.label).tag(PlanDay?.some(day))
                }
            }
            .pickerStyle(.radioGroup)
        }
    }

    /// Provisional: how to read "七點" is still an open question in the README.
    private func timeChoice(_ time: PlanTime) -> some View {
        choice("通話中沒說清楚是哪個時段，請選一個") {
            Picker("時段", selection: chosenHour) {
                ForEach(time.hours, id: \.self) { hour in
                    Text(PlanTime.label(hour: hour, minute: time.minute)).tag(Int?.some(hour))
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private func choice(_ question: String, picker: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(question, systemImage: "questionmark.circle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
            picker()
                .labelsHidden()
                .fixedSize()
                .disabled(progress == .adding)
        }
    }

    private var chosenDay: Binding<PlanDay?> {
        Binding {
            plan.day
        } set: { day in
            if let day { desk.choose(day, for: suggestion.id) }
        }
    }

    private var chosenHour: Binding<Int?> {
        Binding {
            plan.time?.hour
        } set: { hour in
            if let hour { desk.choose(hour: hour, for: suggestion.id) }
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
                    .disabled(plan.needsChoice)
                    .accessibilityLabel("加入\(plan.title)")
            }
            .disabled(progress == .adding)
        }
    }
}

extension PlanDay {
    /// "1月1日 週五", always in the Gregorian calendar, whatever the Mac is set to show.
    fileprivate var label: String {
        // Noon exists on every day in every time zone.
        guard let noon = date(hour: 12) else { return "" }
        var style = Date.FormatStyle.dateTime.month().day().weekday(.abbreviated)
            .locale(Locale(identifier: "zh_TW"))
        style.calendar = Self.calendar()
        return noon.formatted(style)
    }
}

private struct DayTile: View {
    /// Nil while the user has not picked the day.
    let day: PlanDay?

    var body: some View {
        VStack(spacing: 0) {
            Text(day.map { "\($0.month)月" } ?? "日期")
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 3)
                .background(.red)
            Text(day.map { "\($0.day)" } ?? "?")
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
