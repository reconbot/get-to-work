#!/usr/bin/env bash
# Keeps the App Group through a release (ADR 0001).
# entitlements.sh sign <archive>: ad-hoc signs an unsigned archive with its entitlements, which the
#   export reads from the signature when it signs for real.
# entitlements.sh check <ipa>: fails if the export lost them. The app would still run, with a widget
#   that never learns where home and work are.
set -euo pipefail
cd "$(dirname "$0")/.."
group=group.net.rbrtr.gettowork

check() { # <app>
  local code
  for code in "$1" "$1/PlugIns/GetToWorkWidget.appex"; do
    codesign -d --entitlements - --xml "$code" 2> /dev/null | grep -q "$group" || {
      echo "::error::$(basename "$code") isn't signed with $group" >&2
      exit 1
    }
  done
}

case $1 in
  sign)
    app=$2/Products/Applications/GetToWork.app
    # Inside out: signing the app seals what's in it.
    for watch in "$app"/Watch/*.app; do codesign --force --sign - "$watch"; done
    codesign --force --sign - --entitlements Widget/GetToWorkWidget.entitlements "$app/PlugIns/GetToWorkWidget.appex"
    codesign --force --sign - --entitlements App/GetToWork.entitlements "$app"
    check "$app"
    ;;
  check)
    folder=$(mktemp -d)
    trap 'rm -rf "$folder"' EXIT
    unzip -q "$2" -d "$folder"
    check "$folder/Payload/GetToWork.app"
    ;;
  *) echo "usage: entitlements.sh sign <archive> | check <ipa>" >&2; exit 2 ;;
esac
