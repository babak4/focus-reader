# Pre-commit Hook Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Every commit that touches Swift or project files is linted, tested and built on the Mac first.

**Architecture:** One zsh script, `.githooks/pre-commit`, turned on with `core.hooksPath`. It calls only tools that come with Xcode, plus XcodeGen, which the project already needs.

**Tech Stack:** zsh, swift-format (in Xcode), SwiftPM, xcodebuild, XcodeGen.

**Spec:** `docs/superpowers/specs/2026-12-30-pre-commit-hook-design.md`

## Global Constraints

- No GitHub workflow and no new dependencies.
- 4-space indents, 110-character lines, lint is strict.
- The formatting commit contains formatting only, separate from the hook.
- All subagents run on Sonnet. Commits end with the session's attribution line.

## Review Focus

- Git sets `GIT_DIR` and `GIT_INDEX_FILE` for hooks, which would misdirect the git calls SwiftPM makes: the hook clears them, after its own git queries.
- `git commit -a` and `git commit <path>` use a temporary index: the hook must see those files as staged.
- A commit that only deletes or renames a Swift file still runs the checks.
- A new file in `App/` must be in the build: the project is regenerated first.
- A git app with a short `PATH` must still find XcodeGen.

---

### Task 1: Formatting

**Files:** Create `.swift-format`; modify Swift files under `App` and `ReaderCore`.

- [ ] Create `.swift-format`: `{"version": 1, "lineLength": 110, "indentation": {"spaces": 4}}`, pretty-printed.
- [ ] Run `swift format --in-place --recursive App ReaderCore/Sources ReaderCore/Tests ReaderCore/Package.swift`.
- [ ] Fix by hand what `swift format lint --strict` on the same paths still reports. Never change the text of a string: for a long string literal, put `// swift-format-ignore` on the smallest declaration that holds it.
- [ ] Verify: lint exits 0 with no output; `swift test --package-path ReaderCore` passes 238 tests; the app builds; `git diff` shows no change in behaviour.
- [ ] Commit: `style: format with swift-format`.

### Task 2: Hook

**Files:** Create `.githooks/pre-commit` (mode 755); modify `README.md`.

- [ ] Write the hook:

```zsh
#!/bin/zsh
# Lints, tests and builds before a commit that touches Swift or project files.
# Turn on once per clone: git config core.hooksPath .githooks
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
# Git apps may start hooks without Homebrew on the path.
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"

checked=('*.swift' project.yml ReaderCore/Package.resolved .swift-format .githooks/pre-commit)

[[ -n "$(git diff --cached --name-only --no-renames -- $checked)" ]] || exit 0

loose="$(git diff --name-only -- $checked; git ls-files --others --exclude-standard -- $checked)"
if [[ -n "$loose" ]]; then
    print -u2 "pre-commit: these files have changes that are not staged, so the checks would not"
    print -u2 "test what you are committing. Stage or stash them (git stash -k -u):"
    print -u2 -- "$loose"
    exit 1
fi

# Git points these at this repository, which would misdirect SwiftPM's own git calls.
unset $(git rev-parse --local-env-vars)

step() {
    local name="$1" log
    shift
    print "pre-commit: $name"
    log="$("$@" 2>&1)" || { print -u2 -- "$log"; print -u2 "pre-commit: $name failed"; exit 1; }
}

step "lint" swift format lint --strict --recursive \
    App ReaderCore/Sources ReaderCore/Tests ReaderCore/Package.swift
step "unit tests" swift test --package-path ReaderCore
step "project" xcodegen generate --quiet
step "app build" xcodebuild -project FocusReader.xcodeproj -scheme FocusReader \
    -configuration Debug -derivedDataPath build -quiet build
```

- [ ] In a throwaway clone in the scratchpad, with `core.hooksPath` set, check each case with a real `git commit`:
  - docs only: commits at once, no steps printed
  - good Swift change, by `git add`, by `commit -a` and by `commit <path>`: commits, all steps run
  - badly indented Swift, a failing test, a type error in `App/` (including in a new file): each blocks at its own step and shows the error
  - staged Swift plus an unstaged or an untracked Swift file: blocks and names the file
  - a commit that only deletes a Swift file: the checks run
  - from a subdirectory, and with `PATH=/usr/bin:/bin`: works
- [ ] README, after the test command: the `git config core.hooksPath .githooks` line, what the hook checks and when, and how to fix formatting (`swift format --in-place --recursive App ReaderCore/Sources ReaderCore/Tests`).
- [ ] Run `git config core.hooksPath .githooks` in the real repo, then commit there with the hook active: `build: check commits with a pre-commit hook`.
