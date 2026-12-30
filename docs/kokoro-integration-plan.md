# Kokoro TTS Integration Plan

**Goal:** Add offline, local [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M) English neural voices alongside Apple's `AVSpeechSynthesizer` inside Focus Reader's existing voice system. Kokoro voices appear in the **Aa → Voice** picker clearly labeled as `<Name> (Kokoro)` (for example, `Bella (Kokoro)`, `George (Kokoro)`, `Heart (Kokoro)`), with word-by-word highlighting and native listening-speed control.

**Architecture:** Keep `ReaderCore` pure Swift with no MLX/Metal dependencies so `swift test --package-path ReaderCore` stays fast and headless. Add `KokoroSwift` (from `mlalma/kokoro-ios`, backed by MLX-Swift and `MisakiSwift` for pure-Swift English G2P) to the `FocusReader` app target only. Introduce a `KokoroSpeechEngine` and a `HybridSpeechEngine` that implements the existing `SpeechEngine` protocol, routing `kokoro.*` voice IDs to Kokoro and `com.apple.voice.*` IDs to `SystemSpeechEngine`. If Kokoro model files are not installed, Kokoro voices are simply omitted and Apple system voices continue working unchanged.

**Tech Stack:** Swift 6, macOS 26.0 (Apple Silicon / `arm64`), XcodeGen, `KokoroSwift` (`mlalma/kokoro-ios` >= `1.0.8` for token timestamps), `MisakiSwift`, `MLX-Swift`, `AVAudioEngine`.

---

## Global Constraints

- Follow existing formatting rules: 4-space indentation, 110-character line limit, `swift format lint --strict` must pass.
- Do not commit model weights or `.npy`/`.safetensors` files to git.
- Keep `ReaderCore` free of MLX/AVAudioEngine/CoreML dependencies so unit tests run without GPU/Metal or model downloads.
- Automated debug runs (`-snapshot`, `-do`) must continue using `SilentEngine`.
- Preserve graceful fallback: missing or deleted Kokoro files must never crash the app or break Apple voices.

---

## Extra Software & Asset Installation Requirements

This section captures everything that must be installed by developers or end users, so `README.md` and setup docs can be updated accurately as part of the implementation.

### 1. Hardware & Build Prerequisites (Developers)

- **Apple Silicon Mac (`arm64`)**: MLX runs inference on the Apple Silicon GPU via Metal.
- **macOS 26.0+ & Xcode (with Metal toolchain)**: `xcodebuild` is required because `mlx-swift` compiles Metal shaders (`.metallib`); bare `swift build` is not sufficient for the app target.
- **XcodeGen** (`brew install xcodegen`): already required by the project.
- **Swift Packages (fetched automatically on first build)**:
  - `https://github.com/mlalma/kokoro-ios.git` (`KokoroSwift`, version `>= 1.0.8`)
  - Transitive dependencies resolved by SPM: `mlx-swift`, `MisakiSwift` (pure-Swift English G2P — **no Python and no `espeak-ng` installation required**).

### 2. Model & Voice Assets (Users & Developers)

Because the model weights are ~327 MB, they are installed outside the app bundle in Focus Reader's existing Application Support folder:

```text
~/Library/Application Support/FocusReader/Kokoro/
├── kokoro-v1_0.safetensors   (~327 MB, Kokoro-82M weights)
└── voices/
    ├── af_bella.npy          (~500 KB each)
    ├── af_heart.npy
    ├── af_nicole.npy
    ├── af_sarah.npy
    ├── af_sky.npy
    ├── am_adam.npy
    ├── am_michael.npy
    ├── bf_emma.npy
    ├── bf_isabella.npy
    ├── bm_george.npy
    └── bm_lewis.npy
```

*(Exact filename format—individual `.npy` files vs. a single `voices.npz` archive—should be confirmed against the pinned `KokoroSwift` release during Task 3 and documented consistently in `README.md` and the installer script.)*

- **Download source:** Pre-converted Swift-compatible weights and English voice embeddings from Hugging Face (e.g., `mweinbach/Kokoro-82M-Swift` or `hexgrad/Kokoro-82M`, Apache 2.0 licensed).
- **Installation method:** Provide a small, dependency-free shell script `scripts/install-kokoro.sh` (using built-in `curl` and `shasum`) plus manual instructions in `README.md` so users can install or remove Kokoro voices with one command. No Python, Homebrew, or Hugging Face CLI is required for end users.
- **Hot-reload in the app:** Because `AppModel.toggleSettings()` calls `readVoices()` each time **Aa** is opened, newly installed Kokoro files appear in the Voice picker immediately without restarting Focus Reader.

---

## Implementation Tasks

### Task 1: Support Kokoro Voices in `VoiceCatalog` (`ReaderCore`)

**Files:**
- Modify `ReaderCore/Sources/ReaderCore/VoiceCatalog.swift`
- Modify `ReaderCore/Tests/ReaderCoreTests/VoiceCatalogTests.swift`

**Details:**
- [ ] Define a clear voice ID prefix for Kokoro voices: `kokoro.` with format `kokoro.<language>.<voiceKey>`, e.g.:
  - `kokoro.en-US.af_heart` → display name `Heart (Kokoro)`
  - `kokoro.en-US.af_bella` → display name `Bella (Kokoro)`
  - `kokoro.en-GB.bm_george` → display name `George (Kokoro)`
- [ ] Update `usableVoices(_:excluded:)` in `VoiceCatalog.swift` to include voices with either `com.apple.voice.` or `kokoro.` prefixes (still restricted to `language.hasPrefix("en-")`).
- [ ] Ensure every Kokoro voice always carries the ` (Kokoro)` suffix in its display name (even when there is only one voice with that base name), while Apple voices keep their existing naming rules (`(Enhanced)` / `(Premium)` only when multiple qualities exist).
- [ ] Sort voices cleanly in name order (using the plain base name, with `(Kokoro)` distinct from Apple voices if a name ever collides).
- [ ] Verify `defaultVoice(_:region:)` and `resolveVoice(saved:usable:region:)`:
  - If the user has explicitly selected a Kokoro voice, `resolveVoice` preserves it across launches.
  - If the user deletes the Kokoro folder later, `resolveVoice` falls back cleanly to the best available system voice.
  - Keep Apple's quality-based default selection predictable (set Kokoro `quality` deliberately—e.g., `quality: 3` or keep `defaultVoice` preferring system voices unless Kokoro is selected; document the chosen behavior in `VoiceCatalog.swift` and tests).
- [ ] Add unit tests in `VoiceCatalogTests.swift`:
  - Kokoro English voices are included and formatted as `<Name> (Kokoro)`.
  - Non-English Kokoro voices (if ever passed in) are filtered out.
  - Saved Kokoro voice is kept when present and falls back to default Apple voice when removed.
  - Name collision between an Apple voice and a Kokoro voice keeps both distinct.
- [ ] Run `swift test --package-path ReaderCore` and confirm all tests pass.

---

### Task 2: Token-to-Word Timestamp Alignment (`ReaderCore`)

**Files:**
- Create `ReaderCore/Sources/ReaderCore/KokoroTiming.swift`
- Create `ReaderCore/Tests/ReaderCoreTests/KokoroTimingTests.swift`

**Details:**
- `SpeechPacer` relies on `SpeechEngine.onRange(id, NSRange)` (UTF-16 range within the sentence passed to `speak(...)`) to advance the word highlight.
- [ ] Define a small value type in `ReaderCore` for raw token timings from Kokoro:
  ```swift
  public struct TimedToken: Sendable, Equatable {
      public let text: String
      public let start: TimeInterval
      public let end: TimeInterval
  }
  ```
- [ ] Implement a pure function `wordTimings(for sentence: String, tokens: [TimedToken], totalDuration: TimeInterval) -> [(time: TimeInterval, range: NSRange)]`:
  - Walk the UTF-16 word ranges of `sentence` and match against `tokens` in order (handling punctuation, contractions like `don't`, hyphenated words, and smart quotes).
  - Guarantee monotonically non-decreasing timestamps and valid in-bounds `NSRange`s.
  - Provide a proportional character-length fallback if `tokens` is empty or fails to align, so highlighting never freezes on unusual text (numbers, abbreviations, symbols).
- [ ] Add thorough unit tests in `KokoroTimingTests.swift` covering standard sentences, punctuation, contractions, hyphens, repeated words, empty tokens (fallback), and scaled durations (0.5× and 2.0× speed).
- [ ] Run `swift test --package-path ReaderCore` and confirm all tests pass.

---

### Task 3: Add `KokoroSwift` Dependency & Voice Asset Store (`App`)

**Files:**
- Modify `project.yml`
- Create `App/KokoroVoiceStore.swift`

**Details:**
- [ ] Add `KokoroSwift` package to `project.yml` under `packages:` and link the `KokoroSwift` product to the `FocusReader` target (not `ReaderCore`):
  ```yaml
  packages:
    ReaderCore:
      path: ReaderCore
    kokoro-ios:
      url: https://github.com/mlalma/kokoro-ios.git
      from: "1.0.8"
  ```
- [ ] Verify the exact API surface of the resolved `KokoroSwift` version (model loading signature, voice embedding loading format `.npy`/`.npz`, `generateAudio` return type with token timestamps, and speed parameter).
- [ ] Create `App/KokoroVoiceStore.swift`:
  - Resolves `~/Library/Application Support/FocusReader/Kokoro/` (with an optional override for debug runs if needed).
  - Checks that the model weight file exists and is non-empty before advertising any Kokoro voices.
  - Maps known English voice keys to curated display names and locales:
    - `af_*` / `am_*` → `en-US` (e.g., `af_heart` → `Heart`, `af_bella` → `Bella`, `af_nicole` → `Nicole`, `af_sarah` → `Sarah`, `af_sky` → `Sky`, `am_adam` → `Adam`, `am_michael` → `Michael`)
    - `bf_*` / `bm_*` → `en-GB` (e.g., `bf_emma` → `Emma`, `bf_isabella` → `Isabella`, `bm_george` → `George`, `bm_lewis` → `Lewis`)
    - Any additional English `af_`/`am_`/`bf_`/`bm_` voice files dropped into the folder are also auto-discovered by capitalizing the key suffix.
  - Returns `[VoiceInfo]` with `id: "kokoro.<lang>.<key>"` and `name: "<Name>"` (formatted to `<Name> (Kokoro)` by `VoiceCatalog`).
- [ ] Run `xcodegen generate` and verify a Debug build succeeds via `xcodebuild`.

---

### Task 4: Implement `KokoroSpeechEngine` (`App`)

**Files:**
- Create `App/KokoroSpeechEngine.swift`

**Details:**
- [ ] Implement `@MainActor final class KokoroSpeechEngine: SpeechEngine`:
  - **Lazy initialization:** Load `KokoroTTS(modelPath: ..., g2p: .misaki)` asynchronously on a dedicated background actor/queue on the first `speak(...)` call, not at app launch. Cache the loaded engine and loaded voice embeddings in memory for the session.
  - **Synthesis:** Run synthesis on the background worker, passing the sentence text, resolved voice embedding, language (`.enUS` or `.enGB`), and `speed` (clamped to Kokoro's supported range, e.g., `0.5...2.0`).
  - **Cancellation:** Track `currentID` and the in-flight synthesis `Task`. Calling `stop()` or starting a new `speak(...)` cancels any in-flight synthesis immediately and ignores late completions from stale IDs.
  - **Audio playback (`AVAudioEngine` + `AVAudioPlayerNode`):**
    - Convert Kokoro's 24 kHz mono `Float` samples into an `AVAudioPCMBuffer`.
    - Schedule the buffer on `AVAudioPlayerNode`, start `AVAudioEngine` if not running, and fire `onStart?(id)`.
    - In the buffer completion callback (`.dataPlayedBack`), hop to `@MainActor`, verify `currentID == id`, and fire `onDone?(id)`.
  - **Word highlighting (`onRange`):**
    - Convert Kokoro's token timestamps using `wordTimings(for:tokens:totalDuration:)` from Task 2.
    - While playing, poll `playerNode.playerTime(forNodeTime:)` at ~30–60 Hz (e.g., a lightweight `Task` sleeping ~20 ms) to emit `onRange?(id, range)` as playback crosses each word's start timestamp. Cancel the tracker on `stop()` or completion.
  - **Error handling:** If the model file is missing, fails to load, or synthesis throws, call `onError?(id, message)` with a clear, user-readable message (never fail silently).
  - **Sleep / interruption safety:** `ReadingWindowView` already pauses playback on system sleep; ensure `AVAudioEngine` restarts cleanly on the next `speak(...)` after wake or audio output device changes.

---

### Task 5: Wire `HybridSpeechEngine`, `AppModel`, and `SettingsPanel`

**Files:**
- Create `App/HybridSpeechEngine.swift`
- Modify `App/FocusReaderApp.swift`
- Modify `App/AppModel.swift`
- Modify `App/SettingsPanel.swift`

**Details:**
- [ ] Create `App/HybridSpeechEngine.swift` conforming to `SpeechEngine`:
  - Holds `system: SystemSpeechEngine` and `kokoro: KokoroSpeechEngine`.
  - Routes `speak(text, id, voiceID, speed)` to `kokoro` if `voiceID.hasPrefix("kokoro.")`, otherwise to `system`.
  - Always calls `stop()` on the previously active engine before speaking on the other, preventing overlapping audio when the user switches voices mid-sentence.
  - Forwards `onStart`, `onRange`, `onDone`, `onError` from whichever engine is active.
- [ ] Update `FocusReaderApp.swift` to construct `AppModel` with `HybridSpeechEngine()` (keeping `SilentEngine()` for automated `-snapshot` / `-do` debug runs).
- [ ] Update `AppModel.readVoices()` in `AppModel.swift` to combine `SystemSpeechEngine.installedVoices() + KokoroVoiceStore.installedVoices()` before passing to `usableVoices(_:excluded:)`.
- [ ] Update the voice helper caption in `SettingsPanel.swift`:
  - When Kokoro voices are installed: keep the caption concise (e.g., *"More voices can be downloaded in System Settings or added via Kokoro."*).
  - When no Kokoro voices are installed: keep the existing System Settings hint (or briefly mention Kokoro support as documented in the README).

---

### Task 6: Seamless Sentence Transitions (Optional Prefetch)

**Files:**
- Optionally modify `ReaderCore/Sources/ReaderCore/SpeechPacer.swift`
- Optionally modify `App/KokoroSpeechEngine.swift` and `App/HybridSpeechEngine.swift`

**Details:**
- [ ] Measure the actual pause between consecutive sentences when reading aloud with Kokoro on Apple Silicon.
- [ ] If the inter-sentence synthesis gap is noticeable (> ~150 ms):
  - Add an optional `func prefetch(_ text: String, voiceID: String, speed: Double)` method with a default empty implementation on `SpeechEngine`.
  - Have `SpeechPacer` call `engine.prefetch(...)` for the next sentence in the paragraph as soon as the current sentence starts playing.
  - Cache the most recently prefetched `(text, voiceID, speed) -> (audioBuffer, wordTimings)` entry inside `KokoroSpeechEngine` and consume it on the next matching `speak(...)` call.

---

### Task 7: Installation Script & Documentation Updates

**Files:**
- Create `scripts/install-kokoro.sh` (executable, mode `755`)
- Modify `README.md`
- Modify `docs/voice-check.md`

**Details:**
- [ ] Create `scripts/install-kokoro.sh`:
  - Downloads the Kokoro-82M `.safetensors` model and curated English voice files into `~/Library/Application Support/FocusReader/Kokoro/`.
  - Uses only macOS built-in tools (`curl`, `mkdir`, `shasum`).
  - Supports re-running safely (skips files that already exist and match expected size/checksum) and an `--uninstall` flag to remove the folder cleanly.
- [ ] Update `README.md`:
  - **Build section:** Note that building requires an Apple Silicon Mac (for MLX / Metal shaders) and Xcode, and that the first build also fetches `KokoroSwift` (plus `mlx-swift` and `MisakiSwift`).
  - **Better voices section:** Add a **Kokoro neural voices (offline)** subsection explaining:
    1. How to install the model and English voice files (`./scripts/install-kokoro.sh` or manual download into `~/Library/Application Support/FocusReader/Kokoro/`).
    2. How much disk space is required (~335 MB).
    3. How to pick a `<Name> (Kokoro)` voice in **Aa → Voice** (no app restart needed).
    4. How to remove Kokoro files if desired.
  - **Licence section:** Add brief third-party attribution for Kokoro-82M, `KokoroSwift`, and `MisakiSwift` (Apache 2.0 / MIT).
- [ ] Update `docs/voice-check.md` with a Kokoro verification section recording tested voices, word-by-word highlight accuracy, and speed range (`0.5×`–`2.0×`).

---

### Task 8: Verification & QA

- [ ] Run formatting & lint check:
  ```sh
  swift format lint --strict --recursive App ReaderCore/Sources ReaderCore/Tests ReaderCore/Package.swift
  ```
- [ ] Run unit tests:
  ```sh
  swift test --package-path ReaderCore
  ```
- [ ] Regenerate project and build both Debug and Release configurations:
  ```sh
  xcodegen generate
  xcodebuild -project FocusReader.xcodeproj -scheme FocusReader -configuration Debug -derivedDataPath build build
  xcodebuild -project FocusReader.xcodeproj -scheme FocusReader -configuration Release -derivedDataPath build build
  ```
- [ ] Manual end-to-end verification:
  - **Without Kokoro installed:** App launches cleanly; **Aa → Voice** lists only Apple voices; reading aloud works with no errors.
  - **Install while app is open:** Run `./scripts/install-kokoro.sh`, open **Aa**, confirm `<Name> (Kokoro)` voices appear immediately.
  - **Playback & highlighting:** Select `Heart (Kokoro)` or `George (Kokoro)`, press Space; confirm audio starts promptly and the highlight tracks word-by-word across punctuation and contractions.
  - **Speed slider:** Drag listening speed across `0.5×`, `1.0×`, `1.5×`, `2.0×`; confirm pace changes naturally and highlight stays in sync.
  - **Navigation & interruption:** Press Space, ←, →, ↑, ↓ rapidly during playback; confirm audio stops immediately with no overlapping speech or crashes.
  - **Voice switching:** Switch from a Kokoro voice to an Apple voice and back mid-book; confirm clean handoff and persistence across relaunch.
  - **Uninstall fallback:** Remove `~/Library/Application Support/FocusReader/Kokoro`, relaunch; confirm app falls back cleanly to a system voice without error banners.
