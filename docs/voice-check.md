# Voice check

Run on 2026-12-30: macOS 26.7.3 (25G342), Apple M3, Xcode 27.2.

**Gate: passed.** Five of the six installed voices pass. Moira fails and must be left out.

## Method

A throwaway Swift script (not in the repo) spoke this 40-word passage with `AVSpeechSynthesizer` at `volume = 0` and logged every `willSpeakRangeOfSpeechString` range and its time:

> The Mole had been working very hard all the morning, spring-cleaning his little home. First with brooms, then with dusters; then on ladders and steps and chairs, with a brush and a pail of whitewash; till he was very dusty.

- A word is a run of non-space characters, so "spring-cleaning" is one word.
- Each voice was run at rates 0.0, 0.5, 0.59 and 0.66, which are 0.5x, 1x, 1.5x and 2x the default pace.
- **Timing:** these voices give no word markers when rendering with `write`, so times were compared another way. The same utterance was rendered to a buffer, and each place where sound restarts after 120 ms of silence was compared with the nearest live callback. The check therefore covers the words that follow a pause (2 to 8 per run, fewest at 2x), not all 40. For the rest, the gaps between callbacks advance with the words and no burst of callbacks appears.
- Nobody listened to the audio.

## Results

Every installed `com.apple.voice.*` English voice. All have quality 1 (default).

| Identifier | Words reported (of 40) | Callbacks | In order | Callback behind sound, after a pause | Default pace (wpm) | Result |
|---|---|---|---|---|---|---|
| `com.apple.voice.compact.en-US.Samantha` | 40 at all four rates | 40 | yes | 0.09 to 0.21 s | 192 | **pass** |
| `com.apple.voice.compact.en-GB.Daniel` | 40 at all four rates | 40 | yes | 0.01 to 0.11 s | 180 | **pass** |
| `com.apple.voice.compact.en-IN.Rishi` | 40 at all four rates | 40 | yes | -0.02 to 0.08 s | 165 | **pass** |
| `com.apple.voice.compact.en-ZA.Tessa` | 40 at all four rates | 40 | yes | -0.05 to 0.11 s | 167 | **pass** |
| `com.apple.voice.super-compact.en-AU.Karen` | 40 at all four rates | 40 | yes | -0.01 to 0.10 s | 193 | **pass** |
| `com.apple.voice.compact.en-IE.Moira` | 40 covered, but "home. First" comes as one range at all four rates | 39 | yes | "First" gets no callback | 181 | **fail** |

- **First word of an utterance:** its callback comes 0.10 to 0.25 s after `didStart`, later than the others, so the second word can follow almost at once (0 to 30 ms for "The Mole"). Short words such as "a" also have short gaps at 1.5x and 2x. Neither is grouping: each word has its own callback.
- One Karen reading of -0.32 s at 0.5x is left out of the table: it is a silence inside "spring-cleaning", not a late or early word.

### Identifiers changed during the check

At the start of the check the list held six `com.apple.voice.super-compact.*` voices (Karen, Daniel, Moira, Rishi, Samantha, Tessa). Within a few minutes macOS had replaced five of them with `com.apple.voice.compact.*` versions, without the check asking for any download (the cause is not known); only Karen stayed as it was. The old identifiers then stopped resolving (`AVSpeechSynthesisVoice(identifier:)` returned nil). The table above is for the current list. The only live run of an old identifier, super-compact Samantha at rate 0.5, reported 40 of 40.

So a saved or hard-coded identifier can disappear. Exclude Moira by the `en-IE.Moira` suffix, not one full identifier.

### Not checked

- **Enhanced and premium voices:** none are installed, and none were downloaded.
- Voices outside `com.apple.voice.*` (Eloquence and the older `com.apple.speech.synthesis.voice.*` ones), which the app hides.

## Speed mapping

`AVSpeechUtterance.rate` for each listening speed. The ratios were the same for all six voices to within 0.01.

| Speed (x default pace) | rate | Measured |
|---|---|---|
| 0.5x | 0.0 | 0.50x |
| 1x | 0.5 (`AVSpeechUtteranceDefaultSpeechRate`) | 1.00x |
| 1.5x | 0.59 | 1.50x to 1.51x |
| 2x | 0.66 | 1.96x to 1.97x |

For speeds in between, interpolate linearly between these measured points:

| rate | 0.0 | 0.1 | 0.25 | 0.4 | 0.5 | 0.54 | 0.56 | 0.59 | 0.6 | 0.63 | 0.66 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| speed | 0.50x | 0.59x | 0.77x | 0.91x | 1.00x | 1.23x | 1.36x | 1.50x | 1.59x | 1.71x | 1.96x |

The engine moves in steps: nearby rates can sound identical (0.66 and 0.67 both give 1.96x, and 0.68 jumps to 2.11x). Use 0.66 for 2x.

## Stopping

Measured while building `SystemSpeechEngine`, at `volume = 0`:

- `stopSpeaking(at: .immediate)` sent within a few milliseconds of `speak` is sometimes ignored, and the utterance is spoken: 2 of 40 at 0 ms, 6 of 40 at 3 ms, and none of 40 at each of 10, 20, 50, 100 and 200 ms. Pausing first does not help. So the app sends no stop sooner than 50 ms after `speak`.
- A stopped utterance is reported with `didFinish`, not `didCancel`.
- The runner crashed once, in AudioToolbox while it delivered a speech report, in a build that released synthesizers after stopping them. The cause is not known; the app now releases none.

## Harder text

Not part of the gate. A second passage had abbreviations, numbers, dashes and quotes:

> “Oh, bother!” said Mr. Toad — he’d paid £25 in 1908. Didn't Mrs. Otter say so? At 3 p.m. the U.S. mail came ... and went (twice), e.g. on Friday's half-past-nine run; O.K. then!

It was run at rates 0.5 and 0.66, both as one utterance and as three (one per sentence).

- **As one utterance, Samantha returned a bad range:** where "went" was due, it reported 101 characters starting back at "Mr.". Mapping that by its start would jump the highlight backwards. This did not happen with one utterance per sentence.
- **Moira groups words even within a sentence** ("Mr. Toad", "Mrs. Otter", "U.S. mail", "e.g. on", "O.K. then") and returns overlapping ranges. This confirms the fail.
- With one utterance per sentence, Samantha, Daniel, Rishi and Karen reported every word separately and in order. So did Tessa, except that it joins "Toad —" into one range; the dash is silent.
- A spaced dash or "..." is a "word" with no sound. Most voices give it a callback at the same moment as the next word.

## What this means for reading aloud

1. Send one utterance per sentence.
2. Highlight the sentence's first word when speech starts, without waiting for its callback.
3. Ignore a range that would move the highlight backwards or that is far longer than a word.
4. Leave out `en-IE.Moira`.

## Kokoro

Run on 2026-12-30 on the same Mac (Apple M3, 16 GB, macOS 26.7), with KokoroSwift 1.0.11 and the
files `scripts/install-kokoro.sh` installs. **Nobody has listened to it.** Everything below was
logged from the code, muted, so it says nothing about how the voices sound. There is no gate as
there is for Apple's voices.

### Voices

Speech was made with `af_heart` (American) and `bm_george` (British) only. The other nine voices the
script installs have never been run; their files are only checked by checksum.

### Highlighting

Kokoro gives a start time for each token of the audio it makes, and the app moves the highlight by
those. On a sentence with quotes, a dash, a hyphenated word, "Mr." and "$3.50" (6.25 s of audio):

- 11 words gave 11 highlights, one each and in order.
- Each was reported 20 to 40 ms after the word's start time.

This compares the highlight with Kokoro's own times. Whether those times match the sound has not been
checked.

Kokoro skips or misreads some text: it was silent for "$3.50", "3.14", "%" and "&", and read "21st"
as "first". The app rewrites these first. In the rewritten test sentences every token had phonemes.
It also pauses at a hyphen inside a word, so the app writes a space there; not yet checked by ear.
Its phonemizer can spell out function words in a run of capitals ("O-F"), so the app lowercases those;
not yet checked by ear.

### Speed

The speed is passed to Kokoro, and the pace it gives is not exact:

| Speed | Audio of one sentence | Actual pace |
|---|---|---|
| 0.5x | 9.53 s | 0.49x |
| 1x | 4.70 s | 1.00x |
| 2x | 2.70 s | 1.74x |

Speeds in between were not measured. The highlight uses the times of the audio being played, so it
follows whatever the pace.

### Timing

- With the model loaded, speech started about 0.5 s after a 15 word sentence was asked for, and 0.7
  to 0.9 s for a short first sentence in a new process. The first use of a new build takes several
  seconds.
- Between sentences, the gap from one finishing to the next starting was 0.2 to 1.3 s without
  prefetching and under 10 ms with it, at 1x and 2x. Silence within Kokoro's audio is not counted.
- A jump made while a sentence is being made waits for it to be finished: about 1.1 s measured, longer
  for long sentences. Accepted, as synthesis cannot be interrupted.
- The first sentence of a new paragraph is not prefetched: it starts after the 0.5 s pause between
  paragraphs plus the time to make it. This is most noticeable in dialogue, with its short paragraphs.
- Peak memory was about 2 to 2.4 GB.

### To check by ear and hand

- Each of the 11 voices speaks, and sounds right.
- The highlight keeps with the sound at 0.5x, 1x, 1.5x and 2x, on the built-in speakers and over
  Bluetooth.
- Numbers, money, times, percentages, abbreviations, names and quotes are said properly.
- Very long sentences, which are made in two parts, do not have an odd break.
- Play, pause and the arrow keys, pressed quickly, never leave two voices or a stale highlight.
- Changing between an Apple and a Kokoro voice mid-sentence.
- Unplugging headphones, changing the output device, and sleeping and waking the Mac while reading.
- Removing the Kokoro folder, then pressing play.
