# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Focus Reader is a Mac reader for EPUB books, PDFs and web pages. [README.md](README.md) covers requirements
and use, and the [design spec](docs/superpowers/specs/2026-12-30-focus-reader-design.md), written before PDFs
and web pages, what the app should do, and why.

## Commands

```sh
make            # lists the targets
make project    # writes FocusReader.xcodeproj and App/Info.plist from project.yml
make debug      # project, then the Debug build; `make build` is the Release build
make test
make test FILTER=ReaderSessionTests   # one suite (49 tests)
make test FILTER=ReaderSessionTests/itOpensPausedAtTheStartOfTheSavedSentence
make lint
make format     # rewrites the Swift files in place
make check      # lint, test, then debug
make install    # Release build into /Applications, or INSTALL_DIR=folder; `make uninstall` removes it
make hooks      # turn on the pre-commit hook, once per clone
./scripts/install-kokoro.sh   # Kokoro's model and voices; --uninstall removes what it installed
KOKORO_DIR=/path/folder ./scripts/install-kokoro.sh   # to try it elsewhere; the app does not look there
```

The project and `App/Info.plist` are generated and untracked: change `project.yml`, not them, and run
`make project` again after adding files to `App/`. The build is for Apple silicon only (`ARCHS`). A `FILTER`
naming a test file also works: `LineWindowTests` has no suite, and `SpeechPacerTests` also runs
`SpeechRateTests` from the same file.

The app icon is drawn by `swift scripts/make-icon.swift`: change the script, not the PNGs in `App/Assets.xcassets`.

## Architecture

`ReaderCore/` is a Swift package with the logic and no UI or AVFoundation. `App/` is SwiftUI and AppKit
over it. Only ReaderCore has tests, so logic worth testing belongs there. Tests fake time and speech
through the `Scheduler` and `SpeechEngine` protocols.

**Flow.** `AppModel.open` runs `importDocument` (a file) or `importPage` (a web address) off the main actor.
Only the latest request wins, and it cancels the one before, download and all. A page opened from the recent
books is read from its kept copy; typing its address, dropping its link or Reload downloads it again.
`Storage.opened` returns the saved place, and `present` builds a `ReaderSession` with a new `TimerPacer` and
the app's one `SpeechPacer`. Keys and buttons call the session; views observe its `position` and `state`.

**Book model.** `DocumentImporter` tells EPUB from PDF by a file's first bytes, then by its name. The EPUB
importer reads files in spine order and divides chapters by the contents list (nav, else NCX). `PDFImporter`
takes printed lines from PDFKit, `PDFTextCleanup` rebuilds paragraphs, and chapters come from the outline,
else the headings. `WebImporter` downloads an address and reads it as a PDF, EPUB, text file or web page, in
which `ArticleExtractor` finds the article. A `Position` is (chapter, paragraph, word) indexes, and text
ranges are UTF-16. Saved places are those indexes, so a change to EPUB extraction, PDF cleanup, article
extraction or sentence/word splitting can move readers' places. A file's book id is its SHA-256.

Not to be simplified away:
- A web book's id comes from the address asked for (`webBookID`), not the content or where redirects end, so
  that a changed page or redirect does not lose the place.
- Running heads (`strippingFurniture`) are first or last lines, compared without digits, that recur on much
  of a PDF or on pages close together. A line at heading size is never one, nor is a heading the outline
  names on the page it leads to. It looks again at what it uncovers, up to 4 lines an edge, and from then on
  only the very same words count, as does a label that is nearly all number at the first look.
- A PDF heading is 1.25 times the body size, or 1.1 times and all bold or named like a section
  (`isSectionName`): PDFKit's stand-ins for embedded fonts, LaTeX's among them, are never bold.
- PDFKit can raise (nil `NSFont`) from `page.attributedString` when pages are read on several threads, and
  Swift cannot catch it. So it is called through `PDFKitShim` (Objective-C, with nothing but it and Apple
  frames under the throw), asked up to 3 times, then the page is read from `page.string` without fonts.
  Ask PDFKit for attributed strings only that way. `importPDF`'s lock makes the raise much rarer.
- Lines at right angles to most of their page are dropped (arXiv stamps). PDFKit can join such a stamp to a
  line of the text, so `readLines` splits a far too tall line by place.
- `ArticleExtractor.mainContent` picks the article in a fixed order: within a `main` with enough text, its
  titled `article`, else one with most of its text, else all of it; without such a `main`, the titled
  `article`, a long enough one, a list of entries, then the best-scoring block.
- The id of a section, or one that says what its heading says, does not mark it as noise (`noiseTokens`):
  `<section id="cookies">` is part of the article.
- Blocks of links with next to nothing else are dropped (language lists, categories), unless under 200
  letters besides headings would be left; a sentence made of links stays. A page that yields no words, or
  under 200 letters outside links and headings while its tables hold that many, is read again with its tables
  as blocks, and that reading is kept if it has more.
- Web pages are parsed on a thread with an 8 MB stack: a task's overflows a few hundred elements deep.
- Web text is decoded by `decodeWebText`, not the EPUB's `decodeText`.
- `project.yml` turns App Transport Security off (`NSAllowsArbitraryLoads`), for `http` addresses.
- `OpenURLSheet` asks the system whether the clipboard looks like an address (`detectedPatterns`) before
  reading it, or macOS shows its paste alert.

**Session and pacers.** `ReaderSession` owns position and state; a `Pacer` walks one paragraph
(`TimerPacer` silently, `SpeechPacer` aloud). A paragraph without words (an image note) gets no pacer, only a
timer. A jump from the wait after a paragraph plays on, but with the contents list or ask panel open only once
that closes. Stale callbacks must stay harmless, and each layer guards itself: the session listens only to the
`active` pacer, `TimerPacer` counts runs, `SpeechPacer` matches utterance ids and the engine its `currentID`.
Resuming, jumping and turning the voice on go to the start of a sentence.

**Word highlighting aloud** rests on measurements in [docs/voice-check.md](docs/voice-check.md):
- One utterance per sentence, as a longer one once returned a range that jumped backwards.
- The first word is lit on `didStart`, because its own callback is late.
- Ranges that would move back, or are over 60 units and run past their word, are ignored.
- Speed maps to utterance rate through a measured, non-linear table (`speechRate`).
- Kokoro's George is the default voice where installed, else the best Apple one (`defaultVoice`).
- Of Apple's voices only `com.apple.voice.*` English ones are offered, minus `failedVoiceSuffixes` (Moira
  groups words). Match by identifier suffix: macOS swaps voice versions, so `resolveVoice` falls back to
  another quality.

**`SystemSpeechEngine` workarounds**, not to be simplified away: no stop is sent within 50 ms of `speak`
(it can be ignored); synthesizers are never released (a late report can crash); watchdogs turn silence into
a visible error.

**Kokoro.** `HybridSpeechEngine` (in ReaderCore, so that it is tested) sends `kokoro.*` voices to
`KokoroSpeechEngine`, which works only with files `scripts/install-kokoro.sh` or the reader put in
Application Support. Not to be simplified away:
- `project.yml` pins exact versions and embeds `KokoroSwift`, a dynamic library. `make project` copies
  ReaderCore's `Package.resolved` into the generated project, or Xcode's pins and the tests' never agree.
- MLX's cache limit is 64 MB: left alone it grew to 11 GB.
- The model and voice checks in `KokoroFiles`: the package crashes or speaks noise on bad files. Only one
  model is accepted, by a digest of its tensors' names, types and shapes, so a new model needs a new digest
  there (and a new URL and checksum in the script).
- Quitting waits for synthesis under way, or the process crashes. It cannot be cancelled part way.
- The next sentence is prefetched, or there is a gap of up to a second or more. Prefetching stops at the
  paragraph's end.
- `KokoroText` rewrites what Kokoro drops or misreads (decimals, `%`, `&`, "21st", in-word hyphens,
  function words in a run of capitals) and maps it back.

**Asking Claude.** A `Discussion` is what was asked about one paragraph, over the `AskEngine` protocol.
`ClaudeEngine` (in ReaderCore, so that it is tested, against a stand-in shell script) runs one `claude -p`
for each conversation. Nothing is sent, and no process started, until the reader has asked and agreed, and
discussions are never written to disk. Not to be simplified away:
- `claudeArguments`: only Haiku 5.5, the user's choice (no `--fallback-model`). No tools, MCP servers,
  settings or saved sessions, so that text in a book can only ever produce words. Never
  `--bare`: it ignores the subscription.
- The environment is only `HOME`, `USER` and `PATH` (`claude`'s folder first, for npm's `node`), never the
  app's own, so that no `ANTHROPIC_API_KEY` bills a question.
- The process works in a new empty folder, as its path is sent.
- `F_SETNOSIGPIPE`: a write after the process has gone is to fail, not end the app.
- Each process has a run number and each question an id, so that what arrives late is ignored.
- Stop, a failure or a lost process leaves `hasConversation` false, which is what has the next process
  told the discussion so far.
- A failed exchange with part of an answer (or with something new typed) stays, to be asked again. Failed
  ones are not retold, so the passage must go with the next question if nothing else was told.
- While the agreement shows, `KeyCatcher` lets Space through: it must not start reading. Continue is not the
  default button, so that a held Return cannot agree unseen.
- Closing the contents list or the ask panel carries on only when neither is open (`ReaderSession`'s set of
  interruptions).
- `updateMenus` on `canToggleAsk`: without it ⌘K stays disabled after a book opens.

**Storage.** The session reports the place on a jump, on stopping and every 5 s while playing; `AppModel` also
saves on leaving a book or quitting. `Storage` writes each change at once. A web page's entry has a `webURL`
and no bookmark, and what was downloaded is kept in `cache/`, which removing the entry deletes. Only `url-`
ids become file names there, as ids are read from a file. Undecodable JSON is moved aside to
`*.corrupt`; a file that cannot be read or moved is not written over in that run. Bad recent-book entries are
dropped after keeping a copy. `Settings` decodes field by field, so a new setting needs its own line in
`init(from:)` or it is never loaded back, and a numeric one a line in `clamped`.

**Playback and the app.** A window out of sight or sleeping screens pause silent reading only; Mac sleep
pauses both. For reading aloud the settings lead and the session follows: the voice menu changes only the
settings (`chooseVoice`, nil being None), and `applySettings` sets `session.voiceOn` from `AppModel.isAloud`.
A settings change restarts the sentence only if the voice or speed changed while reading aloud.
`ParagraphView` uses AppKit's `NSLayoutManager` for line positions, and lays out again only for a new
paragraph, style or width.

## Checking the UI

Debug builds take launch arguments, listed at the top of `App/DebugSnapshot.swift`. Run the binary itself:

```sh
build/Build/Products/Debug/FocusReader.app/Contents/MacOS/FocusReader \
    -sample -position 0,1,0 -do key:right,wait:1 -snapshot /path/out.png
```

It prints the state after each action, writes the image and quits. Runs with any of `-sample`, `-recents`,
`-open`, `-locate`, `-settings`, `-storage`, `-do` or `-snapshot` keep their data apart from the reader's own;
a plain Debug launch uses the real storage. Runs start aloud, and with `-do` or `-snapshot` the voice reports
nothing, so playback does not advance: for silent playback give `-do key:quiet` first. In those runs Claude
is canned too (the `ask:` actions), and the real `claude` is never started.

## Committing

The hook (`.githooks/pre-commit`) acts only when Swift files, `project.yml`, `ReaderCore/Package.resolved`,
`.swift-format`, `Makefile` or the hook are staged. It then runs `make lint`, `make test` and `make debug`.

- No partial commits of those files: any unstaged change or untracked file among them blocks the commit,
  related or not.
- `Package.resolved` is tracked. If the test step rewrites it, stage it and commit again.
- Git skips it for clean merges, cherry-picks and rebases, and with `--no-verify`: run `make check` yourself.
