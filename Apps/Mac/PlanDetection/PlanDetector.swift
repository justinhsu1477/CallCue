import CallCueCore
import Foundation
import FoundationModels

/// Finds plans in a finished call with Apple's on-device model.
///
/// The model only decides whether there is a plan and which lines are about it. `CallPlans` reads
/// the day and time from those lines (ADR-0004).
struct PlanDetector {
    private static let instructions = """
        The person's locale is zh_TW. You MUST respond in Traditional Chinese.
        You read the transcript of a finished phone call in Taiwanese Mandarin. Each line has a \
        number and a speaker. List the future plans that both speakers agreed to do on a named \
        day. Meeting up, visiting and picking something up all count.
        Do NOT list past events, vague ideas without a day (改天, 有空再約), declined invitations, \
        cancelled plans, or things only one person will do. When a plan was moved, list only the \
        final version. When you are unsure whether they agreed, list it.
        """

    /// - Parameter today: The day of the call, which "明天" counts from.
    func plans(in transcript: CallCueCore.Transcript, on today: PlanDay) async throws -> CallPlans {
        let model = SystemLanguageModel.default
        if case .unavailable(let reason) = model.availability {
            throw PlanDetectionError(reason)
        }
        guard model.supportsLocale(Locale(identifier: "zh_TW")) else {
            throw PlanDetectionError.languageNotSupported
        }
        let prompt = transcript.lines.enumerated().map { index, line in
            "\(index + 1). \(line.speaker == .user ? "我" : "對方")：\(line.text)"
        }.joined(separator: "\n")

        // A new session each time, so nothing carries over from one call to the next.
        let session = LanguageModelSession(model: model, instructions: Self.instructions)
        let answer: Answer
        do {
            answer = try await session.respond(
                to: prompt, generating: Answer.self,
                options: GenerationOptions(samplingMode: .greedy)
            ).content
        } catch LanguageModelError.contextSizeExceeded {
            throw PlanDetectionError.callTooLong
        } catch let error as CancellationError {
            throw error
        } catch {
            // The original error can quote the conversation, so it goes no further.
            throw PlanDetectionError.failed
        }
        let found = answer.plans.filter { 1 <= $0.firstLine && $0.firstLine <= $0.lastLine }.map {
            FoundPlan(
                title: $0.title, place: $0.place, lines: ($0.firstLine - 1)...($0.lastLine - 1))
        }
        return CallPlans(found, in: transcript, today: today)
    }
}

@Generable
private struct Answer {
    @Guide(
        description: "Every plan both speakers agreed on. Empty when there is none.",
        .maximumCount(6))
    var plans: [AnsweredPlan]
}

@Generable
private struct AnsweredPlan {
    @Guide(description: "Number of the first line about this plan")
    var firstLine: Int
    @Guide(
        description:
            "Number of the last line about this plan, including replies that set the time or place")
    var lastLine: Int
    @Guide(
        description:
            "The activity in a few Traditional Chinese words the speakers said, such as a verb and its object. No day, time or place"
    )
    var title: String
    @Guide(description: "The meeting place exactly as spoken, or empty when none is spoken")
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
