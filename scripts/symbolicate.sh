#!/usr/bin/env bash
# Adds the line and function to the iPhone app's frames in a debug report. Needs llvm-symbolizer, which the
# swift.org toolchain has. symbolicate.sh <folder of dSYMs from the same build> <debug report>
set -euo pipefail
dsyms=$1
report=$2
PATH=$PATH:/opt/swift/usr/bin

dwarf=$dsyms/GetToWork.app.dSYM/Contents/Resources/DWARF/GetToWork
[ -f "$dwarf" ] || { echo "no GetToWork.app.dSYM in $dsyms" >&2; exit 1; }

while IFS= read -r line; do
  printf '%s\n' "$line"
  [[ $line =~ ^([0-9]+)\ GetToWork\ \+\ 0x([0-9a-f]+)$ ]] || continue
  # An app's code is linked to start at 4 GB, and the report counts from there.
  address=$((16#${BASH_REMATCH[2]} + 0x100000000))
  # Every frame but the first is where a call returns to, which can be the next line of code.
  [ "${BASH_REMATCH[1]}" = 0 ] || address=$((address - 1))
  # The place first, then the function: SwiftUI's names run to thousands of characters.
  llvm-symbolizer --obj="$dwarf" --functions --inlining "$(printf '0x%x' "$address")" \
    | swift demangle --simplified \
    | awk 'NF { if (name == "") name = $0; else { sub(".*/", ""); print "    " $0 "  " substr(name, 1, 120); name = "" } }'
done < "$report"
