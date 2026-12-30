#!/usr/bin/env bash
# Photographs the app on a foldable iPhone, closed and open, into build/duo. run.sh <built iPhone app>
# Needs Xcode 27.3, the first in which a test can fold the phone (XCUIHinge), and xcodegen.
set -euo pipefail
cd "$(dirname "$0")/../.."
app=$1 shots=$PWD/build/duo
mkdir -p "$shots"
xcodebuild -version
type=$(xcrun simctl list devicetypes -j | jq -r '[.devicetypes[] | select(.name | test("Duo"))] | last | .identifier // empty')
# Only a runtime as new as that Xcode can be folded by a test: iOS 27.2 says it's unsupported.
if ! xcrun simctl list runtimes | grep -q 'iOS 27\.3.*iPhone'; then
  xcodebuild -downloadPlatform iOS 2>&1 | tr '\r' '\n' | tail -3 || true
  echo "Downloaded at ${SECONDS}s"
fi
xcrun simctl list runtimes | grep iOS
runtime=$(xcrun simctl list runtimes available -j | jq -r --arg type "$type" \
  '[.runtimes[] | select(any(.supportedDeviceTypes[]?; .identifier == $type))] | last | .identifier // empty')
[ -n "$runtime" ] || { echo "::error::No runtime here runs an iPhone Duo"; exit 1; }
duo=$(xcrun simctl create "Duo shots" "$type" "$runtime")
echo "$runtime $duo"
xcrun simctl boot "$duo"

xcodegen generate --quiet --spec scripts/duo/project.yml
xcodebuild build-for-testing -quiet -project scripts/duo/Duo.xcodeproj -scheme Duo -derivedDataPath build/duo-derived \
  -destination "platform=iOS Simulator,id=$duo"
echo "Built at ${SECONDS}s"

perl -e 'alarm shift; exec @ARGV' 600 xcrun simctl bootstatus "$duo" -b > /dev/null
echo "Ready at ${SECONDS}s"
# The keyboard's introduction covers it the first time.
xcrun simctl spawn "$duo" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true || true
xcrun simctl install "$duo" "$app"

# The test asks for each picture by writing its name. Display 1 is the outer one and 3 the inner.
while :; do
  if name=$(cat "$shots/request" 2> /dev/null) && [ -n "$name" ]; then
    display=3
    case $name in *-closed) display=1 ;; esac
    xcrun simctl io "$duo" screenshot --display=$display "$shots/$name.png" 2> /dev/null || echo "::warning::No $name"
    echo "$name at ${SECONDS}s, $(wc -c < "$shots/$name.png") bytes"
    rm -f "$shots/request"
  fi
  sleep 0.3
done &
camera=$!
trap 'kill $camera 2> /dev/null || true' EXIT
touch "$shots/test.log"
tail -f "$shots/test.log" | grep --line-buffered -E '^ +t = .*(hinge|orientation|Launch|Open|idle|Terminate)|error:' &
follower=$!
trap 'kill $camera $follower 2> /dev/null || true' EXIT
# A test that hangs would otherwise take the whole job with it, and its log.
TEST_RUNNER_SHOTS=$shots perl -e 'alarm shift; exec @ARGV' 1200 xcodebuild test-without-building -project scripts/duo/Duo.xcodeproj -scheme Duo \
  -derivedDataPath build/duo-derived -destination "platform=iOS Simulator,id=$duo" -resultBundlePath build/duo.xcresult \
  > "$shots/test.log" 2>&1 || {
  echo "Stopped at ${SECONDS}s"
  pid=$(pgrep -x GetToWork | head -1) && sample "$pid" 3 -file "$shots/app-sample.txt" > /dev/null 2>&1 || true
  xcrun simctl io "$duo" screenshot --display=1 "$shots/stopped-1.png" || true
  xcrun simctl io "$duo" screenshot --display=3 "$shots/stopped-3.png" || true
  tail -15 "$shots/test.log"
  grep -E "error|Fatal|crash|hinge" $shots/test.log | sort -u | head -30
  xcrun xcresulttool get test-results summary --path build/duo.xcresult | jq '.testFailures' || true
  exit 1
}
rm -f "$shots/request"
sips -Z 1311 "$shots"/*.png > /dev/null
# One color all over makes a small file: a display that was off.
dark=$(find "$shots" -name '*.png' -size -30k)
[ -z "$dark" ] || { echo "::error::Black: $dark"; exit 1; }
