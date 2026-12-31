# Focus Reader: design

Status: approved. Date: 2026-12-30.

Items marked **(user)** were asked for or explicitly chosen by the user. Items marked **(proposed, accepted)** were suggested in conversation and accepted. Items marked **(call)** are the designer's and open to correction.

## Intent

This is for people who lose focus and drift when reading long pages. It is a Mac app that shows very little text at a time and moves a highlight through it word by word, so there is always one obvious place to look. It can also read aloud with the same highlight and controls.

When a decision is not covered here, choose whatever makes it easier to stay on the current sentence or to find it again after drifting.

## Goals

- Open DRM-free EPUB files and read them one paragraph at a time.
- Highlight words one at a time at a configurable speed.
- Read aloud, offline, using few resources.
- Always show where the reader is in the chapter and in the book.

## Non-goals

- Windows, web, phone or tablet versions; sync of any kind.
- Opening DRM-protected books.
- Library management: collections, tags, covers.
- Showing images, tables, footnotes or the publisher's layout.
- Languages other than English; sophisticated voice controls.
- Annotations, bookmarks, search, dictionary.

## Anti-goals

The app has failed, even if every feature works, if:

- the window itself distracts: moving counters, busy controls, unexpected stops;
- the highlight and the voice drift apart;
- after losing the thread, it is hard to find the place again.

## Constraints

- Developed on an Apple M3 with 16 GB memory, macOS 26, Xcode installed.
- Works fully offline. No account, telemetry or network use.
- Since changed: web pages are downloaded, and the reader may ask Claude about the text, which sends the question and passage to Anthropic, see [the ask design](2026-12-31-ask-claude-design.md).
- Speech uses voices supplied by macOS. No Ollama and no bundled speech model.
- Since changed: optional Kokoro voices were added, see [the integration plan](../../kokoro-integration-plan.md).

## Approaches

1. **Native Mac app, Swift/SwiftUI. Chosen by the user.** Direct access to macOS speech and its word-by-word callbacks, own window, lightest on resources. Cost: Mac only, and EPUB unpacking and parsing is our work.
2. **Local web page in a browser.** Fastest to build, mature EPUB libraries. Cost: lives among other tabs, a poor fit for someone who drifts; voice choice and word timing depend on the browser.
3. **Web interface in a desktop shell (Tauri or Electron).** Easier route to other platforms. Cost: most moving parts, and probably native speech code anyway.

For speech, Ollama was considered and dropped: it is built for text models, and macOS voices need no model loaded. A small dedicated speech model may be added later if the voices disappoint, so speech sits behind an interface.

## The reading window

~~~
 The Wind in the Willows · 1. The River Bank            Aa

      eyes, and splashes of whitewash all over his       (dim)
      aching back and weary arms. [Spring] was moving    (sentence bright)
      above and in the earth below and around him,       (bright)
      even his dark and lowly little house with its      (bright)

   ⏮ Para  ◀ Sentence   Pause   Sentence ▶  Para ⏭   ☐ Read aloud
 Chapter ━━━────────────────────────────────────────
 Book    ━──────────────────────────────────────────
~~~

- Only the current paragraph is shown **(user)**. Neighbouring paragraphs never appear, even when the current one is short **(proposed, accepted)**.
- Within it, only the current line plus a configurable number of lines above and below are visible **(user)**. "Line" means a line as laid out at the current font, size and window width. Defaults: 1 above, 2 below, range 0 to 5 each **(call)**.
- Sentence spotlight **(user, chosen from a working mockup)**: the current sentence is at full strength, other visible text is dimmed, and the current word has a marker-style background.
- The current line stays at a fixed height in the window and the text moves behind it **(proposed, accepted)**.
- Book title and chapter name at the top; two thin progress bars, chapter and book, at the bottom. No changing numbers while playing **(proposed, accepted)**. While paused, hovering over the bars shows percentages **(call)**.
- Progress is measured in words: words before the current one divided by total words in the chapter or book **(call)**.
- During playback, the controls and the Aa button fade after about 1.5 seconds without mouse movement, and return on mouse movement over the window or on pause. Title and bars stay. Controls do not fade while settings are open **(proposed, accepted)**.
- Clicking the chapter name opens the table of contents to jump to a chapter **(proposed, accepted; placement is a call)**.
- Since changed: the header became a bar with the voice, theme and settings, and speed moved to the bottom row, see [the top bar design](2026-12-30-top-bar-design.md).

## Reading behaviour

- Playback highlights one word at a time at the set speed **(user)**. Range 80 to 500 words per minute, default 200 **(call)**.
- The highlight lingers at punctuation: about 1.4 times a word at commas and semicolons, about 2 times at sentence ends **(proposed, accepted; values are calls)**.
- At the end of a paragraph there is a pause of about half a second, then the next paragraph appears and playback continues **(user: flowing is the default)**.
- A setting, "Wait after each paragraph", off by default, stops at the paragraph's end until the reader presses Space or Play, which moves to the next paragraph **(user)**.
- Chapters flow the same way. At the end of the book, playback stops **(call)**.
- Resuming after a pause restarts from the beginning of the current sentence **(proposed, accepted)**.

### Moving **(user, details proposed and accepted)**

| Action | Key | Button |
|---|---|---|
| Play / pause | Space | Play / Pause |
| Sentence back / forward | ← / → | ◀ Sentence / Sentence ▶ |
| Paragraph back / forward | ↑ / ↓ | ⏮ Para / Para ⏭ |

- Back, mid-sentence or mid-paragraph, goes to its start; pressed at the start, it goes to the previous one. While playing, the highlight leaves the first word too soon to press Back on it, so any of the first three words counts as the start; while paused only the first word does.
- Movement crosses paragraph and chapter boundaries. Sentence back from a paragraph's first sentence goes to the previous paragraph's last sentence.
- Jumping keeps the current state: playing continues from the new place, paused stays paused.

## Reading aloud

- A "Read aloud" checkbox turns the voice on and off **(user)**. All the same controls drive it **(user)**.
- With voice on, the voice sets the pace and the highlight follows the word being spoken, using the speech engine's word callbacks **(proposed, accepted)**.
- Ticking it while playing restarts the current sentence with sound. Unticking continues silently from the current word **(proposed, accepted)**.
- Silent reading and listening each remember their own speed **(proposed, accepted)**. The speed control adjusts whichever mode is active. Listening speed is shown as a multiplier, 0.5x to 2x, default 1x **(call)**, because voices do not follow an exact words-per-minute figure.
- The voice picker lists installed natural English voices, including enhanced and premium ones downloaded from Apple, with novelty voices (Bubbles, Zarvox and similar) left out **(proposed, accepted)**. Default is the best-quality installed voice, preferring the system's own English accent **(call)**. If the saved voice has been removed, fall back to the default **(call)**.
- A short line in settings says better voices can be downloaded in macOS System Settings **(call)**.
- Since changed: Kokoro voices are listed too, see [the integration plan](../../kokoro-integration-plan.md).
- Changing voice or listening speed while playing restarts the current sentence **(call)**.
- If speech fails to start, playback pauses and says so rather than running on silently **(call)**.
- Since changed: a voice menu, whose "None" means silent, replaced the checkbox and picker, and George (Kokoro) is the default where installed, see [the top bar design](2026-12-30-top-bar-design.md).

## Opening books

- The opening screen shows recently opened books and an Open button. An EPUB can also be dragged in **(proposed, accepted)** or opened from Finder **(call)**. No covers or collections.
- Each book reopens, paused, at the sentence where the reader stopped **(proposed, accepted)**. The place is saved on pause, on a jump, on closing and every few seconds during playback **(call)**.
- Books are identified by file content, so a moved or renamed file keeps its place. Files are read where they are, not copied. A recent book whose file is missing says so and offers to locate or remove it **(call)**.
- DRM-protected files get a clear message that the book is copy-protected and cannot be opened **(proposed, accepted)**. Embedded-font obfuscation alone is not DRM and must not trigger it **(call)**. Damaged or non-EPUB files get a plain error and leave the current screen intact **(call)**.

## Turning an EPUB into text

- Support EPUB 2 and EPUB 3. Reading order comes from the book's spine; chapter names from its table of contents (nav document or NCX).
- A chapter is the text from one chapter-level table-of-contents entry to the next, even if that spans several files or starts partway through one. Chapter-level means a top-level entry, unless its children start in different files (a Part, or an entry wrapping the whole book), in which case the children are the chapters **(call, in the approved plan)**. Text before the first entry forms an opening section. With no usable table of contents, each spine file is a chapter **(call)**. Sections nested inside a chapter appear in the jump list but do not split chapter progress **(call)**.
- Every heading, paragraph, list item, block quote paragraph and verse block becomes a "paragraph" for display and movement **(call)**. Headings are read like any other paragraph, in bold **(call)**.
- Italic and bold survive; all other publisher styling is dropped **(call)**.
- Images become a short "image skipped" note. Tables and footnote markers are skipped **(proposed, accepted)**. The note is shown on its own for about a second during playback, is not spoken, and does not count as words **(call)**.
- Sentences are split by the system's English language tools, so that "Mr. Smith" does not end a sentence. A sentence never crosses a paragraph boundary **(call)**.

## Settings

One small panel behind the Aa button, applied immediately and shared by all books **(proposed, accepted)**: font, size, theme (light or dark), speed, lines above, lines below, wait after each paragraph, voice.

- Fonts: a short list of readable ones that ship with macOS, such as Georgia, New York, San Francisco and Verdana **(call)**.
- Size: 16 to 34 points, default 23 **(call)**.
- On first launch the theme matches the system; after that it stays as chosen **(call)**.
- Since changed: the settings are no longer in one panel, see [the top bar design](2026-12-30-top-bar-design.md).
- Since changed: there is also a default for what a question is about, see [the ask design](2026-12-31-ask-claude-design.md).

## Parts

- **EPUB importer:** file in, plain book structure out (chapters, paragraphs, sentences, words). No interface code.
- **Reading position and movement:** pure logic for the current word, jumps and progress.
- **Pacer:** drives the position forward. Two interchangeable kinds, a timer and speech.
- **Reading view:** lays out the paragraph, finds the current line, dims, marks and positions it.
- **Storage:** settings, recent books, places.

The first four can each be tested alone. Automated tests should cover the importer (including malformed books), movement, progress and pacer switching; the look and the voice are checked by running the app.

## Risks to settle first

- **Word callbacks:** confirm with a small early test that the macOS speech callbacks report every word accurately across several voices and speeds. Exact highlighting beats voice quality: a voice that reports words late, grouped or not at all is left out of the list **(call, in the approved plan)**.
- **Line layout:** SwiftUI's plain text view does not expose line positions, so expect to use the system's lower-level text layout.

## Left to the builder

App name and icon, exact colours (starting from the mockup), animation curves, storage format, the choice of unzip library, minimum macOS version (this Mac's version is enough), and code structure within the parts above.
