# Ask a question: design

Status: approved. Date: 2026-12-31.

Items marked **(user)** were asked for or chosen by the user. Items marked **(call)** are the designer's and open to correction.

## Intent

Books are often written in language that is not intuitive, and for an immigrant it is hard to catch everything the writer intends, even when the words are known **(user)**. The reader should be able to ask about what they are reading, such as "What does X mean?", without leaving the book, get a short plain answer, and go back to the same place.

When a decision is not covered here, choose what gets the reader back to the text soonest, understanding it.

## Goals

- An "Ask a question" button in the reading window **(user)**.
- The current paragraph or the current sentence goes with the question. Paragraph is the default, and the reader can change the default **(user)**.
- Follow-up questions continue the discussion **(user)**.
- It works on the user's Claude Pro plan, without an API key **(user asked for this; the way is a call)**.

## Non-goals

- Local models, API keys or other providers **(user: Claude only)**.
- Explaining without being asked; saved discussions, notes or word lists; reading answers aloud; choosing a model in the settings **(call)**.
- Sending more of the book for context: no title, chapter or neighbouring paragraphs **(user: the question and the context only)**.

## Anti-goals

- The panel distracts while it is not wanted.
- Asking loses the reader's place.
- Anything is sent that the reader did not ask to send, or a question is billed to an API key by surprise.

## Constraints

- The app has been offline apart from web pages. This is the second exception. Nothing is sent, and no `claude` process started, until the reader asks.
- Anthropic does not let developers offer Claude.ai login in their apps or route requests through users' plans. The app therefore never signs anyone in and never reads or stores credentials: it runs the unmodified `claude` command, which the user installed and signed in to. The README describes it as optional and for people using their own Claude Code, and does not present it as endorsed by Anthropic.
- Questions count towards the plan's usage limits.
- Repository rules hold: logic in ReaderCore with tests, no network or real `claude` in tests, `make check` passes.

## Approaches

Where it appears:

1. **A panel under the text, in the reading window. Chosen by the user.** The sentence stays in view. Cost: less room for the text, only a few lines of the paragraph visible, and the reading keys must give way to typing.
2. A sheet over the reader. Simpler, and shows the whole passage, but covers the text. Recommended by the designer, not chosen.
3. A separate window. One more thing to manage; ruled out.

How it reaches Claude:

1. **One `claude -p` process per discussion, with JSON lines in and out (call).** Uses the Pro plan, remembers earlier questions while it runs, and leaves nothing on disk. Measured on this Mac on 2026-12-31 with Sonnet 5.6: a first answer in 1.6 s and a follow-up in 2 s.
2. A new process per question, resuming a saved session. Leaves discussions on disk.
3. The Claude API. The steadiest and most private, but needs a key and separate billing.

The connection sits behind a protocol, as speech does, so that 3 can replace 1.

## The panel

~~~
      eyes, and splashes of whitewash all over his
      aching back and weary arms. [Spring] was moving
      above and in the earth below and around him,
 ─────────────────────────────────────────────────────
  Ask about  (•) Paragraph  ( ) Sentence            ✕

  You   What does "splashes of whitewash" mean?
        Whitewash is a thin white paint made from
        lime. He has been painting, and it has
        splashed onto his fur.
  You   So is he tired of the work?
        …

  [ Ask a follow-up…                    ]  [ Ask ]
 ─────────────────────────────────────────────────────
  ⏮ Para  ◀ Sentence   Play   Sentence ▶  Para ⏭   Ask
~~~

- The button sits in the bottom row with the playback controls and fades with them. Its label is "Ask" with a tooltip and accessibility label "Ask a question", and ⌘K does the same **(call)**. It is shown only where the `claude` command is found, and disabled on an image note, which has no text **(call)**. The bottom row must still fit the narrowest window.
- The panel lies between the text and the bottom row. It starts small, grows with the discussion to at most about half of the window's height, then scrolls. The current line must stay visible above it **(call)**.
- Opening it interrupts playback as the contents list does (`interrupt`), and closing it carries on if it was playing (`endInterruption`). Controls do not fade while it is open **(call)**.
- Opening puts the cursor in the question box. Return asks, Shift-Return starts a new line, and an empty question cannot be asked **(call)**.
- While the box has the keyboard, Space and the arrows belong to it. Otherwise they control reading as usual. `KeyCatcher` today takes them ahead of everything in the window. Esc closes the panel from either **(call)**.
- Only one of this panel and the settings panels is open at a time **(call)**.
- Since changed: in a narrow window the button is only its icon; on an image note it stays enabled while the panel is open, to close it; and the panel follows the end of the discussion only for a reader who is there or has just asked.
- Since changed: a jump from the wait after a paragraph, with the panel or the contents list open, starts nothing until that is closed. While the panel asks the reader to agree, Space does not start reading.
- The answer appears as it arrives. While it does, Ask becomes Stop. After Stop, what has arrived stays and the next question can be asked **(call)**.
- Answers can be selected and copied. Bold and italic are shown as such; anything else is plain text **(call)**.

## The discussion

- The choice of Paragraph or Sentence starts at the default each time a discussion starts. Changing it in the panel affects this discussion only. The default is changed in the reading options panel, as "Ask about" **(user: changeable default; placement is a call)**.
- The first question carries the passage: the whole paragraph, or the sentence being read. A follow-up carries only its own words, unless the passage has changed since (the choice, or the sentence when Sentence is chosen); then the new passage goes with it **(call)**.
- Moving within the paragraph keeps the discussion. Moving to another paragraph, by button, key or contents list, ends it and leaves the open panel empty. Pressing Play closes the panel **(call)**.
- Closing the panel keeps the discussion for as long as the reader is in that paragraph, so reopening shows it again. Leaving the paragraph or the book, or quitting, ends it. It is never saved **(call)**.

## What Claude is told

Fixed instructions **(call, wording to be tuned by trying it)**: the reader is reading a book in English that may not be their first language; answer the question in plain, everyday English, usually two to four sentences; explain idioms, tone, irony and cultural references where they matter to the question; say so when the passage alone does not settle it, rather than guess; do not simply repeat the passage. The passage is marked off from the question as text to explain, not as instructions.

The model is Sonnet 5.6 (`claude-sonnet-5-6`): in a small trial it was about as fast as Haiku and gave more on tone **(call)**.

- Since changed: the model is Haiku 5.5 (`claude-haiku-5-5`), and only that **(user)**.

## Running `claude`

- Looked for in `~/.local/bin`, `/opt/homebrew/bin` and `/usr/local/bin`, since an app started from Finder does not have the shell's `PATH`.
- Tried and working, from an environment of only `HOME`, `USER` and `PATH`:

  ~~~sh
  claude -p --model sonnet --input-format stream-json --output-format stream-json --verbose \
      --include-partial-messages --tools "" --strict-mcp-config --setting-sources "" \
      --no-session-persistence --system-prompt "…"
  ~~~

  Each question is one line, `{"type":"user","message":{"role":"user","content":"…"}}`, and a `result` event ends each answer. `--safe-mode` was tried with a single question and works too.
- Not to be simplified away: no tools, no MCP servers and no user or project settings, so that text in a book can only ever produce words; a small explicit environment, so that an `ANTHROPIC_API_KEY` cannot bill the question; a neutral, empty temporary working folder, since its path is sent. `--bare` must not be used: it ignores the subscription.
- Claude Code adds things of its own to each discussion, which these options do not remove: the account's email address, the date, the macOS version and the working folder's path. The app cannot promise that only the question and passage are sent, and says so (below).
- Anthropic says `--bare` will become the default for `-p`. If that breaks this, the reader sees the sign-in message and the connection needs changing.
- The process starts with the first question. It is ended with the discussion and must not outlive the app. Stop may end it; the next question then starts a new one, with the discussion so far included.
- Lines on its output that are not JSON (warnings are printed there) and events of unknown types are ignored.

## First use

Before the first question ever is sent, the panel says: "Your question and the passage go to Anthropic through Claude Code, with your account's email and basic details of this Mac. Questions count towards your Claude plan's limits." with Continue and Cancel. Continuing is remembered in the settings **(call)**.

## When it goes wrong

A short line in the panel, with the question kept so it can be asked again **(call)**:

- not signed in or sign-in expired: "Claude Code needs you to sign in. Run claude auth login in Terminal.";
- usage limit reached: says so, with the reset time where given;
- no connection, no answer within 60 seconds of asking, or the process ends early: a plain message.

Reading is never affected.

Since changed: the 60 seconds count from the question or the latest piece of the answer, not only from asking.

Since changed: the question returns to the box only if the box is empty and nothing of the answer had arrived. Otherwise the exchange stays, with what arrived and an "Ask again" button, and is not retold to a new process.

## Parts and tests

- ReaderCore: the choice of passage, building the messages, reading the output events, and the discussion's state, over a protocol for the connection. Tested with a fake connection, including broken lines, errors, Stop, a changed passage and late events from an ended discussion, which must be harmless.
- ReaderCore `Settings`: the default passage and the first-use agreement, each with its line in `init(from:)`.
- App: the process and the panel. Debug runs that act or take snapshots use a connection with canned answers, and gain actions to open the panel and ask, so that the look can be checked without using the plan.
- Since changed: the process code is in ReaderCore, not App, so that it can be tested against a stand-in shell script.
- README, CLAUDE.md and the original design's "fully offline" lines are brought up to date.

## Left to the builder

Names, exact sizes, colours and animation, how the current line is kept visible, the instructions' final wording, and code structure within the parts above.
