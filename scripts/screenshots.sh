#!/usr/bin/env bash
# Boots a simulator and photographs `-demo` scenarios (Shared/Demo.swift) into build/shots: the key
# screens, and any others named. screenshots.sh <built iPhone app> [name, 'journey*' or all]...
# `screenshots.sh start` only starts the simulators, which takes minutes, so that it can go on while the app builds.
set -euo pipefail
cd "$(dirname "$0")/.."
app=$1
shift
# All of them take 20 minutes on CI, so only these unless asked.
wanted=(board-light board-dark journey-light journey-dark journey-map-light nearby-light subway-light
  search-light settings-light widget widget-following watch-board watch-riding "$@")
mkdir -p build/shots

is_wanted() { # <name>
  local pattern
  for pattern in "${wanted[@]}"; do
    # Unquoted, to match as a pattern.
    # shellcheck disable=SC2053
    if [[ $pattern == all || $1 == $pattern ]]; then return 0; fi
  done
  return 1
}

# The newest runtime's device whose name matches.
pick() { # <platform> <name regex>
  xcrun simctl list devices available -j | jq -r --arg platform "$1" --arg name "$2" '
    [.devices | to_entries[] | select(.key | test("\\." + $platform + "-"))
      | (.key | capture("-(?<a>[0-9]+)-(?<b>[0-9]+)$") | [(.a | tonumber), (.b | tonumber)]) as $v
      | .value[] | select(.name | test($name)) | {v: $v, udid}] | sort_by(.v) | last | .udid // empty'
}

boot() { # <udid>
  if xcrun simctl list devices | grep "$1" | grep Shutdown > /dev/null; then
    local quiet=()
    while IFS= read -r label; do
      label="${label%%#*}"; label="${label//[[:space:]]/}"
      [ -n "$label" ] && quiet+=("--disabledJob=$label")
    done < .github/simulator-quiet-jobs.txt
    xcrun simctl boot "$1" "${quiet[@]}"
  fi
  # macOS has no `timeout`; perl's alarm ends a boot that never finishes.
  perl -e 'alarm shift; exec @ARGV' 600 xcrun simctl bootstatus "$1" -b > /dev/null
}

# Opens the Watch app again for each, which takes it a second.
shoot() { # <udid> <bundle id> <name> <launch arguments...>
  local udid=$1 id=$2 name=$3
  shift 3
  is_wanted "$name" || return 0
  if [ "$udid" = "$phone" ]; then stage "$name" "$@"; return; fi
  xcrun simctl launch --terminate-running-process "$udid" "$id" "$@" > /dev/null
  sleep "${settle:-5}"
  xcrun simctl io "$udid" screenshot "build/shots/$name.png" 2> /dev/null
  echo "$name at ${SECONDS}s"
}

# The iPhone app stays open and changes what it shows (App/Sources/DemoStage.swift).
shot=0 is_open=
stage() { # <name> <launch arguments...>
  local name=$1 file=build/shots/$1.png shown= try
  shift
  shot=$((shot + 1))
  printf '%s\n' "$shot" "$@" > "$stage.new"
  mv "$stage.new" "$stage"
  for try in 1 2; do
    # On the second try, it has crashed.
    if [ -z "$is_open" ] || [ "$try" = 2 ]; then
      xcrun simctl launch --terminate-running-process "$phone" net.rbrtr.gettowork -demo board -stage YES > /dev/null
      is_open=yes
    fi
    local asked=$SECONDS
    while [ $((SECONDS - asked)) -lt 60 ]; do
      shown=$(cat "$stage-shown" 2> /dev/null || true)
      [ "$shown" = "$shot" ] && break 2
      sleep 0.1
    done
    echo "::warning::$name didn't show in 60 seconds"
  done
  [ "$shown" = "$shot" ] || return 1

  # Taken again until it has stopped changing for a third of `settle`, which is also the longest wait: a
  # search field's cursor never stops.
  local start=$SECONDS changed=$SECONDS most=${settle:-5} next=build/next.png
  # One more, because these are whole seconds and the first may be nearly over.
  local still=$((most / 3 + 1))
  xcrun simctl io "$phone" screenshot "$file" 2> /dev/null
  while [ $((SECONDS - changed)) -lt "$still" ] && [ $((SECONDS - start)) -lt "$most" ]; do
    sleep 0.2
    xcrun simctl io "$phone" screenshot "$next" 2> /dev/null
    cmp -s "$file" "$next" || changed=$SECONDS
    mv "$next" "$file"
  done
  echo "$name at ${SECONDS}s, after $((SECONDS - start))"
}

phone=$(pick iOS '^iPhone [0-9]+ Pro$')
watch=$(pick watchOS '^Apple Watch Series')
boot "$phone"
if [ "$app" = start ]; then
  [ -z "$watch" ] || boot "$watch"
  exit
fi
echo "iPhone booted at ${SECONDS}s"
xcrun simctl install "$phone" "$app"
stage=$(xcrun simctl get_app_container "$phone" net.rbrtr.gettowork data)/tmp/stage
mkdir -p "$(dirname "$stage")"
echo "iPhone ready at ${SECONDS}s"
is_wanted() { return 0; }
for n in {01..14}; do
  is_open=
  shoot "$phone" net.rbrtr.gettowork "contacts-$n" -demo board -places YES -address contacts
  is_open=
  settle=20 shoot "$phone" net.rbrtr.gettowork "work-$n" -demo board -places YES -address search -query "bryant park"
  size=$(stat -f %z "build/shots/work-$n.png")
  echo "work-$n: $size bytes"
  if [ "$size" -lt 150000 ]; then
    sleep 20
    xcrun simctl io "$phone" screenshot "build/shots/later-$n.png"
    xcrun simctl spawn "$phone" launchctl list | grep gettowork || true
    pid=$(pgrep -f 'GetToWork.app/GetToWork' | head -1)
    [ -z "$pid" ] || sample "$pid" 3 -file "build/shots/sample-$n.txt" > /dev/null || true
    xcrun simctl spawn "$phone" log show --last 90s --predicate 'process == "GetToWork"' > "build/shots/log-$n.txt" || true
  fi
done
cp ~/Library/Logs/DiagnosticReports/*GetToWork* build/shots/ 2> /dev/null || true
xcrun simctl shutdown "$phone"
# Half size: still sharp on a pull request, at a quarter of the bytes on the ci-screenshots branch.
sips -Z 1311 build/shots/*.png > /dev/null
exit 0

if [ -z "$watch" ]; then echo "::warning::No Watch simulator on this runner"; exit 0; fi
boot "$watch"
echo "Watch booted at ${SECONDS}s"
xcrun simctl install "$watch" "$app"/Watch/*.app
echo "Watch ready at ${SECONDS}s"
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-board -demo board
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-rows -demo board -rows YES
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-bus-rows -demo bus -rows YES
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-out-of-reach -demo board -later 3
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-due -demo board -due YES
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-asking -demo board -asking YES
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-search -demo board -asking YES -search YES
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-start -demo start
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-nearby -demo nearby
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-riding -demo riding
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-stations -demo riding -page 1
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-elsewhere -demo riding -elsewhere YES
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-canceled -demo riding -canceled YES
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-switched -demo riding -switched YES
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-look -demo board -preview YES
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-change -demo change
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-subway -demo subway
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-bus -demo bus
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-debug -demo board -debug YES
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-stale -demo board -stale YES

for pattern in "${wanted[@]}"; do
  [ "$pattern" = all ] || compgen -G "build/shots/$pattern.png" > /dev/null || echo "::warning::No screenshot is named $pattern"
done
