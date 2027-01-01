# Focus Reader

A Mac app for reading EPUB books, PDFs and web pages a little at a time. It shows one paragraph,
and of that only a few lines, and moves a highlight through it word by word. It can also read
aloud, with the highlight following the voice, using the voices that come with macOS or, if you
install them, the Kokoro neural voices. Apart from downloading web pages, and questions you choose
to [ask Claude](#ask-about-the-text), it works offline.

It opens:

- DRM-free EPUB 2 and EPUB 3 books.
- PDFs that hold text. Page numbers, running heads and feet, and text printed sideways in a margin
  are left out where the app can tell them apart.
- Web pages: the article on a page, or a link straight to a PDF, an EPUB or a text file.

In EPUB books and web pages, pictures are noted and tables and footnotes are left out. On web
pages, comment threads, menus and lists of nothing but links are left out too. English only.

It cannot read scanned PDFs that are only pictures of pages (there is no OCR), password-protected
PDFs, or web pages that need JavaScript, a login or a subscription to show their text.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/reading-dark.png">
  <img src="docs/images/reading-light.png" width="720"
    alt="Four lines of a paragraph. The current sentence is bright, its first word is highlighted and the rest is dimmed.">
</picture>

## Why

Focus Reader is for people who lose focus and drift when reading long pages. It shows very little
text at a time and moves a highlight through it, so there is always one obvious place to look.

If you do drift, it should be easy to find your place again, so the window stays quiet, with no
moving counters. The app has no account of its own and no telemetry. It is deliberately not a
library manager or a note-taking tool, it does not open DRM-protected or password-protected files,
and it is only for the Mac.

## Install

There is no ready-made download. You build the app on your own Mac, which takes a few minutes and
needs no knowledge of Swift. The build needs about 1.5 GB of free disk space.

1. Get what the build needs:

   - A Mac with Apple silicon (M1 or later), running macOS 26. MLX, which runs the Kokoro voices,
     needs it for its Metal shaders.
   - Xcode, the full app from the App Store, not only the Command Line Tools. Open it once so that
     it finishes setting up.
   - Xcode's Metal toolchain, a separate download:

     ```sh
     xcodebuild -downloadComponent MetalToolchain
     ```

     If this command, or any later one, says that `xcodebuild` needs Xcode, point your Mac at the
     full app, then run the command again:

     ```sh
     sudo xcode-select -s /Applications/Xcode.app
     ```

   - [XcodeGen](https://github.com/yonaskolb/XcodeGen), installed with [Homebrew](https://brew.sh):

     ```sh
     brew install xcodegen
     ```

2. Get the code:

   ```sh
   git clone https://github.com/babak4/focus-reader.git
   cd focus-reader
   ```

3. Build the app and copy it to Applications. The first build fetches the Swift packages it uses,
   among them KokoroSwift, MLX Swift and MisakiSwift, so it needs the internet. `make` itself comes
   with Xcode. The build prints many warnings about MLX, which are harmless.

   ```sh
   make install
   ```

   To put the app somewhere else, add `INSTALL_DIR=folder`, naming a folder that exists.

4. Open Focus Reader from Applications.

The app is signed only to run on the Mac that built it, so to use it on another Mac, build it
there.

### Update

Quit Focus Reader, then run this in the `focus-reader` folder. It replaces the old copy, and keeps
your settings, places and Kokoro files:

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
settings, places and downloaded pages, and the Kokoro files if you installed them. Delete that folder
too if you want. To remove only the Kokoro files (333 MB), run
`./scripts/install-kokoro.sh --uninstall`, which keeps voices you added yourself. Your books are not touched.

If you installed with `INSTALL_DIR`, give it again when you update or uninstall.

## Use

Open a book or PDF with the Open button, by dragging the file onto the window, or from Finder with
Open With. Open a web page with **Open URL…** (⌘L), or by dragging a link onto the window. Each
reopens at the sentence where you stopped.

Only the pages you open are downloaded, and no cookies are sent from your browser or kept. A copy
of each is saved, so that reopening it from your books needs no internet. To fetch it afresh, choose
**Reload** from its right-click menu; if the page has changed, your place may move.

The bar at the top has:

- The book's title, and the chapter's name, which lists the contents.
- The voice menu. **None** turns reading aloud off.
- A switch for the light or dark theme.
- The reading options, behind the icon with lines and arrows: lines shown above and below the
  current one, whether to wait after each paragraph, and, where you can
  [ask about the text](#ask-about-the-text), what a question is about.
- **Aa**, for the font and size.
- **Books**, which goes back to your books.

The bottom row has the buttons to play and move, and the speed slider: words a minute when reading
silently, a multiple of the voice's pace when reading aloud. The app remembers each. With Claude
Code installed, it also has the **Ask** button.

Reading aloud is on at first, with George once Kokoro is installed. If reading aloud was off before,
it stays off (the voice menu says **None**) until you pick a voice.

| Key | What it does |
|---|---|
| Space | Play or pause |
| ← / → | Sentence back or forward |
| ↑ / ↓ | Paragraph back or forward |
| Esc | Close a panel |
| ⌘K | Ask about the text, or close that panel (needs Claude Code) |
| ⌘O | Open a file |
| ⌘L | Open a web address (Open URL…) |
| ⌘W | Close the book, then the window |
| ⌘Q | Quit |

Back goes to the start of the sentence or paragraph; pressed again, to the one before. While
playing, the first three words still count as the start.
After clicking a slider in a panel, the arrow keys move that slider until the panel is closed.
The speed slider never takes them. The lines above and below are set with the arrows over and under
their boxes, or typed in a box; Return hands the keys back to reading.

Settings and places are kept in `~/Library/Application Support/FocusReader`, and the copies of web
pages in its `cache` folder. Removing a page from the list deletes its copy. Your own files are
never deleted.

## Ask about the text

This is optional, for people who use their own Claude Code. It is not made or endorsed by Anthropic.

Press **Ask** (⌘K) and type a question about what you are reading, such as "What does this mean?".
Claude answers in plain English under the text, and you can ask follow-ups. Reading pauses while the
panel is open, and carries on when you close it if it was playing, or if you moved on with the panel
open while it waited after a paragraph. If an answer fails part way, what arrived stays, with an
**Ask again** button.

It needs [Claude Code](https://claude.com/claude-code), installed and signed in with your Claude
plan:

```sh
claude auth login
```

The app looks for the command at `~/.local/bin/claude`, `/opt/homebrew/bin/claude` and
`/usr/local/bin/claude`. If it is in none of these, there is no **Ask** button. After installing it,
switch to another app and back.

- Nothing is sent until you ask. The first time, the app says what is sent and waits for you to
  continue: your question and the passage go to Anthropic through Claude Code, with your account's
  email and basic details of this Mac.
- The passage is the paragraph you are reading, or only the sentence. Choose in the panel, and set
  the default under **Ask about** in the reading options.
- Questions count towards your Claude plan's limits.
- In the question box, Return asks, Shift-Return starts a new line, and Space and the arrows type as
  usual. Esc closes the panel. **Stop** ends an answer part way.
- A discussion lasts while you stay in the paragraph. Closing the panel keeps it, and moving to
  another paragraph, leaving the book or quitting ends it. It is never saved.

## Better voices

The voices that come installed are plain. Apple offers better ones, free:

1. Open System Settings, then Accessibility, then Read & Speak.
2. Open the list of voices for **System voice** and download an English voice marked Enhanced or
   Premium.
3. In Focus Reader, pick it from the voice menu in the top bar.

Which voices highlight word by word has been checked only for the installed ones
([docs/voice-check.md](docs/voice-check.md)). If the highlight jumps in groups of words with a new
voice, pick another.

### Kokoro neural voices (offline)

[Kokoro](https://huggingface.co/hexgrad/Kokoro-82M) is a small neural voice model that runs on your
Mac. Its files are not part of the app. To install the model and 11 English voices, run this in the
`focus-reader` folder:

```sh
./scripts/install-kokoro.sh
```

It downloads about 333 MB from huggingface.co into
`~/Library/Application Support/FocusReader/Kokoro`, and checks each file. Kokoro support also makes
the app itself about 40 MB larger.

If the app says Kokoro's files are missing or damaged, run the script again: it fetches only those of
its own files that need it. A damaged voice that you added yourself is not one of them, so download
that one again.

There is no need to restart the app. Voices marked (Kokoro), such as Heart (Kokoro), are in the
voice menu.

- While reading aloud with Kokoro the app uses about 1 to 2.5 GB of memory.
- The first sentence takes a moment to start, and longer the first time after a build.
- Kokoro plays 2× at about 1.75 times its normal pace.

To install by hand instead, put these in that folder:

- [`kokoro-v1_0.safetensors`](https://huggingface.co/mlx-community/Kokoro-82M-bf16/resolve/a71e4d38b236d968966a2002c4c895dbd12b1c3c/kokoro-v1_0.safetensors).
  It has to be this file: the app accepts no other model.
- In a folder named `voices`, the `.npy` files you want from
  [this list](https://huggingface.co/mweinbach/Kokoro-82M-Swift/tree/98623f832fc74ac3e2eaf2074171af7ac364b183/MLX_GPU/voices).

The app finds any other English voice from that list too, after either way of installing. English
ones have names beginning `af_` or `am_` (American) and `bf_` or `bm_` (British).

To remove the model and the voices the script installed:

```sh
./scripts/install-kokoro.sh --uninstall
```

Voices you added yourself are kept, and named. The app drops the removed voices when you next come
back to it or open a book.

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

The Kokoro voices rest on others' work, under its own licences:

- [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M), the model and voices: Apache 2.0.
- [KokoroSwift](https://github.com/mlalma/kokoro-ios): MIT.
- [MisakiSwift](https://github.com/mlalma/MisakiSwift): Apache 2.0.
- [MLX Swift](https://github.com/ml-explore/mlx-swift): MIT.
- [MLXUtilsLibrary](https://github.com/mlalma/MLXUtilsLibrary): Apache 2.0.
