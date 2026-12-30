// Reading aloud: the voice sets the pace and the highlight follows the word being spoken.
import Foundation

/// Speaks one piece of text at a time. Every report carries the id the text was given.
@MainActor public protocol SpeechEngine: AnyObject {
    /// Sound has begun.
    var onStart: ((Int) -> Void)? { get set }
    /// The UTF-16 range of the text now being spoken.
    var onRange: ((Int, NSRange) -> Void)? { get set }
    var onDone: ((Int) -> Void)? { get set }
    /// The text cannot be spoken, with a message for the reader.
    var onError: ((Int, String) -> Void)? { get set }
    /// Replaces anything being spoken. May report an error before returning.
    func speak(_ text: String, id: Int, voiceID: String, speed: Double)
    /// Silences at once.
    func stop()
    /// Text likely to be asked for next, which an engine slow to make its sound can get ready.
    func prefetch(_ text: String, voiceID: String, speed: Double)
}

extension SpeechEngine {
    public func prefetch(_ text: String, voiceID: String, speed: Double) {}
}

public let noVoiceMessage = "No voice is available. You can download one in System Settings."

/// A range longer than this, in UTF-16 units, that runs on past the word it starts in is a fault
/// in the voice.
private let longestWordRange = 60

/// Listening speeds, as multiples of the default pace, and the utterance rates measured to give
/// them (docs/voice-check.md).
private let measuredRates: [(speed: Double, rate: Double)] = [
    (0.50, 0.0), (0.59, 0.1), (0.77, 0.25), (0.91, 0.4), (1.00, 0.5), (1.23, 0.54),
    (1.36, 0.56), (1.50, 0.59), (1.59, 0.6), (1.71, 0.63), (1.96, 0.66),
]

/// The `AVSpeechUtterance` rate for a listening speed. Speeds beyond the measured ones get the
/// nearest of them.
public func speechRate(forSpeed speed: Double) -> Float {
    guard let above = measuredRates.firstIndex(where: { $0.speed >= speed }) else {
        return Float(measuredRates[measuredRates.count - 1].rate)
    }
    guard above > 0 else { return Float(measuredRates[0].rate) }
    let (low, high) = (measuredRates[above - 1], measuredRates[above])
    let share = (speed - low.speed) / (high.speed - low.speed)
    return Float(low.rate + share * (high.rate - low.rate))
}

/// Speaks a paragraph one sentence at a time.
public final class SpeechPacer: Pacer {
    /// A change to the voice or the speed takes effect from the next sentence.
    public var voiceID: String
    public var speed: Double
    public var onWord: ((Int) -> Void)?
    public var onFinish: (() -> Void)?
    public var onFailure: ((String) -> Void)?

    private struct Utterance {
        let id: Int
        let paragraph: Paragraph
        /// The words being spoken, up to the end of their sentence.
        let words: Range<Int>
        /// The word last reported.
        var shown: Int?
    }

    private let engine: SpeechEngine
    private var current: Utterance?
    private var lastID = 0

    public init(engine: SpeechEngine, voiceID: String, speed: Double) {
        self.engine = engine
        self.voiceID = voiceID
        self.speed = speed
        engine.onStart = { [weak self] id in self?.started(id) }
        engine.onRange = { [weak self] id, range in self?.reached(range, in: id) }
        engine.onDone = { [weak self] id in self?.done(id) }
        engine.onError = { [weak self] id, message in self?.failed(id, message) }
    }

    /// Takes up a voice and a speed, and says whether either is new. A nil speed, one the reader
    /// is still choosing, leaves the speed as it is.
    public func use(voiceID: String, speed: Double?) -> Bool {
        let speed = speed ?? self.speed
        guard voiceID != self.voiceID || speed != self.speed else { return false }
        self.voiceID = voiceID
        self.speed = speed
        return true
    }

    public func start(_ paragraph: Paragraph, fromWord: Int) {
        stop()
        speak(paragraph, fromWord: fromWord)
    }

    public func stop() {
        current = nil
        engine.stop()
    }

    private func speak(_ paragraph: Paragraph, fromWord first: Int) {
        guard !voiceID.isEmpty else {
            onFailure?(noVoiceMessage)
            return
        }
        let (words, text) = sentence(of: paragraph, fromWord: first)
        lastID += 1
        current = Utterance(id: lastID, paragraph: paragraph, words: words)
        engine.speak(text, id: lastID, voiceID: voiceID, speed: speed)
    }

    /// The words from `first` to the end of its sentence, and the text that says them.
    private func sentence(
        of paragraph: Paragraph, fromWord first: Int
    ) -> (words: Range<Int>, text: String) {
        let end = paragraph.sentences.first { $0.contains(first) }!.upperBound
        let from = paragraph.words[first].range.location
        let length = NSMaxRange(paragraph.words[end - 1].range) - from
        let text = (paragraph.text as NSString)
            .substring(with: NSRange(location: from, length: length))
        return (first..<end, text)
    }

    /// The first word is shown now; the voice reports it noticeably late.
    private func started(_ id: Int) {
        guard let current, current.id == id else { return }
        show(current.words.lowerBound)
        prefetchNext(after: id)
    }

    /// Asks for the sentence after this one now, so that it can follow without a gap.
    private func prefetchNext(after id: Int) {
        // Showing the first word may have stopped or replaced the utterance.
        guard let current, current.id == id,
            current.words.upperBound < current.paragraph.words.count
        else { return }
        let next = sentence(of: current.paragraph, fromWord: current.words.upperBound)
        engine.prefetch(next.text, voiceID: voiceID, speed: speed)
    }

    private func reached(_ range: NSRange, in id: Int) {
        guard let current, current.id == id, range.location != NSNotFound else { return }
        let words = current.paragraph.words
        let location = words[current.words.lowerBound].range.location + range.location
        // The first word not yet past: the one holding the start of the range.
        guard let word = current.words.first(where: { NSMaxRange(words[$0].range) > location })
        else { return }
        // Some words really are that long, and their range stays within them.
        guard
            range.length <= longestWordRange
                || range.length <= NSMaxRange(words[word].range) - location
        else { return }
        show(word)
    }

    /// Reports a word, unless the highlight is already there or beyond.
    private func show(_ word: Int) {
        if let shown = current?.shown, word <= shown { return }
        current?.shown = word
        onWord?(word)
    }

    private func done(_ id: Int) {
        guard let finished = current, finished.id == id else { return }
        current = nil
        if finished.words.upperBound < finished.paragraph.words.count {
            speak(finished.paragraph, fromWord: finished.words.upperBound)
        } else {
            onFinish?()
        }
    }

    private func failed(_ id: Int, _ message: String) {
        guard current?.id == id else { return }
        stop()
        onFailure?(message)
    }
}
