/// Notices when a source that should carry speech has delivered only silence, or sound that never
/// turns into words.
///
/// macOS reports no error when system audio recording is not allowed. The samples are simply zero.
public struct SignalWatch: Sendable {
    public private(set) var hasHeardSound = false
    /// True once there was a lot of sound without a word. The next word clears it, and so does a
    /// while without such sound.
    public private(set) var lacksWords = false

    private let patience: Double
    private let wordPatience: Double
    private var silentSeconds = 0.0

    /// Below this, sound is a faint hiss at most. It neither proves that the source works nor that
    /// it is dead, because a quiet person's microphone sounds the same.
    private let faintest: Float = 0.003
    /// Speech reaches this level, and rises well above the noise around it.
    private let speechLevel: Float = 0.02
    private let speechOverNoise: Float = 4
    /// Louder than any background noise that should be there.
    private let loud: Float = 0.1
    /// A pause this short still belongs to the speech before it.
    private let pause = 1.0
    /// After this long without speech, the warning has nothing to say. What was not understood still
    /// counts, because a side that talks in turns pauses this long all the time.
    private let hideAfter = 10.0

    /// The quietest moments of this and the previous few seconds. Speech has gaps, so they show the
    /// steady noise around it.
    private var quietest: (now: Float, before: Float) = (.infinity, .infinity)
    private var secondsInWindow = 0.0
    private let noiseWindow = 2.0
    private var secondsSinceSpeech = Double.infinity
    private var wordlessSeconds = 0.0

    /// - Parameters:
    ///   - patience: Seconds of silence to accept before `looksDead` turns true.
    ///   - wordPatience: Seconds of speech-like sound without a word to accept before `lacksWords`
    ///     turns true.
    public init(patience: Double = 10, wordPatience: Double = 20) {
        self.patience = patience
        self.wordPatience = wordPatience
    }

    public var looksDead: Bool { !hasHeardSound && silentSeconds >= patience }

    public mutating func add(peak: Float, seconds: Double) {
        if peak > faintest {
            hasHeardSound = true
        } else if peak <= 0.0001, !hasHeardSound {
            silentSeconds += seconds
        }
        watchForWords(peak: peak, seconds: seconds)
    }

    public mutating func addWords() {
        wordlessSeconds = 0
        lacksWords = false
    }

    private mutating func watchForWords(peak: Float, seconds: Double) {
        if secondsInWindow >= noiseWindow {
            quietest = (.infinity, quietest.now)
            secondsInWindow = 0
        }
        secondsInWindow += seconds
        quietest.now = min(quietest.now, peak)
        let noise = min(quietest.now, quietest.before)
        if peak >= speechLevel, peak >= min(loud, noise * speechOverNoise) {
            secondsSinceSpeech = 0
        } else {
            secondsSinceSpeech += seconds
        }
        if secondsSinceSpeech < pause {
            wordlessSeconds = min(wordPatience, wordlessSeconds + seconds)
            if wordlessSeconds >= wordPatience { lacksWords = true }
        } else {
            // A cough now and then during a long silence must not add up.
            wordlessSeconds = max(0, wordlessSeconds - seconds / 2)
        }
        if secondsSinceSpeech >= hideAfter { lacksWords = false }
    }
}
