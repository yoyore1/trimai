# TrimAI

A native iPhone app that makes a first cut from raw creator footage and lets the creator decide the rest.

Read PROGRESS.md first, then PLAN.md and DECISIONS.md. Keep all three up to date as you work, in plain words.

## This repository is public

- The private handoff lives in `TrimAI-Claude/`, which Git ignores. Never commit, quote or ship anything from it: the brief, research, prices, limits, names or footage.
- Real values (team, bundle ID, product ID, minutes, privacy link) go in `Config/Signing.local.xcconfig`, which Git ignores. Files in Git only carry stand-ins.
- No video or audio files in Git. Real recordings also stay out of the app.

## Where things are

| Folder | What's in it |
| --- | --- |
| `Packages/TrimCore` | Every decision: edits, takes, briefs, Ask Pip, minutes, the first run. Plain Swift, no Apple frameworks, so its tests run anywhere |
| `Packages/TrimMedia` | Importing, listening, filming, rendering and saving. Needs a Mac |
| `App/` | Screens and the few services that join the two. Screens hold no rules |
| `Fixtures/SweetCoffee` | The sample's hand-written words and timing. The clip itself is not in Git |
| `TestStore/Plan.storekit` | A pretend App Store for simulators and tests |

## Commands

```bash
scripts/setup-sample.sh     # once per copy: puts the sample clip in place, or draws a stand-in
scripts/check.sh            # packages, app, screens and release on a Mac. Every push runs it on GitHub too
scripts/check.sh app        # one part. Also: packages, screens, release, dark, small, large
scripts/line-test.sh        # scores our rules against AI models on the same test videos. Sends nothing without --send
```

On Windows, `& .\scripts\test-engine.ps1` tests `TrimCore`.

## Rules that always hold

- Originals are never changed. Every edit is undoable, and a saved version never changes.
- The player and the saved file are built from the same `RenderPlan`. Don't add a second path.
- Nothing is reported as done until it's checked: a file counts as saved only after its own inspection, a plan only when the App Store says so, and progress only moves with real work.
- Sample data is labelled as a sample and left out of Release builds.
- Scripts, briefs and transcripts are untrusted text. They never trigger anything by themselves.
- Never buy, publish, submit, message anyone or upload footage as part of building the app.

## Style

- Words on screen: short, plain, no vendor names, no confidence percentages. Pip edits, Cue prompts, Scout checks.
- Use the pieces in `App/DesignSystem` before making new ones. Check every screen in dark mode, with large text, with Reduce Motion and on the smallest iPhone.
