#!/usr/bin/env bash
# Feeds CommuteCore hostile data with libFuzzer, until it crashes or the time is up. Needs swift.org's
# toolchain on Linux, as Xcode's has no libFuzzer.
#
#   scripts/fuzz.sh                      every target for a minute each
#   scripts/fuzz.sh realtime 600         one target for 10 minutes
#   scripts/fuzz.sh realtime <file>      one input again, such as a crash it saved
set -euo pipefail
cd "$(dirname "$0")/.."

core=Packages/CommuteCore
work=${FUZZ_WORK:-/tmp/get-to-work-fuzz}
fixtures=$core/Tests/CommuteCoreTests/Fixtures
targets=(realtime trains schedule columns gtfs weather saved taps crash-report)
mkdir -p "$work"

# One module, so the targets reach what isn't public. The compiler leaves files where it runs.
root=$PWD
cd "$work"
swiftc -O -g -wmo -num-threads 4 -parse-as-library -swift-version 6 -module-name CommuteFuzz -sanitize=fuzzer,address \
    "$root/$core"/Sources/CommuteCore/*.swift "$root/$core"/Fuzz/*.swift -o fuzz
cd "$root"

fuzz() {
    local target=$1
    shift
    mkdir -p "$work/$target"
    local length=4096
    case $target in
        # The Feed's reader needs a real one to start from.
        realtime) for feed in 0 1 2 3; do { printf "\\x0$feed"; cat $fixtures/realtime.pb; } >"$work/$target/seed-$feed"; done ;;
        schedule) ;;
        # For the rest, the bytes only choose what to damage, and too few of them choose nothing.
        *)
            length=256
            for seed in $(seq 40); do head -c 160 /dev/urandom >"$work/$target/seed-$seed"; done
            ;;
    esac
    # Foundation's own JSON reader leaks on Linux.
    ASAN_OPTIONS=detect_leaks=0 FUZZ_TARGET=$target FUZZ_FIXTURES=$fixtures "$work/fuzz" -artifact_prefix="$work/$target-" -timeout=20 -rss_limit_mb=2048 \
        -max_len=$length -len_control=0 -print_final_stats=1 "$@"
}

if [[ $# -eq 0 ]]; then
    for target in "${targets[@]}"; do fuzz "$target" -max_total_time=60 "$work/$target"; done
elif [[ -f ${2:-} ]]; then
    fuzz "$1" "$2"
else
    fuzz "$1" -max_total_time="${2:-60}" "$work/$1"
fi
