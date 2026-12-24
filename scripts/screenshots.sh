#!/usr/bin/env bash
# Boots a simulator and photographs each `-demo` scenario (Shared/Commute.swift) into build/shots.
# screenshots.sh <built iPhone app>
set -euo pipefail
cd "$(dirname "$0")/.."
app=$1
mkdir -p build/shots

# The newest runtime's device whose name matches.
pick() { # <platform> <name regex>
  xcrun simctl list devices available -j | jq -r --arg platform "$1" --arg name "$2" '
    [.devices | to_entries[] | select(.key | test("\\." + $platform + "-"))
      | (.key | capture("-(?<a>[0-9]+)-(?<b>[0-9]+)$") | [(.a | tonumber), (.b | tonumber)]) as $v
      | .value[] | select(.name | test($name)) | {v: $v, udid}] | sort_by(.v) | last | .udid // empty'
}

boot() { # <udid>
  local quiet=()
  while IFS= read -r label; do
    label="${label%%#*}"; label="${label//[[:space:]]/}"
    [ -n "$label" ] && quiet+=("--disabledJob=$label")
  done < .github/simulator-quiet-jobs.txt
  xcrun simctl boot "$1" "${quiet[@]}"
  # macOS has no `timeout`; perl's alarm ends a boot that never finishes.
  perl -e 'alarm shift; exec @ARGV' 300 xcrun simctl bootstatus "$1" -b > /dev/null
}

shoot() { # <udid> <bundle id> <name> <launch arguments...>
  local udid=$1 id=$2 name=$3
  shift 3
  xcrun simctl launch --terminate-running-process "$udid" "$id" "$@" > /dev/null
  sleep "${settle:-5}"
  xcrun simctl io "$udid" screenshot "build/shots/$name.png" 2> /dev/null
}

phone=$(pick iOS '^iPhone [0-9]+ Pro$')
boot "$phone"
xcrun simctl install "$phone" "$app"
settle=9 shoot "$phone" net.rbrtr.gettowork v0steps -demo riding -journey YES -steps YES -variant 0
settle=9 shoot "$phone" net.rbrtr.gettowork v1steps -demo riding -journey YES -steps YES -variant 1
settle=9 shoot "$phone" net.rbrtr.gettowork v2steps -demo riding -journey YES -steps YES -variant 2
settle=9 shoot "$phone" net.rbrtr.gettowork v3steps -demo riding -journey YES -steps YES -variant 3
settle=9 shoot "$phone" net.rbrtr.gettowork v4steps -demo riding -journey YES -steps YES -variant 4
settle=9 shoot "$phone" net.rbrtr.gettowork v1down -demo riding -journey YES -variant 1
settle=9 shoot "$phone" net.rbrtr.gettowork v1preview -demo ahead -preview YES -steps YES -variant 1
xcrun simctl shutdown "$phone"
# Half size: still sharp on a pull request, at a quarter of the bytes on the ci-screenshots branch.
sips -Z 1311 build/shots/*.png > /dev/null
exit 0
