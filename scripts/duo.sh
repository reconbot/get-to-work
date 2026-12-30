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
fold() { xcrun simctl spawn "$duo" "$PWD/build/duo-fold" "$@"; }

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
  settle=12 take journey -demo riding -steps YES
  settle=9 take journey-map -demo riding
  settle=9 take look -demo board -preview YES
  take bus -demo bus
  take search -demo board -search YES
  take settings -demo board -places YES
  take reminder -demo board -places YES -home YES -reminder YES
  take when -demo ahead -when YES
  xcrun simctl ui "$duo" content_size accessibility-extra-extra-extra-large
  take board-largest -demo board
  settle=9 take journey-largest -demo riding -steps YES
  xcrun simctl ui "$duo" content_size large
}

display=1 pose=closed
screens
fold hinge 180
sleep 10
# One sent while it's still opening can be lost.
display=3 pose=open-wide
fold orient portrait; sleep 3; fold orient portrait; sleep 5
screens
pose=open-tall
fold orient landscape-left; sleep 3; fold orient landscape-left; sleep 5
screens
sips -Z 1311 build/duo/*.png > /dev/null
