# Focus Reader Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A Mac app that opens EPUBs and moves a word highlight through one paragraph at a time, silently or read aloud.

**Architecture:** All logic lives in a Swift package, `ReaderCore`, tested with `swift test`. A thin SwiftUI app, `FocusReader`, draws the window. Silent reading and speech are two interchangeable "pacers" that drive one shared reading session.

**Tech Stack:** Swift 6, SwiftUI, TextKit, AVSpeechSynthesizer, NaturalLanguage, XcodeGen; ZIPFoundation (unzip) and SwiftSoup (tolerant HTML/XML parsing).

**Spec:** `docs/superpowers/specs/2026-12-30-focus-reader-design.md`

## Decisions to check

The reviewer raised two gaps in the design. My answers, which Task 1 also adds to the spec:

- **Exact highlighting beats voice quality.** A voice that reports words late, grouped or not at all is left out of the list. If no natural voice passes the check in Task 1, work stops and I come back to you.
- **"Chapter" means the real chapter.** If a contents entry is a Part, or wraps the whole book, and its children start in different files, the children are the chapters. Otherwise the entry itself is the chapter.

Smaller calls: older robotic voices (Fred, Eddy and similar) are hidden along with the novelty ones; jumps skip "image skipped" notes.

## Global Constraints

- macOS 26 minimum, Mac only. No network use at runtime, no Ollama, no bundled speech model.
- Only the current paragraph is ever visible. No changing numbers during playback.
- Silent speed 80 to 500 wpm, default 200. Listening speed 0.5x to 2x, default 1x.
- Lines above 0 to 5, default 1. Lines below 0 to 5, default 2. Size 16 to 34 pt, default 23.
- Pauses: 1.4x a word at commas and semicolons, 2x at sentence ends, 0.5 s between paragraphs, 1 s on an image note.
- All subagents, including reviewers, run on Sonnet. Never Fable.
- Test command: `swift test --package-path ReaderCore`. Commits end with the session's attribution line.

## Review Focus

- Books whose text sits in bare `div`s or is split by `<br><br>`: all text appears, in sensible paragraphs (Task 2).
- Contents links that are percent-encoded or point to a missing anchor: the chapter starts at the file's beginning, no crash (Task 3).
- Books with no readable text, such as comics: a clear message, not an empty window (Task 3).
- Keys pressed rapidly while the voice is speaking: late callbacks from the old sentence never move the highlight (Task 6).
- Large text in a small window: the current line always stays visible, and extra lines are dropped (Task 7).

## Files

- `project.yml`, `.gitignore`
- `ReaderCore/Sources/ReaderCore/`: `Book.swift`, `TextExtractor.swift`, `SentenceSplitter.swift`, `EPUBImporter.swift`, `Navigator.swift`, `Pacer.swift`, `TimerPacer.swift`, `SpeechPacer.swift`, `VoiceCatalog.swift`, `ReaderSession.swift`, `LineWindow.swift`, `Storage.swift`
- `ReaderCore/Tests/ReaderCoreTests/`: a test file per unit, plus `EPUBFixture.swift`, which builds small EPUBs in code
- `App/`: `FocusReaderApp.swift`, `LibraryView.swift`, `ReaderView.swift`, `ParagraphView.swift`, `ControlsView.swift`, `SettingsPanel.swift`, `SystemSpeechEngine.swift`

---

### Task 1: Project setup and voice check

**Files:** Create `project.yml`, `.gitignore`, `ReaderCore/Package.swift`, `App/FocusReaderApp.swift`, `docs/voice-check.md`. Modify the spec. Copy this plan to `docs/superpowers/plans/2026-12-30-focus-reader.md`.

**Interfaces:** Produces a building app target, `FocusReader`, and the measured speed mapping used in Task 6.

- [ ] Run `git init`, ignore `.superpowers/`, `build/`, `.build/` and `*.xcodeproj`, add the two decisions above to the spec, and commit the docs. Then work on a branch, `focus-reader`.
- [ ] Create the package with both dependencies and an empty-window app. Run `xcodegen && xcodebuild -scheme FocusReader -derivedDataPath build build`. Expected: `BUILD SUCCEEDED`.
- [ ] Write a throwaway script, outside the repo, that speaks one 40-word passage with each `com.apple.voice.*` English voice at three rates, and logs every `willSpeakRangeOfSpeechString` range and time.
- [ ] Record in `docs/voice-check.md`: words reported out of 40 per voice, and the `AVSpeechUtterance.rate` values that give 0.5x, 1x, 1.5x and 2x the default pace.
- [ ] **Gate:** a voice passes if every word is reported, in order, as it is spoken. If none passes, stop and report. Enhanced voices can only be checked if you download one first.
- [ ] Commit: `chore: set up project and record voice check`

### Task 2: Book model and text extraction

**Files:** Create `Book.swift`, `SentenceSplitter.swift`, `TextExtractor.swift` and their tests.

**Interfaces, produces:**

```swift
public struct Position: Codable, Hashable, Comparable, Sendable { public var chapter, paragraph, word: Int }
public struct Word: Sendable { public let range: NSRange }          // UTF-16 range in Paragraph.text
public enum Emphasis: Sendable { case italic, bold }
public struct Paragraph: Sendable {
  public enum Kind: Sendable { case text, heading, imageNote }
  public let kind: Kind, text: String, words: [Word]
  public let sentences: [Range<Int>]                               // ranges of word indexes
  public let emphasis: [(NSRange, Emphasis)]
}
public struct Chapter: Sendable { public let title: String, paragraphs: [Paragraph] }
public struct TOCEntry: Sendable { public let title: String, depth: Int, position: Position }
public struct Book: Sendable { public let id, title: String, chapters: [Chapter], toc: [TOCEntry] }
func splitSentences(_ text: String) -> (words: [Word], sentences: [Range<Int>])
func extractParagraphs(html: String) throws -> (paragraphs: [Paragraph], anchors: [String: Int])  // anchor id to paragraph index
```

- [ ] Write failing tests:
  - `"Mr. Smith left. He ran."` gives 5 words and sentences `[0..<3, 3..<5]`
  - `"‘Bother!’ said Mole."` is one sentence; `"spring-cleaning"` is one word
  - headings, `p`, `li`, `blockquote p` and verse blocks each become one paragraph; a heading has kind `.heading`
  - `<img>` gives an `.imageNote` with text `"image skipped"` and no words
  - tables and `epub:type="noteref"` or superscript-link markers leave no text behind
  - `<div>One<br/><br/>Two</div>` gives two paragraphs; bare `div` text is never lost
  - `&nbsp;`, unclosed tags and extra whitespace parse cleanly; `<i>` yields an `.italic` range
- [ ] Run the tests. Expected: FAIL, symbols not found.
- [ ] Implement. Words split on whitespace. Sentences come from `NLTokenizer(unit: .sentence)`, then re-join after common abbreviations (Mr., Mrs., Dr., St., e.g., i.e.) and before a lowercase word.
- [ ] Run the tests. Expected: PASS. Commit: `feat: extract paragraphs, sentences and words`

### Task 3: EPUB importer

**Files:** Create `EPUBImporter.swift`, `EPUBFixture.swift` and tests.

**Interfaces:** Consumes `extractParagraphs`. Produces:

```swift
public enum ImportError: Error, Equatable { case notAnEPUB, damaged, copyProtected, noReadableText }
public func importEPUB(at url: URL) throws -> Book                  // Book.id is the file's SHA-256
```

- [ ] Write failing tests using generated EPUBs:
  - EPUB 2 (NCX) and EPUB 3 (nav) both give the right title, chapter names and spine order
  - a chapter spanning two files is one chapter; two entries in one file split at the anchor
  - text before the first entry becomes an opening section titled with the book title
  - Parts with chapters in separate files, and a single wrapping entry, both use the children as chapters
  - sections inside one file appear in `toc` at depth 1 but do not split the chapter
  - no contents list: one chapter per spine file
  - percent-encoded links resolve; a missing anchor falls back to the start of the file
  - `encryption.xml` covering content gives `.copyProtected`; font-only obfuscation imports normally
  - a text file gives `.notAnEPUB`, a truncated zip `.damaged`, an image-only book `.noReadableText`
- [ ] Run (FAIL), implement, run (PASS). Read the archive in memory; write nothing to disk.
- [ ] Commit: `feat: import EPUB 2 and 3 books`

### Task 4: Movement and progress

**Files:** Create `Navigator.swift` and tests.

**Interfaces, produces:**

```swift
public struct Navigator: Sendable {
  public init(book: Book)
  public func sentenceStart(of p: Position) -> Position
  public func sentenceBack(from p: Position) -> Position
  public func sentenceForward(from p: Position) -> Position?         // nil at the end of the book
  public func paragraphBack(from p: Position) -> Position
  public func paragraphForward(from p: Position, includingNotes: Bool) -> Position?
  public func progress(at p: Position) -> (chapter: Double, book: Double)
  public func clamp(_ p: Position) -> Position                       // makes a stale saved place valid
}
```

- [ ] Write failing tests: back mid-sentence goes to its start, back again to the previous sentence; the same for paragraphs; back from a paragraph's first sentence reaches the previous paragraph's last sentence; both directions cross chapters; back at the book's start stays put; jumps skip notes; progress is words before the current one divided by the total; `clamp` fixes out-of-range places.
- [ ] Run (FAIL), implement, run (PASS). Commit: `feat: add movement and progress`

### Task 5: Silent pacing and the reading session

**Files:** Create `Pacer.swift`, `TimerPacer.swift`, `ReaderSession.swift`, and tests with a hand-cranked `ManualScheduler`.

**Interfaces, produces:**

```swift
@MainActor public protocol Scheduler { func after(_ s: TimeInterval, _ f: @escaping @MainActor () -> Void) -> () -> Void }  // returns cancel
@MainActor public protocol Pacer: AnyObject {
  var onWord: ((Int) -> Void)? { get set }
  var onFinish: (() -> Void)? { get set }                            // end of paragraph
  var onFailure: ((String) -> Void)? { get set }
  func start(_ paragraph: Paragraph, fromWord: Int)
  func stop()
}
public final class TimerPacer: Pacer { public var wpm: Int; public init(wpm: Int, scheduler: Scheduler) }
@MainActor @Observable public final class ReaderSession {
  public enum State { case paused, playing, waiting, finished }
  public private(set) var position: Position, state: State, errorMessage: String?
  public var waitAfterParagraph: Bool, voiceOn: Bool
  public var onPlaceShouldSave: ((Position) -> Void)?
  public init(book: Book, start: Position, silent: Pacer, speech: Pacer, scheduler: Scheduler)
  public func togglePlay(); public func pause(); public func restartSentence()
  public func sentenceBack(); public func sentenceForward()
  public func paragraphBack(); public func paragraphForward(); public func jump(to: Position)
}
```

- [ ] Write failing tests:
  - at 200 wpm a plain word lasts 0.3 s, a comma word 0.42 s, a sentence end 0.6 s
  - a paragraph ends, 0.5 s passes, the next begins; an image note lasts 1 s
  - with waiting on, state becomes `.waiting` and `togglePlay` starts the next paragraph
  - resuming restarts the current sentence; jumping keeps playing or paused as it was
  - the end of the book gives `.finished`
  - turning voice on restarts the sentence on the speech pacer; turning it off continues from the same word
  - a pacer failure pauses and sets `errorMessage`
  - the place is saved on pause, on a jump, and every 5 s of playback
- [ ] Run (FAIL), implement, run (PASS). Commit: `feat: add reading session and silent pacing`

### Task 6: Reading aloud

**Files:** Create `SpeechPacer.swift`, `VoiceCatalog.swift`, `App/SystemSpeechEngine.swift`, and tests with a fake engine.

**Interfaces:** Consumes `Pacer` and the speed mapping in `docs/voice-check.md`. Produces:

```swift
@MainActor public protocol SpeechEngine: AnyObject {
  var onRange: ((Int, NSRange) -> Void)? { get set }                 // first value is the utterance id
  var onDone: ((Int) -> Void)? { get set }
  var onError: ((Int, String) -> Void)? { get set }
  func speak(_ text: String, id: Int, voiceID: String, speed: Double)
  func stop()
}
public final class SpeechPacer: Pacer { public var voiceID: String; public var speed: Double; public init(engine: SpeechEngine, voiceID: String, speed: Double) }
public struct VoiceInfo: Sendable, Identifiable { public let id, name, language: String; public let quality: Int }
public func usableVoices(_ all: [VoiceInfo], excluded: Set<String>) -> [VoiceInfo]
public func defaultVoice(_ usable: [VoiceInfo], region: String) -> VoiceInfo?
```

- [ ] Write failing tests: one utterance per sentence; a range maps to the word containing it; callbacks with an old id are ignored after ten rapid jumps; the last sentence ends with `onFinish`; only `com.apple.voice.*` English voices are listed, minus those that failed the voice check; the default is the best quality, then the system region, then Samantha; a saved voice that is gone falls back to the default; no usable voice reports a failure.
- [ ] Run (FAIL), implement, run (PASS). `SystemSpeechEngine` wraps `AVSpeechSynthesizer` and reports an error if nothing starts within 3 s.
- [ ] Commit: `feat: read aloud with word-following highlight`

### Task 7: Reading window

**Files:** Create `LineWindow.swift` and tests, `App/ReaderView.swift`, `App/ParagraphView.swift`, `App/ControlsView.swift`.

**Interfaces:** Consumes `ReaderSession` and `Navigator.progress`. Produces:

```swift
public func visibleLines(count: Int, current: Int, above: Int, below: Int, capacityAbove: Int, capacityBelow: Int) -> ClosedRange<Int>
struct ParagraphView: NSViewRepresentable                            // draws with NSLayoutManager
```

- [ ] Write failing tests for `visibleLines` (zero-based): 10 lines, current 4, 1 above, 2 below, ample capacity gives `3...6`; it clamps at both ends; zero capacity gives only the current line. Run (FAIL), implement, run (PASS).
- [ ] Build `ParagraphView`: current line at a fixed height, current sentence bright, the rest dimmed, current word on a rounded marker, headings bold. A word broken across lines counts as being on its first line.
- [ ] Build the window as in the approved mockup: title and chapter name on top, controls, and two progress bars. Space, arrows and buttons follow the spec. Clicking the chapter name opens the contents list. Percentages show only when paused and hovering over the bars.
- [ ] Fade the controls and Aa button 1.5 s after the last mouse movement during playback, but never while settings are open.
- [ ] Run the app with a generated sample book and compare screenshots, light and dark, with the mockup. Commit: `feat: add reading window`

### Task 8: Storage, settings and opening books

**Files:** Create `Storage.swift` and tests, `App/LibraryView.swift`, `App/SettingsPanel.swift`. Modify `App/FocusReaderApp.swift`, `project.yml` (EPUB file association).

**Interfaces, produces:**

```swift
public struct Settings: Codable, Equatable, Sendable {
  public var font: String, size: Double, dark: Bool?                 // nil until chosen: follow the system
  public var wpm: Int, listenSpeed: Double, linesAbove: Int, linesBelow: Int
  public var waitAfterParagraph: Bool, voiceOn: Bool, voiceID: String?
}
public struct RecentBook: Codable, Identifiable, Sendable { public let id, title: String; public var bookmark: Data, place: Position, lastOpened: Date }
@MainActor @Observable public final class Storage {
  public init(directory: URL)
  public var settings: Settings
  public private(set) var recents: [RecentBook]
  public func opened(_ book: Book, at url: URL) throws -> Position   // the saved place, or the start
  public func savePlace(_ p: Position, bookID: String)
  public func remove(bookID: String)
}
```

- [ ] Write failing tests: settings and places survive a reload; the same file under a new name keeps its place; recents are newest first; a corrupt storage file resets to defaults without a crash; numbers outside the allowed ranges are clamped.
- [ ] Run (FAIL), implement as JSON in Application Support, run (PASS).
- [ ] Build the opening screen (recents, Open button, drag and drop, open from Finder) and the settings panel. Settings apply immediately. A changed voice or listening speed restarts the sentence. The panel says that better voices can be downloaded in System Settings.
- [ ] Show one plain message per `ImportError` and keep the current screen. A missing file offers Locate and Remove. Books reopen paused at the start of the saved sentence. The place is also saved when the window closes.
- [ ] Commit: `feat: add library, settings and saved places`

### Task 9: Check the whole app

- [ ] Run all tests and a Release build. Expected: all pass, `BUILD SUCCEEDED`.
- [ ] With two Project Gutenberg EPUBs (one EPUB 2, one EPUB 3), check: open, play, wait mode, every jump, contents list, voice on and off mid-sentence, voice change, quit and reopen at the same place.
- [ ] Listen for five minutes and confirm the highlight stays with the voice. This step needs your ears.
- [ ] Fix what turns up, adding a test for each logic bug. Write a short `README.md` with build steps and keys. Commit.
- [ ] Have a fresh Sonnet reviewer check the whole branch, then ask you before merging.
