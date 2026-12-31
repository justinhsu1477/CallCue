import CallCueCore
import FoundationModels

/// Asks Apple's on-device model which lines of a call the user needs to see again. It answers with
/// line numbers only, so nothing the model writes is ever shown (ADR-0007).
enum LinePicker {
    typealias Transcript = CallCueCore.Transcript

    private static let instructions = """
        The person's locale is zh_TW.
        You read a phone call in Taiwanese Mandarin, made by speech recognition, so some words are \
        misheard. Each line has a number and a speaker: 我 is the person who reads your answer, 對方 \
        is the other person.
        Pick the lines the person needs to see again after the call: tasks somebody takes on, what \
        was agreed, and key facts such as days, times, places, amounts, addresses and phone numbers.
        When something is changed or refused, pick the line that changes or refuses it, not only the \
        first proposal. Leave out greetings, small talk and short replies that say nothing.
        Answer only with line numbers. Pick no line when nothing is worth keeping.
        """

    /// - Returns: The positions of the picked lines, or nil when the model could not read this
    ///   window, most often because its safety filter refused harmless words.
    nonisolated(nonsending) static func pick(
        in window: KeyLines.Window, of transcript: Transcript
    ) async throws -> [Int]? {
        let model = try LocalModel.ready()
        do {
            let number = DynamicGenerationSchema(
                type: Int.self,
                guides: [.range((window.lines.lowerBound + 1)...window.lines.upperBound)])
            let schema = try GenerationSchema(
                root: .init(
                    name: "Answer",
                    properties: [
                        .init(
                            name: "lines",
                            description:
                                "Numbers of the lines to show again, in call order. Empty when none matters.",
                            schema: .init(
                                arrayOf: number, minimumElements: 0,
                                maximumElements: KeyLines.Window.limit))
                    ]), dependencies: [])
            // A new session each time, so nothing carries over from one window to the next. Without
            // the limit on its length, an answer can run on for minutes.
            let answer = try await LanguageModelSession(model: model, instructions: instructions)
                .respond(
                    to: transcript.numbered(window.lines), schema: schema,
                    options: .init(samplingMode: .greedy, maximumResponseTokens: 120))
            return try answer.content.value([Int].self, forProperty: "lines").map { $0 - 1 }
        } catch {
            try Task.checkCancellation()
            // The original error can quote the call, so it goes no further.
            return nil
        }
    }
}
