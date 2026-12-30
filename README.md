# Focus Reader

A Mac app for reading EPUB books a little at a time. It shows one paragraph, and of that only a few
lines, and moves a highlight through it word by word. It can also read aloud, with the highlight
following the voice. It works offline, with the voices that come with macOS.

It opens DRM-free EPUB 2 and EPUB 3 books. Pictures are noted and tables and footnotes are left
out. English only.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/reading-dark.png">
  <img src="docs/images/reading-light.png" width="720"
    alt="Four lines of a paragraph. The current sentence is bright, its first word is highlighted and the rest is dimmed.">
</picture>

## Why

Focus Reader is for people who lose focus and drift when reading long pages. It shows very little
text at a time and moves a highlight through it, so there is always one obvious place to look.

If you do drift, it should be easy to find your place again, so the window stays quiet, with no
moving counters. There is no account and no telemetry. It is deliberately not a library manager or
a note-taking tool, it does not open DRM-protected books, and it is only for the Mac.

## Install

There is no ready-made download. You build the app on your own Mac, which takes a few minutes and
needs no knowledge of Swift.

1. Get what the build needs:

   - macOS 26.
   - Xcode, the full app from the App Store, not only the Command Line Tools. Open it once so that
     it finishes setting up.
   - [XcodeGen](https://github.com/yonaskolb/XcodeGen), installed with [Homebrew](https://brew.sh):

     ```sh
     brew install xcodegen
     ```

2. Get the code:

   ```sh
   git clone https://github.com/babak4/focus-reader.git
   cd focus-reader
   ```

3. Build the app and copy it to Applications. The first build fetches two Swift packages, so it
   needs the internet. `make` itself comes with Xcode.

   ```sh
   make install
   ```

   To put the app somewhere else, add `INSTALL_DIR=folder`, naming a folder that exists.

4. Open Focus Reader from Applications.

It has been built on Apple silicon. The app is signed only to run on the Mac that built it, so to
use it on another Mac, build it there.

If the build says that `xcodebuild` needs Xcode, point your Mac at the full app, then build again:

```sh
sudo xcode-select -s /Applications/Xcode.app
```

### Update

Quit Focus Reader, then run this in the `focus-reader` folder. It replaces the old copy:

```sh
git pull
make install
```

### Uninstall

Quit Focus Reader, then run this in the `focus-reader` folder:

```sh
make uninstall
```

This removes the app and leaves `~/Library/Application Support/FocusReader`, which holds your
settings and places. Delete that folder too if you want. Your books are not touched.

If you installed with `INSTALL_DIR`, give it again when you update or uninstall.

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

## Development

[LICENSE.md](LICENSE.md) allows forks only for suggesting changes back to this repository.

Run the tests, or one suite of them:

```sh
make test
make test FILTER=ReaderSessionTests
```

To build the app without installing it, run `make build`. It ends up at
`build/Build/Products/Release/FocusReader.app`.

`make format` fixes the formatting, and `make check` runs the formatting check, the tests and a
Debug build. `make` on its own lists the other commands.

A pre-commit hook checks your commits. Turn it on once per clone:

```sh
make hooks
```

It runs when any of these are staged: Swift files, `project.yml`, `ReaderCore/Package.resolved`,
`.swift-format`, `Makefile` or the hook itself. It then runs `make lint`, `make test` and
`make debug`, and the first failure blocks the commit. It also blocks if the tests rewrite
`Package.resolved`, or while any of those files has changes that are not part of the commit, or is
untracked, so that what is tested is what you commit. Other commits, such as only docs, are not
checked. Git skips the hook for merges, cherry-picks and rebases that apply cleanly, and for
`git commit --no-verify`.

## Licence

Copyright © 2026 Babak Tourani. Free for your own use, learning and classroom teaching. No
commercial use, rollout in an organisation or changed copies without written permission.

This is a custom licence, not an open source one. The full terms are in [LICENSE.md](LICENSE.md).
