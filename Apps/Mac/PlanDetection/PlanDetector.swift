import CallCueCore
import Foundation
import FoundationModels

/// Finds plans in a finished call with Apple's on-device model.
///
/// It asks twice. First: which plans are there, and in which lines? `PlanDraft` then reads every day
/// and time from the words. Then, for each plan: does it still stand, and which of those days and
/// times was agreed last? The model never states a day or time of its own (ADR-0004).
struct PlanDetector {
    typealias Transcript = CallCueCore.Transcript

    /// - Parameters:
    ///   - today: The day of the call, which "明天" counts from.
    ///   - find: Answers the first question. The experiment passes other answers here.
    ///   - settle: Answers the second question for one plan.
    nonisolated(nonsending) func plans(
        in transcript: Transcript, on today: PlanDay,
        find: nonisolated(nonsending) (Transcript) async throws -> [FoundPlan] = Self.find(in:),
        settle: nonisolated(nonsending) (PlanDraft, Transcript) async throws -> PlanOutcome = Self
            .outcome(of:in:)
    ) async throws -> CallPlans {
        let transcript = transcript.withWholeSentences
        var settled: [(draft: PlanDraft, outcome: PlanOutcome)] = []
        for draft in await Self.read(try await find(transcript), in: transcript, on: today) {
            settled.append((draft, try await settle(draft, transcript)))
        }
        return await Self.settle(settled)
    }

    /// Off the main thread, because a long call takes a moment.
    @concurrent private static func read(
        _ found: [FoundPlan], in transcript: Transcript, on today: PlanDay
    ) async -> [PlanDraft] {
        PlanDraft.all(found, in: transcript, today: today)
    }

    @concurrent private static func settle(
        _ settled: [(draft: PlanDraft, outcome: PlanOutcome)]
    ) async -> CallPlans {
        CallPlans(settled)
    }

    // MARK: First question

    private static let findInstructions = """
        The person's locale is zh_TW. You MUST respond in Traditional Chinese.
        You read the transcript of a finished phone call in Taiwanese Mandarin. Each line has a \
        number and a speaker. List every future plan that the two speakers arrange with each other \
        for a named day: doing something together, eating out, visiting, helping, giving a ride or \
        picking something up all count.
        List each activity once, even when it is mentioned again at the goodbye. When its day or \
        time was moved, or a move was refused, it is still one plan. When you are unsure whether \
        they agreed, list it.
        Do NOT list past events, vague ideas without a day, declined invitations, or things that \
        only one of them or other people will do, such as work, a doctor's visit, a show on \
        television or a shop's opening hours.
        """

    nonisolated(nonsending) static func find(in transcript: Transcript) async throws -> [FoundPlan]
    {
        let answer = try await Self.respond(upTo: 600) { model, options in
            try await LanguageModelSession(model: model, instructions: Self.findInstructions)
                .respond(
                    to: Self.prompt(transcript), generating: Answer.self, options: options
                ).content
        }
        // A wrong line number is no reason to lose a plan.
        return answer.plans.map {
            let first = max($0.firstLine, 1)
            return FoundPlan(
                title: $0.title, place: $0.place, lines: (first - 1)...(max($0.lastLine, first) - 1)
            )
        }
    }

    // MARK: Second question

    private static let outcomeInstructions = """
        The person's locale is zh_TW. You MUST respond in Traditional Chinese.
        You read the transcript of a finished phone call in Taiwanese Mandarin and answer about \
        one plan in it. Read to the end of the call. A new day or time counts only when the other \
        speaker accepts it. When the other speaker cannot make it, the earlier one stays. Choose \
        \(cannotTell) when you cannot tell.
        """
    private static let cannotTell = "看不出來"
    private static let together = "兩人會碰面或一起做"
    private static let apart = ["兩人不會碰面，各做各的", "別人的事"]
    private static let ownPlan = "另外一件事"
    private static let unknownDay = "換到其他日子"
    private static let noTime = "沒有說幾點"

    nonisolated(nonsending) static func outcome(
        of draft: PlanDraft, in transcript: Transcript
    ) async throws -> PlanOutcome {
        let days = draft.dayChoices.map { (label: $0.spokenLabel, day: $0) }
        let times = draft.timeChoices.map { (label: $0.label, time: $0) }
        // Saying what was said last before choosing makes the choices far better.
        var questions = [
            DynamicGenerationSchema.Property(
                name: "reason",
                description: "One short sentence: what the speakers said last about this plan",
                schema: .init(type: String.self)),
            Self.question(
                "who", "Whether the two speakers will see each other or do this together",
                [Self.together] + Self.apart),
        ]
        let detail = draft.mayBelongTo.map { "只是「\($0)」的一部分" }
        if let detail {
            questions.append(
                Self.question(
                    "part", "Whether this is a plan of its own or a detail of the other one",
                    [Self.ownPlan, detail]))
        }
        if draft.needsDay {
            let unknown = draft.mayMoveToUnknownDay ? [Self.unknownDay] : []
            questions.append(
                Self.question(
                    "day", "The day both speakers agreed on last", days.map(\.label) + unknown))
        }
        if draft.needsTime {
            questions.append(
                Self.question(
                    "time", "The time both speakers agreed on last for this plan",
                    times.map(\.label) + [Self.noTime]))
        }
        let prompt = """
            \(Self.prompt(transcript))

            Days named in the call:
            \(draft.dayWords.map { "\($0.words) = \($0.day.spokenLabel)" }.joined(separator: "\n"))

            Times named in the call:
            \(draft.timeWords.map { "\($0.words) = \($0.time.label)" }.joined(separator: "\n"))

            The plan: \(draft.title)\(draft.lineNumbers.map { ", talked about in lines \($0.lowerBound) to \($0.upperBound)" } ?? "")
            """
        let schema: GenerationSchema
        do {
            schema = try GenerationSchema(
                root: .init(name: "Outcome", properties: questions), dependencies: [])
        } catch {
            throw PlanDetectionError.failed
        }
        let answer: GeneratedContent
        do {
            answer = try await Self.respond(upTo: 150) { model, options in
                try await LanguageModelSession(
                    model: model, instructions: Self.outcomeInstructions
                ).respond(to: prompt, schema: schema, options: options).content
            }
        } catch PlanDetectionError.failed, PlanDetectionError.callTooLong {
            // One missing answer must not hide the plan. The user decides. This prompt is longer than
            // the first, so a call can be too long only here.
            return PlanOutcome(ending: .stands, day: .cannotTell, time: nil)
        }
        func choice(_ name: String) -> String? {
            try? answer.value(String.self, forProperty: name)
        }
        let day = choice("day")
        // For an online interview the model says that they will not see each other.
        let apart = Self.apart.dropFirst(draft.isOnline ? 1 : 0)
        return PlanOutcome(
            // Being unsure is no reason to drop a plan (ADR-0002).
            ending: apart.contains(choice("who") ?? "")
                ? .fellThrough : detail != nil && choice("part") == detail ? .detail : .stands,
            day: day == Self.unknownDay
                ? .unknown : days.first { $0.label == day }.map { .day($0.day) } ?? .cannotTell,
            time: times.first { $0.label == choice("time") }?.time)
    }

    private static func question(
        _ name: String, _ description: String, _ choices: [String]
    ) -> DynamicGenerationSchema.Property {
        .init(
            name: name, description: description,
            schema: .init(name: name + "Choice", anyOf: choices + [cannotTell]))
    }

    // MARK: Both

    private static func prompt(_ transcript: Transcript) -> String {
        transcript.lines.enumerated().map { index, line in
            "\(index + 1). \(line.speaker == .user ? "我" : "對方")：\(line.text)"
        }.joined(separator: "\n")
    }

    /// - Parameters:
    ///   - tokens: The longest useful answer. Now and then the model repeats itself without end, which
    ///     took minutes until its memory was full. It is then asked once more, less strictly.
    ///   - ask: Makes a new session each time, so nothing carries over from one call to the next.
    nonisolated(nonsending) private static func respond<Content>(
        upTo tokens: Int,
        _ ask:
            nonisolated(nonsending) (SystemLanguageModel, GenerationOptions) async throws ->
            Content
    ) async throws -> Content {
        let model = SystemLanguageModel.default
        if case .unavailable(let reason) = model.availability {
            throw PlanDetectionError(reason)
        }
        guard model.supportsLocale(Locale(identifier: "zh_TW")) else {
            throw PlanDetectionError.languageNotSupported
        }
        for sampling in [GenerationOptions.SamplingMode.greedy, .random(top: 5, seed: 1)] {
            do {
                let options = GenerationOptions(
                    samplingMode: sampling, maximumResponseTokens: tokens)
                return try await ask(model, options)
            } catch LanguageModelError.contextSizeExceeded {
                throw PlanDetectionError.callTooLong
            } catch let error as CancellationError {
                throw error
            } catch {
                // The original error can quote the conversation, so it goes no further.
                continue
            }
        }
        throw PlanDetectionError.failed
    }
}

extension PlanDay {
    /// "1月8日 禮拜五"
    fileprivate var spokenLabel: String {
        "\(month)月\(day)日 禮拜\(["一", "二", "三", "四", "五", "六", "日"][weekday])"
    }
}

extension TimeChoice {
    /// "晚上 7:00", or "7:00" when it can be either half of the day.
    fileprivate var label: String {
        guard readings.count > 1, let first = readings.first else {
            return readings.first?.label ?? ""
        }
        return first.label.split(separator: " ").last.map(String.init) ?? ""
    }
}

@Generable
private struct Answer {
    @Guide(
        description: "Every plan the two speakers made. Empty when there is none.",
        .maximumCount(6))
    var plans: [AnsweredPlan]
}

@Generable
private struct AnsweredPlan {
    @Guide(
        description:
            "What the two speakers will do together, as a verb and its object in Traditional Chinese words they said, such as the thing to eat, watch, play or pick up. No day, time or place. Never only 見面"
    )
    var title: String
    @Guide(description: "Number of the first line about this plan")
    var firstLine: Int
    @Guide(
        description:
            "Number of the last line about this plan, including the goodbye that repeats it")
    var lastLine: Int
    @Guide(
        description:
            "The name of the place to meet or go to, exactly as spoken, or empty when none is spoken"
    )
    var place: String
}

enum PlanDetectionError: LocalizedError {
    case deviceNotEligible
    case appleIntelligenceOff
    case modelNotReady
    case languageNotSupported
    case callTooLong
    case failed

    init(_ reason: SystemLanguageModel.Availability.UnavailableReason) {
        self =
            switch reason {
            case .deviceNotEligible: .deviceNotEligible
            case .appleIntelligenceNotEnabled: .appleIntelligenceOff
            case .modelNotReady: .modelNotReady
            @unknown default: .failed
            }
    }

    var errorDescription: String? {
        switch self {
        case .deviceNotEligible: "這台 Mac 不支援 Apple Intelligence，沒辦法找約定。"
        case .appleIntelligenceOff:
            "請先到「系統設定 → Apple Intelligence 與 Siri」打開 Apple Intelligence，再試一次。"
        case .modelNotReady: "Apple 的本地模型還在準備中，可能正在下載。請過一會兒再試。"
        case .languageNotSupported: "這台 Mac 的本地模型還不支援台灣國語。"
        case .callTooLong: "這通太長，本地模型一次讀不完，沒辦法找約定。"
        case .failed: "本地模型沒有回答，沒辦法找約定。請再試一次。"
        }
    }
}
