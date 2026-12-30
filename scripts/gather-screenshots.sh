#!/usr/bin/env bash
# Checks that the Macs that shared the screenshots took every one between them.
# gather-screenshots.sh <folder of PNGs> [name, 'journey*' or all]...
set -euo pipefail
shots=$(cd "$1" && pwd)
cd "$(dirname "$0")/.."
shift
expected=$(scripts/screenshots.sh names "$@")
missing=0
while IFS= read -r name; do
  [ -s "$shots/$name.png" ] || { echo "::error::$name wasn't taken"; missing=$((missing + 1)); }
done <<< "$expected"
for pattern in "$@"; do
  [ "$pattern" = all ] || compgen -G "$shots/$pattern.png" > /dev/null || echo "::warning::No screenshot is named $pattern"
done
echo "$(($(wc -l <<< "$expected") - missing)) of $(wc -l <<< "$expected") screenshots"
[ "$missing" = 0 ]
