// Silent reading: each word is current for a time set by the speed and its punctuation.
import Foundation

private let closingMarks: Set<Character> = ["\"", "'", "”", "’", "»", "›", ")", "]", "}"]

public final class TimerPacer: Pacer {
    /// Words a minute. A change takes effect from the next word.
    public var wpm: Int
    public var onWord: ((Int) -> Void)?
    public var onFinish: (() -> Void)?
    public var onFailure: ((String) -> Void)?

    private let scheduler: Scheduler
    private var cancel: (() -> Void)?
    /// Counts starts and stops, to tell whether a run is still the current one.
    private var run = 0

    public init(wpm: Int, scheduler: Scheduler) {
        self.wpm = wpm
        self.scheduler = scheduler
    }

    public func start(_ paragraph: Paragraph, fromWord: Int) {
        stop()
        show(fromWord, of: paragraph)
    }

    public func stop() {
        run += 1
        cancel?()
        cancel = nil
    }

    private func show(_ word: Int, of paragraph: Paragraph) {
        let current = run
        onWord?(word)
        // Whoever was told may have stopped or restarted us.
        guard current == run else { return }
        cancel = scheduler.after(duration(of: word, in: paragraph)) { [weak self] in
            guard let self, current == run else { return }
            if word + 1 < paragraph.words.count {
                show(word + 1, of: paragraph)
            } else {
                onFinish?()
            }
        }
    }

    private func duration(of word: Int, in paragraph: Paragraph) -> TimeInterval {
        let plain = 60 / TimeInterval(wpm)
        if paragraph.sentences.contains(where: { $0.upperBound == word + 1 }) {
            return plain * 2
        }
        let text = (paragraph.text as NSString).substring(with: paragraph.words[word].range)
        let last = text.last { !closingMarks.contains($0) }
        return last == "," || last == ";" || last == ":" ? plain * 1.4 : plain
    }
}
