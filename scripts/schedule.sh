#!/usr/bin/env bash
# Downloads the current Metro-North Schedule and packs it into Shared/Resources/schedule.packed,
# which both apps bundle. Run it before `xcodegen generate`; each run picks up schedule changes.
set -euo pipefail
cd "$(dirname "$0")/.."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
curl -fsS --retry 3 -o "$work/gtfs.zip" https://rrgtfsfeeds.s3.amazonaws.com/gtfsmnr.zip
gtfs=$work/gtfs.zip
if [ "$(uname)" != Darwin ]; then
  gtfs=$work/gtfs
  unzip -q "$work/gtfs.zip" -d "$gtfs"
fi
mkdir -p Shared/Resources
swift run -c release --package-path Packages/CommuteCore pack-schedule "$PWD/Shared/Resources/schedule.packed" metro-north="$gtfs"
