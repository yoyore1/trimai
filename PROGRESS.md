# Progress

Last updated 18 December 2026. Read this first, then PLAN.md and DECISIONS.md.

## What has been proven

| Check | Where | Result |
| --- | --- | --- |
| Edit engine, 99 tests | Windows PC and GitHub's Mac | Pass |
| Rendering, export, import and sound, 20 tests | [GitHub's Mac, run 50413042507](https://github.com/yoyore1/trimai/actions/runs/50413042507) | Pass, with one gap described below |
| Starter app builds and launches on a simulator | Same run | Pass |
| Release build has no sample footage or private files | Same run | Pass |

The render tests use generated clips whose frames show their own numbers. Saved files match the preview at every join.

**The gap:** `aSpokenTakeBecomesAFirstCut` passes without checking anything, because speech recognition isn't available on GitHub's Mac. How well real speech is heard is unknown.

## Written, never compiled

Studio, Projects, Create, clip review, script, brief, editor, Ask Pip, export and saved screens, plus the design system and app model in `App/`. They are committed on the PC that wrote them and are not pushed, because the app can't build until the missing screens exist.

## Missing

`App/RootView.swift` already refers to these eight:

- `OnboardingFlow()`
- `OfferScreen(place: .sheet)`
- `CameraScreen(purpose:)`, using `CameraRecorder`, `LiveListener` and `ScriptFollower`
- `ProfileScreen()`, `PreferencesScreen()`, `PlanScreen()`, `StorageScreen()`, `HelpScreen()`

Also missing: camera, microphone, speech and Photos permission texts in `Config/Info.plist`, the `TrimPlanProductID` key, a StoreKit test file in the scheme, UI tests and the sample setup script.

## Never tested

A real iPhone, the camera, haptics, real voices, purchases, signing, and how any screen looks next to its design.

## Running the checks

- Engine on Windows: `& .\scripts\test-engine.ps1`
- On a Mac: `scripts/check.sh packages`, `app` or `release`
- Every push runs all three on GitHub's Macs. A new push cancels a build that is still running.
