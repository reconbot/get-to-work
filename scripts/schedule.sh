#!/usr/bin/env bash
# Downloads the Schedules of the railroads, the subway and the Bee-Line, and packs them into Shared/Resources/schedule.packed,
# which both apps bundle. Run it before `xcodegen generate`; each run picks up schedule changes.
set -euo pipefail
cd "$(dirname "$0")/.."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
systems=()
# The subway's supplemented one has the next week's planned work.
mta=https://rrgtfsfeeds.s3.amazonaws.com
# Westchester County's terms: https://planning.westchestercountyny.gov/transportation-planning/gfts-developers-transit-api/transit-api-service-terms-of-service
bee_line=https://westchester-win.gmv.com:8443/repository/gtfs-public/GTFS_GMV_WCDOT.zip
for source in "metro-north=$mta/gtfsmnr.zip" "lirr=$mta/gtfslirr.zip" "subway=$mta/gtfs_supplemented.zip" "bee-line=$bee_line"; do
  system=${source%%=*}
  curl -fsS --retry 3 -o "$work/$system.zip" "${source#*=}"
  unzip -q "$work/$system.zip" -d "$work/$system"
  systems+=("$system=$work/$system")
done
mkdir -p Shared/Resources
swift run -c release --package-path Packages/CommuteCore pack-schedule "$PWD/Shared/Resources/schedule.packed" "${systems[@]}"
