#!/usr/bin/env bash
# Photographs the app on a foldable iPhone, closed and open, into build/duo. duo.sh <built iPhone app>
set -euo pipefail
cd "$(dirname "$0")/.."
app=$1 id=net.rbrtr.gettowork
mkdir -p build/duo
xcodebuild -version
xcrun simctl list runtimes
type=$(xcrun simctl list devicetypes -j | jq -r '[.devicetypes[] | select(.name | test("Duo"))] | last | .identifier // empty')
[ -n "$type" ] || { echo "::error::This Xcode has no iPhone Duo"; exit 1; }
duo=$(xcrun simctl list devices available -j | jq -r '[.devices[][] | select(.name | test("Duo"))] | last | .udid // empty')
if [ -z "$duo" ]; then
  runtime=$(xcrun simctl list runtimes available -j | jq -r --arg type "$type" \
    '[.runtimes[] | select(any(.supportedDeviceTypes[]?; .identifier == $type))] | last | .identifier // empty')
  [ -n "$runtime" ] || { echo "::error::No runtime here runs an iPhone Duo"; exit 1; }
  duo=$(xcrun simctl create Duo "$type" "$runtime")
fi
echo "$type $duo"
xcrun simctl boot "$duo" || true
perl -e 'alarm shift; exec @ARGV' 600 xcrun simctl bootstatus "$duo" -b > /dev/null
echo "Ready at ${SECONDS}s"
xcrun simctl install "$duo" "$app"
xcrun simctl io "$duo" enumerate | tee build/duo/displays.txt
xcrun --sdk iphonesimulator clang -target "$(uname -m)-apple-ios27.0-simulator" -framework CoreFoundation \
  scripts/duo-fold.c -o build/duo-fold
codesign -s - -f build/duo-fold
form=(double -1 0 com.apple.Virtualization)
fold() { xcrun simctl spawn "$duo" "$PWD/build/duo-fold" "$@" "${form[@]}" || true; }
# The keyboard's introduction covers it the first time.
xcrun simctl spawn "$duo" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true || true

# A screen that's off is one color, which makes a small file.
is_lit() { # <display>
  xcrun simctl io "$duo" screenshot --display="$1" build/lit.png > /dev/null 2>&1 || return 1
  echo "display $1: $(wc -c < build/lit.png) bytes"
  [ "$(wc -c < build/lit.png)" -gt 150000 ]
}
open_it() {
  local number client sender provider
  for provider in com.apple.Virtualization com.apple.Virtualization.VirtualMachines; do
    for number in double integer; do
      for client in -1 0 1 4; do
        for sender in 0 0x8000000817319372; do
          form=("$number" "$client" "$sender" "$provider")
          fold hinge 180
          sleep 4
          if is_lit 3; then echo "Opened by ${form[*]}"; return; fi
        done
      done
    done
  done
  is_lit 1 || true
  xcrun simctl spawn "$duo" log show --last 3m --style compact --predicate 'eventMessage CONTAINS[c] "hinge" OR eventMessage CONTAINS[c] "posture" OR eventMessage CONTAINS[c] "duo-fold"' | tail -60 | cut -c1-300 || true
  xcrun devicectl device info displays --device "$duo" || true
  ls -d /Applications/Xcode*
  echo "::error::It didn't open"
  return 1
}

# Display 1 is the outer one and 3 the inner. The one not in use is black.
take() { # <name> <launch arguments...>
  local name=$1
  shift
  xcrun simctl launch --terminate-running-process "$duo" "$id" "$@" > /dev/null
  sleep "${settle:-6}"
  xcrun simctl io "$duo" screenshot --display="$display" "build/duo/$name-$pose.png" 2> /dev/null || echo "::warning::No $name-$pose"
  echo "$name-$pose at ${SECONDS}s, $(wc -c < "build/duo/$name-$pose.png") bytes"
}
screens() {
  settle=12 take board -demo board
  take asking -demo board -asking YES
  take nearby -demo nearby
  settle=25 take journey -demo riding -steps YES
  settle=25 take journey-map -demo riding
  settle=9 take look -demo board -preview YES
  take bus -demo bus
  take search -demo board -search YES
  settle=16 take settings -demo board -places YES
  take reminder -demo board -places YES -home YES -reminder YES
  take when -demo ahead -when YES
  xcrun simctl ui "$duo" content_size accessibility-extra-extra-extra-large
  take board-largest -demo board
  settle=9 take journey-largest -demo riding -steps YES
  xcrun simctl ui "$duo" content_size large
}

xcrun simctl launch "$duo" "$id" -demo board > /dev/null
sleep 10
display=1 pose=closed
is_lit 1 || true
open_it
sleep 10
# One sent while it's still opening can be lost.
display=3 pose=open-wide
fold orient portrait; sleep 3; fold orient portrait; sleep 5
screens
pose=open-tall
fold orient landscape-left; sleep 3; fold orient landscape-left; sleep 5
screens
display=1 pose=closed
fold orient portrait; fold hinge 0; sleep 10
screens
sips -Z 1311 build/duo/*.png > /dev/null
