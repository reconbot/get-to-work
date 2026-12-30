#!/usr/bin/env bash
# Boots a simulator and photographs `-demo` scenarios (Shared/Demo.swift) into build/shots: the key
# screens, and any others named. screenshots.sh <built iPhone app> [name, 'journey*' or all]...
# `screenshots.sh start` only starts the simulators, which takes minutes, so that it can go on while the app builds.
# `screenshots.sh names [name]...` only lists what would be taken, on any computer.
# CI shares the work between Macs: PART=iphone-1/2 takes every other iPhone screen, and PART=watch the Watch's.
set -euo pipefail
cd "$(dirname "$0")/.."
app=$1
shift
# All of them take 16 minutes on CI, so only these unless asked.
wanted=(board-light board-dark journey-light journey-dark journey-map-light nearby-light subway-light
  search-light settings-light widget widget-following watch-board watch-riding "$@")
part=${PART:-all}
share=1 shares=1
if [[ $part == iphone-*/* ]]; then share=${part#iphone-} shares=${share#*/} share=${share%/*}; fi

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

does() { [[ $part == all || $part == "$1"* ]]; } # <iphone or watch>

wanted_phones=0
# Opens the Watch app again for each, which takes it a second.
shoot() { # <udid> <bundle id> <name> <launch arguments...>
  local udid=$1 id=$2 name=$3
  shift 3
  is_wanted "$name" || return 0
  if [ "$udid" = "$phone" ]; then
    wanted_phones=$((wanted_phones + 1))
    [ $((wanted_phones % shares)) = $((share % shares)) ] || return 0
  fi
  if [ "$app" = names ]; then echo "$name"; return; fi
  if [ "$udid" = "$phone" ]; then stage "$name" "$@"; return; fi
  xcrun simctl launch --terminate-running-process "$udid" "$id" "$@" > /dev/null
  sleep "${settle:-5}"
  xcrun simctl io "$udid" screenshot "build/shots/$name.png" 2> /dev/null
  echo "$name at ${SECONDS}s"
}

# At half size a blank screen comes to 23 KB, and the emptiest real one to 69.
is_blank() { # <PNG>
  sips -Z 1311 "$1" --out build/half.png > /dev/null
  [ "$(stat -f %z build/half.png)" -lt 40000 ]
}

# The iPhone app stays open and changes what it shows (App/Sources/DemoStage.swift).
shot=0 is_open=
stage() { # <name> <launch arguments...>
  local name=$1 file=build/shots/$1.png shown= try is_new=
  shift
  shot=$((shot + 1))
  printf '%s\n' "$shot" "$@" > "$stage.new"
  mv "$stage.new" "$stage"
  for try in 1 2; do
    # On the second try, it has crashed.
    if [ -z "$is_open" ] || [ "$try" = 2 ]; then
      xcrun simctl launch --terminate-running-process "$phone" net.rbrtr.gettowork -demo board -stage YES > /dev/null
      is_open=yes is_new=yes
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
    # On a slow runner an app that has just opened can stay white for longer than that, and a white screen is
    # still.
    if [ -n "$is_new" ] && [ $((SECONDS - start)) -lt 40 ] && is_blank "$file"; then
      changed=$SECONDS most=$((SECONDS - start + ${settle:-5}))
    fi
  done
  if is_blank "$file"; then echo "::warning::$name is blank"; fi
  echo "$name at ${SECONDS}s, after $((SECONDS - start))"
}

if [ "$app" = names ]; then
  # Goes through the same list, with nothing to photograph.
  xcrun() { :; }
  sips() { :; }
  sleep() { :; }
  phone=iphone watch=watch
else
  mkdir -p build/shots
  phone=$(pick iOS '^iPhone [0-9]+ Pro$')
  watch=$(pick watchOS '^Apple Watch Series')
fi
if [ "$app" = start ]; then
  if does iphone; then boot "$phone"; fi
  if does watch && [ -n "$watch" ]; then boot "$watch"; fi
  exit
fi

# Not indented, to keep the list readable.
photograph_iphone() {
if [ "$app" != names ]; then
  boot "$phone"
  echo "iPhone booted at ${SECONDS}s"
  xcrun simctl install "$phone" "$app"
  stage=$(xcrun simctl get_app_container "$phone" net.rbrtr.gettowork data)/tmp/stage
  mkdir -p "$(dirname "$stage")"
  echo "iPhone ready at ${SECONDS}s"
fi
shoot "$phone" net.rbrtr.gettowork board-light -demo board
shoot "$phone" net.rbrtr.gettowork selected-light -demo board -select 3
shoot "$phone" net.rbrtr.gettowork out-of-reach-light -demo board -later 3
shoot "$phone" net.rbrtr.gettowork start-light -demo start
shoot "$phone" net.rbrtr.gettowork asking-light -demo board -asking YES
shoot "$phone" net.rbrtr.gettowork getting-off-light -demo board -asking YES -getting-off YES
shoot "$phone" net.rbrtr.gettowork nearby-light -demo nearby
shoot "$phone" net.rbrtr.gettowork others-light -demo riding -others YES
shoot "$phone" net.rbrtr.gettowork others-canceled-light -demo riding -canceled YES -others YES
# A slow runner can take longer than usual to draw its first maps.
settle=9 shoot "$phone" net.rbrtr.gettowork journey-light -demo riding -steps YES
settle=9 shoot "$phone" net.rbrtr.gettowork journey-map-light -demo riding
settle=9 shoot "$phone" net.rbrtr.gettowork journey-stations-light -demo riding -unfold YES -steps YES
settle=9 shoot "$phone" net.rbrtr.gettowork journey-elsewhere-light -demo riding -elsewhere YES -steps YES
settle=9 shoot "$phone" net.rbrtr.gettowork journey-canceled-light -demo riding -canceled YES -steps YES
settle=9 shoot "$phone" net.rbrtr.gettowork journey-switched-light -demo riding -switched YES -steps YES
# The map at each stretch: all that's left with the steps closed, then walking to the first train, on the subway, then the walk at the end.
settle=12 shoot "$phone" net.rbrtr.gettowork journey-tomorrow-light -demo ahead -follow YES
settle=12 shoot "$phone" net.rbrtr.gettowork subway-first-map-light -demo subway -follow YES -skip 3
settle=12 shoot "$phone" net.rbrtr.gettowork leg-picked-light -demo board -follow YES -zoom YES -steps YES
settle=12 shoot "$phone" net.rbrtr.gettowork walk-to-train-light -demo board -follow YES -steps YES
settle=12 shoot "$phone" net.rbrtr.gettowork subway-first-light -demo subway -follow YES -skip 3 -steps YES
settle=12 shoot "$phone" net.rbrtr.gettowork walk-from-train-light -demo board -follow YES -arrived YES -steps YES
settle=9 shoot "$phone" net.rbrtr.gettowork look-light -demo board -preview YES
settle=9 shoot "$phone" net.rbrtr.gettowork change-steps-light -demo change -preview YES
shoot "$phone" net.rbrtr.gettowork subway-light -demo subway
shoot "$phone" net.rbrtr.gettowork bus-light -demo bus
settle=9 shoot "$phone" net.rbrtr.gettowork bus-steps-light -demo bus -preview YES -steps YES
shoot "$phone" net.rbrtr.gettowork city-bus-light -demo city-bus
settle=9 shoot "$phone" net.rbrtr.gettowork city-bus-steps-light -demo city-bus -preview YES -steps YES
settle=9 shoot "$phone" net.rbrtr.gettowork subway-steps-light -demo subway -preview YES -steps YES
# Station 46 is Beacon, and 116 is where `-demo change` goes.
shoot "$phone" net.rbrtr.gettowork picked-light -demo board -pick 46
shoot "$phone" net.rbrtr.gettowork picked-start-light -demo board -pick 46 -leaving 116
# The search over every station near both ends takes a few seconds in a simulator.
settle=12 shoot "$phone" net.rbrtr.gettowork picked-address-light -demo board -theater YES
settle=12 shoot "$phone" net.rbrtr.gettowork picked-address-from-work-light -demo board -theater YES -leaves-work YES
settle=14 shoot "$phone" net.rbrtr.gettowork due-light -demo board -due YES
shoot "$phone" net.rbrtr.gettowork search-light -demo board -search YES
shoot "$phone" net.rbrtr.gettowork search-station-light -demo board -search YES -query bea
# Apple Maps answers over the network, then draws each result's map.
settle=20 shoot "$phone" net.rbrtr.gettowork search-place-light -demo board -search YES -query "beacon theatre"
settle=20 shoot "$phone" net.rbrtr.gettowork search-address-light -demo board -search YES -query "477 main st, beacon"
settle=20 shoot "$phone" net.rbrtr.gettowork search-typing-light -demo board -search YES -query "477 main st, bea"
shoot "$phone" net.rbrtr.gettowork from-light -demo board -from YES
settle=14 shoot "$phone" net.rbrtr.gettowork settings-light -demo board -theater YES -places YES
settle=8 shoot "$phone" net.rbrtr.gettowork settings-end-light -demo board -places YES -settings-end YES
settle=8 shoot "$phone" net.rbrtr.gettowork settings-leave-light -demo board -places YES -settings-leave YES
settle=8 shoot "$phone" net.rbrtr.gettowork settings-no-location-light -demo board -places YES -no-background YES
settle=8 shoot "$phone" net.rbrtr.gettowork destination-light -demo board -places YES -home YES
settle=8 shoot "$phone" net.rbrtr.gettowork reminder-light -demo board -places YES -home YES -reminder YES
# The simulator comes with made-up contacts. Changing what an app may do ends it.
if is_wanted search-contact-light; then
  xcrun simctl privacy "$phone" grant contacts net.rbrtr.gettowork
  is_open=
fi
settle=20 shoot "$phone" net.rbrtr.gettowork search-contact-light -demo board -search YES -contact-search YES -query kate
shoot "$phone" net.rbrtr.gettowork contacts-light -demo board -places YES -address contacts
# Apple's contact picker can't be closed from the app, and no sheet opens after it.
is_open=
settle=20 shoot "$phone" net.rbrtr.gettowork work-after-home-light -demo board -places YES -address search -query "bryant park"
shoot "$phone" net.rbrtr.gettowork ahead-light -demo ahead
# Scrolled to the end, then the same with Tomorrow tapped, which goes back to the top.
settle=9 shoot "$phone" net.rbrtr.gettowork end-light -demo board -end YES
settle=9 shoot "$phone" net.rbrtr.gettowork end-tomorrow-light -demo board -end YES -tomorrow YES
shoot "$phone" net.rbrtr.gettowork when-light -demo ahead -when YES
settle=9 shoot "$phone" net.rbrtr.gettowork preview-light -demo ahead -preview YES
settle=9 shoot "$phone" net.rbrtr.gettowork preview-steps-light -demo ahead -preview YES -steps YES
shoot "$phone" net.rbrtr.gettowork stale-light -demo board -stale YES
shoot "$phone" net.rbrtr.gettowork debug-light -demo board -places YES -debug YES
shoot "$phone" net.rbrtr.gettowork widget -demo widget
shoot "$phone" net.rbrtr.gettowork widget-exceptions -demo widget -page 2
shoot "$phone" net.rbrtr.gettowork widget-following -demo widget -page 3
shoot "$phone" net.rbrtr.gettowork widget-canceled -demo widget -page 4
shoot "$phone" net.rbrtr.gettowork widget-destinations -demo widget -page 5 -asking YES
shoot "$phone" net.rbrtr.gettowork live-activity -demo widget -page 6
xcrun simctl ui "$phone" appearance dark
# It takes a few seconds, and the first pictures came out light.
sleep 10
shoot "$phone" net.rbrtr.gettowork board-dark -demo board
shoot "$phone" net.rbrtr.gettowork asking-dark -demo board -asking YES
shoot "$phone" net.rbrtr.gettowork change-dark -demo change
shoot "$phone" net.rbrtr.gettowork subway-dark -demo subway
shoot "$phone" net.rbrtr.gettowork nearby-dark -demo nearby
shoot "$phone" net.rbrtr.gettowork settings-dark -demo board -places YES
settle=8 shoot "$phone" net.rbrtr.gettowork reminder-dark -demo board -places YES -home YES -reminder YES
shoot "$phone" net.rbrtr.gettowork search-dark -demo board -search YES
settle=20 shoot "$phone" net.rbrtr.gettowork search-place-dark -demo board -search YES -query "beacon theatre"
settle=9 shoot "$phone" net.rbrtr.gettowork journey-dark -demo riding -steps YES
xcrun simctl ui "$phone" appearance light
# The largest text of the ordinary sizes, and the largest there is.
for size in extra-extra-extra-large accessibility-extra-extra-extra-large; do
  case $size in accessibility*) name=largest ;; *) name=larger ;; esac
  xcrun simctl ui "$phone" content_size "$size"
  shoot "$phone" net.rbrtr.gettowork "board-$name" -demo board
  shoot "$phone" net.rbrtr.gettowork "board-down-$name" -demo board -down 450
  shoot "$phone" net.rbrtr.gettowork "board-further-$name" -demo board -down 1100
  shoot "$phone" net.rbrtr.gettowork "bus-$name" -demo bus
  shoot "$phone" net.rbrtr.gettowork "asking-$name" -demo board -asking YES
  shoot "$phone" net.rbrtr.gettowork "asking-down-$name" -demo board -asking YES -down 900
  shoot "$phone" net.rbrtr.gettowork "nearby-$name" -demo nearby
  shoot "$phone" net.rbrtr.gettowork "nearby-down-$name" -demo nearby -down 500
  settle=9 shoot "$phone" net.rbrtr.gettowork "stale-$name" -demo board -stale YES
  settle=9 shoot "$phone" net.rbrtr.gettowork "journey-map-$name" -demo riding
  settle=9 shoot "$phone" net.rbrtr.gettowork "journey-$name" -demo riding -steps YES
  settle=9 shoot "$phone" net.rbrtr.gettowork "look-$name" -demo board -preview YES
  settle=9 shoot "$phone" net.rbrtr.gettowork "look-down-$name" -demo board -preview YES -down 500
  settle=12 shoot "$phone" net.rbrtr.gettowork "subway-first-$name" -demo subway -follow YES -skip 3 -steps YES
  settle=14 shoot "$phone" net.rbrtr.gettowork "due-$name" -demo board -due YES
  settle=14 shoot "$phone" net.rbrtr.gettowork "settings-$name" -demo board -theater YES -places YES
  settle=8 shoot "$phone" net.rbrtr.gettowork "settings-leave-$name" -demo board -places YES -settings-leave YES
  settle=8 shoot "$phone" net.rbrtr.gettowork "destination-$name" -demo board -places YES -home YES
  settle=8 shoot "$phone" net.rbrtr.gettowork "reminder-$name" -demo board -places YES -home YES -reminder YES
  shoot "$phone" net.rbrtr.gettowork "search-$name" -demo board -search YES
  settle=20 shoot "$phone" net.rbrtr.gettowork "search-place-$name" -demo board -search YES -query "beacon theatre"
  shoot "$phone" net.rbrtr.gettowork "when-$name" -demo ahead -when YES
done
xcrun simctl shutdown "$phone"
# Half size: still sharp on a pull request, at a quarter of the bytes on the ci-screenshots branch.
sips -Z 1311 build/shots/*.png > /dev/null
}

photograph_watch() {
if [ -z "$watch" ]; then echo "::warning::No Watch simulator on this runner"; return; fi
if [ "$app" != names ]; then
  boot "$watch"
  echo "Watch booted at ${SECONDS}s"
  xcrun simctl install "$watch" "$app"/Watch/*.app
  echo "Watch ready at ${SECONDS}s"
fi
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
# The largest text a Watch has.
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-board-largest -demo board -largest-text YES
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-rows-largest -demo board -rows YES -largest-text YES
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-riding-largest -demo riding -largest-text YES
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-stations-largest -demo riding -page 1 -largest-text YES
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-asking-largest -demo board -asking YES -largest-text YES
shoot "$watch" net.rbrtr.gettowork.watchkitapp watch-search-largest -demo board -asking YES -search YES -largest-text YES
}

if does iphone; then photograph_iphone; fi
if does watch; then photograph_watch; fi
