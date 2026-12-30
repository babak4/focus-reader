# Pre-commit hook: design

Status: approved 2026-12-30.

## Why

Nothing runs the tests or a linter automatically: the repo has no GitHub workflows and no hooks. This is
a Mac app, so the checks run on the developer's Mac before each commit.

## Design

- `.githooks/pre-commit`, a plain script in the repo, turned on once per clone with
  `git config core.hooksPath .githooks`. The README says so.
- It runs, in order, and stops at the first failure, which blocks the commit:
  1. `swift format lint --strict` on all Swift files (swift-format comes with Xcode).
  2. All unit tests: `swift test --package-path ReaderCore`.
  3. A Debug build of the app, because the tests do not cover `App/`.
- It does nothing unless Swift or project files are staged, so commits of only docs are instant.
- It refuses to run when Swift or project files have unstaged or untracked changes, so that what is
  tested is what is committed.
- `.swift-format` sets 4-space indents and 110-character lines, as the code already uses. One separate
  commit, formatting only, brings the existing code in line first.

## Not included

No GitHub workflow. So `git commit --no-verify`, or a clone where the hook is not turned on, skips every
check.

## Approaches

1. **A script in the repo (picked).** Nothing to install.
2. **The `pre-commit` framework.** Adds a dependency to run three local commands.
3. **A macOS workflow on GitHub as well.** Cannot be skipped, but repeats the local checks. Easy to add
   later.
