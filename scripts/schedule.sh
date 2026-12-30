#!/usr/bin/env bash
# Downloads the Schedules of the railroads, the subway and the buses, and packs them into Shared/Resources/schedule.packed,
# which the iPhone app bundles. Small/schedule.packed leaves out the city's buses, for the widget and the Watch's screenshots.
# Both are compressed, since iOS keeps an installed app's files as they are.
# Run it on a Mac, before `xcodegen generate`; each run picks up schedule changes.
# With PACKER set, the packer is kept there and used again, so whoever sets it must drop an old one (ci.yml).
set -euo pipefail
cd "$(dirname "$0")/.."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
systems=()
# The subway's supplemented one has the next week's planned work.
mta=https://rrgtfsfeeds.s3.amazonaws.com
# Westchester County's terms: https://planning.westchestercountyny.gov/transportation-planning/gfts-developers-transit-api/transit-api-service-terms-of-service
bee_line=https://westchester-win.gmv.com:8443/repository/gtfs-public/GTFS_GMV_WCDOT.zip
sources=("metro-north=$mta/gtfsmnr.zip" "lirr=$mta/gtfslirr.zip" "subway=$mta/gtfs_supplemented.zip" "bee-line=$bee_line")
# The city's buses are one System in six parts: the boroughs, and the MTA Bus Company.
for part in bx b m q si busco; do sources+=("city-bus=$mta/gtfs_$part.zip"); done
for source in "${sources[@]}"; do
  part=$work/$(basename "$source" .zip)
  curl -fsS --retry 3 -o "$part.zip" "${source#*=}"
  unzip -q "$part.zip" -d "$part"
  rm "$part.zip"
  systems+=("${source%%=*}=$part")
done
mkdir -p Shared/Resources/Small
packer=${PACKER:-$work/pack-schedule}
if [ ! -x "$packer" ]; then
  swift build -c release --package-path Packages/CommuteCore --product pack-schedule
  mkdir -p "$(dirname "$packer")"
  cp "$(swift build -c release --package-path Packages/CommuteCore --show-bin-path)/pack-schedule" "$packer"
fi
"$packer" --small "$PWD/Shared/Resources/Small/schedule.packed" \
  "$PWD/Shared/Resources/schedule.packed" "${systems[@]}"
for file in Shared/Resources/schedule.packed Shared/Resources/Small/schedule.packed; do
  compression_tool -encode -a lzfse -i "$file" -o "$file.lzfse"
  mv "$file.lzfse" "$file"
done
