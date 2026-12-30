# Focus Reader

A Mac app for reading EPUB books a little at a time. It shows one paragraph, and of that only a few
lines, and moves a highlight through it word by word. It can also read aloud, with the highlight
following the voice. It works offline, with the voices that come with macOS.

It opens DRM-free EPUB 2 and EPUB 3 books. Pictures are noted and tables and footnotes are left
out. English only.

## Build

You need macOS 26, Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`). The first build fetches two Swift packages.

```sh
xcodegen generate
xcodebuild -project FocusReader.xcodeproj -scheme FocusReader -configuration Release \
    -derivedDataPath build build
```

The app ends up at `build/Build/Products/Release/FocusReader.app`. Copy it to Applications if you
like. It is signed only to run on the Mac that built it.

Run the tests with:

```sh
swift test --package-path ReaderCore
```

A pre-commit hook checks your commits. Turn it on once per clone:

```sh
git config core.hooksPath .githooks
```

When Swift or project files are staged, it lints them with swift-format, runs the unit tests and
makes a Debug build of the app, and the first failure blocks the commit. It also blocks while any of
those files has changes that are not part of the commit, or is untracked, so that what is tested is
what you commit. Other commits, such as only docs, are not checked. Git skips the hook for merges,
cherry-picks and rebases that apply cleanly, and for `git commit --no-verify`. To fix the formatting:

```sh
swift format --in-place --recursive App ReaderCore/Sources ReaderCore/Tests ReaderCore/Package.swift
```

## Use

Open a book with the Open button, by dragging the file onto the window, or from Finder with Open
With. It reopens at the sentence where you stopped. **Aa** holds the settings, and clicking the
chapter's name lists the contents.

| Key | What it does |
|---|---|
| Space | Play or pause |
| ← / → | Sentence back or forward |
| ↑ / ↓ | Paragraph back or forward |
| Esc | Close the settings |
| ⌘O | Open a book |
| ⌘W | Close the book, then the window |
| ⌘Q | Quit |

Back goes to the start of the sentence or paragraph; pressed again, to the one before. While
playing, the first three words still count as the start.
After clicking a slider in the settings, the arrow keys move the slider until you press Esc.

Settings and places are kept in `~/Library/Application Support/FocusReader`.

## Better voices

The voices that come installed are plain. Apple offers better ones, free:

1. Open System Settings, then Accessibility, then Read & Speak.
2. Open the list of voices for **System voice** and download an English voice marked Enhanced or
   Premium.
3. In Focus Reader, open **Aa** and pick it under Voice.

Which voices highlight word by word has been checked only for the installed ones
([docs/voice-check.md](docs/voice-check.md)). If the highlight jumps in groups of words with a new
voice, pick another.

## Licence

Copyright © 2026 Babak Tourani. Free for your own use, learning and classroom teaching. No
commercial use, rollout in an organisation or changed copies without written permission.

This is a custom licence, not an open source one. The full terms are in [LICENSE.md](LICENSE.md).
