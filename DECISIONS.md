# Decisions

## Editing

- Originals never change. Every edit is a new revision, and revision numbers are never reused.
- What the creator keeps, restores or removes survives hook swaps. Automatic edits can't touch a protected moment.
- A line filmed with one opening leaves with it, unless the creator restored or protected it.
- A saved version refuses edits. Changing it starts a new version, and the saved file stays as it was.
- Suggestions written for an older revision are refused.
- Quiet stretches are cut only when the picture is still and there is no sound. Without that evidence they stay.
- Different numbers, or an added "not", never count as a retake of the same line.
- The cutting thresholds are starting points. They need calibrating on real footage.

## Brief

- Captions never prove that something was said, and unsure words never prove a requirement.
- What the app can't check, it asks the creator to check. That answer expires when the cut changes.

## Ask Pip

- Pip follows a set of everyday commands on the phone. It is not an AI model.
- It asks when two things fit, shows every change before applying it, and never picks a line to drop by itself.

## Media

- The player and the export are built from the same plan, so they can't drift apart.
- A file counts as saved only after its length, order, sound and last frame are checked.
- Sound never leaves the phone. Without speech recognition only long silences are cut, and the app says so.

## Storage

- One JSON file per project, replaced in a single step. Deleted projects can be brought back.
- Each recording is stored once and counted once, however many projects use it.

## Design

- Onboarding and the editor share one sample clip, so replacing it means changing one clip and its manifest.
- Where the references disagree, a restored line survives a hook swap, as the written brief says.
