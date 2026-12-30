# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Focus Reader is a Mac EPUB reader. [README.md](README.md) covers requirements and use, and the
[design spec](docs/superpowers/specs/2026-12-30-focus-reader-design.md) what the app should do, and why.

## Commands

```sh
xcodegen generate   # writes FocusReader.xcodeproj and App/Info.plist from project.yml
xcodebuild -project FocusReader.xcodeproj -scheme FocusReader -configuration Debug -derivedDataPath build \
    -quiet build
swift test --package-path ReaderCore
swift test --package-path ReaderCore --filter ReaderSessionTests   # one suite (45 tests)
swift test --package-path ReaderCore --filter ReaderSessionTests/itOpensPausedAtTheStartOfTheSavedSentence
swift format lint --strict --recursive App ReaderCore/Sources ReaderCore/Tests ReaderCore/Package.swift
swift format --in-place --recursive App ReaderCore/Sources ReaderCore/Tests ReaderCore/Package.swift
git config core.hooksPath .githooks   # turn on the pre-commit hook, once per clone
```

The project and `App/Info.plist` are generated and untracked: change `project.yml`, not them, and run
`xcodegen generate` again after adding files to `App/`. A `--filter` naming a test file also works:
`LineWindowTests` has no suite, and `SpeechPacerTests` also runs `SpeechRateTests` from the same file.

## Architecture

`ReaderCore/` is a Swift package with the logic and no UI or AVFoundation. `App/` is SwiftUI and AppKit
over it. Only ReaderCore has tests, so logic worth testing belongs there. Tests fake time and speech
through the `Scheduler` and `SpeechEngine` protocols.

**Flow.** `AppModel.open` runs `importEPUB` off the main actor (only the latest request wins).
`Storage.opened` returns the saved place, and `present` builds a `ReaderSession` with a new `TimerPacer` and
the app's one `SpeechPacer`. Keys and buttons call the session; views observe its `position` and `state`.

**Book model.** The importer reads files in spine order and divides chapters by the contents list (nav,
else NCX). A `Position` is (chapter, paragraph, word) indexes, and text ranges are UTF-16. Saved places are
those indexes, so a change to extraction or sentence/word splitting can move readers' places. The book id is
the SHA-256 of the file.

**Session and pacers.** `ReaderSession` owns position and state; a `Pacer` walks one paragraph
(`TimerPacer` silently, `SpeechPacer` aloud). A paragraph without words (an image note) gets no pacer, only
a timer. Stale callbacks must stay harmless, and each layer guards itself: the session listens only to the
`active` pacer, `TimerPacer` counts runs, `SpeechPacer` matches utterance ids and the engine its
`currentID`. Resuming, jumping and turning the voice on go to the start of a sentence.

**Word highlighting aloud** rests on measurements in [docs/voice-check.md](docs/voice-check.md):
- One utterance per sentence, as a longer one once returned a range that jumped backwards.
- The first word is lit on `didStart`, because its own callback is late.
- Ranges that would move back, or are over 60 units and run past their word, are ignored.
- Speed maps to utterance rate through a measured, non-linear table (`speechRate`).
- Only `com.apple.voice.*` English voices are offered, minus `failedVoiceSuffixes` (Moira groups words).
  Match by identifier suffix: macOS swaps voice versions, so `resolveVoice` falls back to another quality.

**`SystemSpeechEngine` workarounds**, not to be simplified away: no stop is sent within 50 ms of `speak`
(it can be ignored); synthesizers are never released (a late report can crash); watchdogs turn silence into
a visible error.

**Storage.** The session reports the place on a jump, on stopping and every 5 s while playing; `AppModel` also
saves on leaving a book or quitting. `Storage` writes each change at once. Undecodable JSON is moved aside to
`*.corrupt`; a file that cannot be read or moved is not written over in that run. Bad recent-book entries are
dropped after keeping a copy. `Settings` decodes field by field, so a new setting needs its own line in
`init(from:)` or it is never loaded back, and a numeric one a line in `clamped`.

**Playback and the app.** A window out of sight or sleeping screens pause silent reading only; Mac sleep
pauses both. A settings change restarts the sentence only if the voice or speed changed while reading aloud.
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
a plain Debug launch uses the real storage. With `-do` or `-snapshot` the voice reports nothing, so reading aloud does not advance.

## Committing

The hook (`.githooks/pre-commit`) acts only when Swift files, `project.yml`, `ReaderCore/Package.resolved`,
`.swift-format` or the hook are staged. It then lints, tests, generates the project and makes a Debug build.

- No partial commits of those files: any unstaged change or untracked file among them blocks the commit,
  related or not.
- `Package.resolved` is tracked. If the test step rewrites it, stage it and commit again.
- Git skips it for clean merges, cherry-picks and rebases, and with `--no-verify`: run the checks yourself.
