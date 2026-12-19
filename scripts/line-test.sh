#!/bin/bash
# Compares our rules with AI models on the same test videos.
#
#   scripts/line-test.sh              scores our rules and guesses the cost. Sends nothing
#   scripts/line-test.sh key          asks for the keys and keeps them on this Mac only
#   scripts/line-test.sh --send       asks the models. It stops at $8 unless --limit says otherwise
#   scripts/line-test.sh --help       everything else
#
# Real videos: save a test report as LineTest/real/name.txt and what should be heard as LineTest/real/name.keep.txt, then add --real.
set -euo pipefail
cd "$(dirname "$0")/.."
home="$PWD/LineTest"
mkdir -p "$home/real"
chmod 700 "$home"

if [ "${1:-}" = key ]; then
    umask 077
    touch "$home/.env"
    for name in ANTHROPIC_API_KEY OPENAI_API_KEY OPENROUTER_API_KEY; do
        printf 'Paste your %s and press Return. It stays hidden. Return alone skips it: ' "$name"
        IFS= read -rs value
        echo
        [ -n "$value" ] || continue
        others="$(grep -v "^$name=" "$home/.env" || true)"
        printf '%s\n%s=%s\n' "$others" "$name" "$value" | sed '/^$/d' > "$home/.env"
        echo "Saved."
    done
    chmod 600 "$home/.env"
    exit
fi

python="$home/python/bin/python"
if ! cmp -s scripts/line-test/requirements.txt "$home/python/installed.txt"; then
    found=""
    for version in python3.14 python3.13 python3.12 python3.11 python3.10; do
        if command -v "$version" > /dev/null; then found="$version"; break; fi
    done
    [ -n "$found" ] || { echo "This needs Python 3.10 or newer."; exit 1; }
    "$found" -m venv "$home/python"
    "$python" -m pip install --quiet --disable-pip-version-check -r scripts/line-test/requirements.txt
    cp scripts/line-test/requirements.txt "$home/python/installed.txt"
fi

rm -f "$home/cases.json"
if ! LINE_TEST_OUT="$home/cases.json" LINE_TEST_WRITTEN="$PWD/scripts/line-test/written.txt" LINE_TEST_REAL="$home/real" \
    swift test --package-path Packages/TrimCore --scratch-path "$home/build" --filter LineTestExport > "$home/export.log" 2>&1; then
    grep -E "error:|recorded an issue" "$home/export.log" || tail -5 "$home/export.log"
    exit 1
fi
exec "$python" scripts/line-test/run.py "$@"
