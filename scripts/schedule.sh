#!/usr/bin/env bash
# Downloads the three railroads' current Schedules and packs them into Shared/Resources/schedule.packed,
# which both apps bundle. Run it before `xcodegen generate`; each run picks up schedule changes.
set -euo pipefail
cd "$(dirname "$0")/.."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
systems=()
# The subway's supplemented one has the next week's planned work.
for source in metro-north=gtfsmnr lirr=gtfslirr subway=gtfs_supplemented; do
  system=${source%%=*}
  curl -fsS --retry 3 -o "$work/$system.zip" "https://rrgtfsfeeds.s3.amazonaws.com/${source#*=}.zip"
  unzip -q "$work/$system.zip" -d "$work/$system"
  systems+=("$system=$work/$system")
done
mkdir -p Shared/Resources
swift run -c release --package-path Packages/CommuteCore pack-schedule "$PWD/Shared/Resources/schedule.packed" "${systems[@]}"
