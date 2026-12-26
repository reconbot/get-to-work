#!/usr/bin/env bash
# Boots a simulator and photographs each `-demo` scenario (Shared/Demo.swift) into build/shots.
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
date; boot "$phone"; date
xcrun simctl install "$phone" "$app"
date
bounded() { perl -e 'alarm shift; exec @ARGV' "$@"; }
for variant in 5 6; do
  bounded 60 xcrun simctl launch --terminate-running-process "$phone" net.rbrtr.gettowork -demo board -preview YES -toggle YES || true
  date; sleep 7
  ps -Ao pcpu,comm | sort -rn | head -5
  bounded 60 xcrun simctl io "$phone" screenshot "build/shots/s$variant.png" || true
  xcrun simctl io "$phone" recordVideo --codec h264 --force "build/shots/v$variant.mp4" &
  rec=$!
  sleep 14
  ps -Ao pcpu,comm | sort -rn | head -5
  kill -INT $rec; sleep 5; kill -9 $rec || true
  date
done
