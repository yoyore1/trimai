#!/bin/bash
# Puts the sample clip where the app looks for it. Git ignores the clip, so every copy of the project needs this once.
# It uses the one in the private handoff folder when that's here, and draws a plain stand-in when it isn't.
#
#   scripts/setup-sample.sh [a video to use instead]
set -euo pipefail
cd "$(dirname "$0")/.."
clip="Fixtures/SweetCoffee/raw0.mp4"
supplied="${1:-TrimAI-Claude/references/onboarding/sample/raw0.mp4}"
if [ -f "$supplied" ]; then
  cp "$supplied" "$clip"
  echo "Copied the sample clip."
elif [ -n "${1:-}" ]; then
  echo "There's no video at $1."; exit 1
else
  swift scripts/make-test-clip.swift "$clip"
fi
