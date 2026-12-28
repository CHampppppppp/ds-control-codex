#!/bin/bash
# A second look, on Windows, at the code only macOS builds (PlatformMac, PlatformHost's macOS half, ds-pad and its
# tests): the Swift compiler type-checks it against EMPTY stand-ins of the system frameworks.
#
# It cannot say the code is right: every name that comes from AppKit, IOKit and the rest is an error here, and an
# expression with one in it is not checked further. What it can say is what changed. A step that edits this code
# without being able to build it runs this before and after and reads the errors that are new: a name that moved to
# another module and is not imported, a member that is not visible from outside its module, a typing slip.
#
#   scripts/xplat/shadow-check.sh --save before     errors of the tree as it is, kept under .build/shadow/before.txt
#   scripts/xplat/shadow-check.sh --compare before  errors now that were not there (or are more) than in "before"
#
# Run `swift build --build-tests` first: the shared modules are read from that build. Exit status 1 when --compare
# finds anything new. The real check is still the Mac.
set -u
cd "$(git rev-parse --show-toplevel)" || exit 1
mode="${1:-}"; name="${2:-}"
case "$mode" in --save|--compare) [ -n "$name" ] || { echo "a name is needed" >&2; exit 2; } ;; *) echo "usage: $0 --save <name> | --compare <name>" >&2; exit 2 ;; esac

out=.build/shadow; work="$out/work"; stubs="$work/stubs"; mods="$work/mod"
# SHADOW_MODULES="ds_padTests" checks only those again and keeps the others' results from the last run.
all="PlatformMac PlatformHost ds_pad ds_padTests"; chosen="${SHADOW_MODULES:-$all}"
[ "$chosen" = "$all" ] && rm -rf "$work"
mkdir -p "$stubs" "$mods"
products="$(ls -d .build/out/Products/Debug-* 2>/dev/null | head -n 1)"
[ -n "$products" ] || { echo "no build found: run swift build --build-tests first" >&2; exit 2; }

: > "$stubs/empty.h"
{
  for module in AVFoundation AppKit ApplicationServices AudioToolbox CFNetwork CoreAudio CoreFoundation CoreGraphics \
                CryptoKit Darwin GameController Network PadAudioShared PadCodec QuartzCore Security ServiceManagement \
                Speech UniformTypeIdentifiers WebKit XPC dnssd zlib AudioHelperCore; do
    echo "module $module { header \"empty.h\" export * }"
  done
  echo 'module IOKit { header "empty.h" export * explicit module hid { header "empty.h" export * } }'
  echo 'module Carbon { header "empty.h" export * explicit module HIToolbox { header "empty.h" export * } }'
} > "$stubs/module.modulemap"

xctest="$(ls -d "${SDKROOT:-}"/../../Library/XCTest-*/usr/lib/swift/windows 2>/dev/null | head -n 1)"
# SwiftPM names the package after the folder it is in; `package` declarations are only seen under the same name.
# The modules checked here come before the built ones: PlatformHost is built from the Windows folder, and the App
# must be checked against the macOS one.
package="$(basename "$PWD" | sed -E 's/[^A-Za-z0-9_]/_/g')"
common=(-Xfrontend -experimental-allow-module-with-compiler-errors -I "$mods" -I "$products" -I "$stubs" -package-name "$package")
[ -n "$xctest" ] && common+=(-I "$xctest")
# The package's C modules that build here (COpus): the module maps SwiftPM wrote for them.
for map in .build/out/Intermediates.noindex/GeneratedModuleMaps-*/*.modulemap; do
  [ -f "$map" ] && common+=(-Xcc "-fmodule-map-file=$map")
done

# module <name> <folder> [extra flags]: type-check the folder's sources as that module and keep its errors.
module() {
  local module="$1" folder="$2"; shift 2
  case " $chosen " in *" $module "*) ;; *) return 0 ;; esac
  find "$folder" -name '*.swift' | sort > "$work/$module.files"
  swiftc -emit-module -module-name "$module" -emit-module-path "$mods/$module.swiftmodule" "${common[@]}" "$@" \
    @"$work/$module.files" > "$work/$module.log" 2>&1
}
module PlatformMac Sources/PlatformMac
module PlatformHost Sources/PlatformHostMac
module ds_pad Sources/ds-pad -enable-testing -parse-as-library
module ds_padTests Tests/ds-padTests

# One line for each error (the compiler prints some twice), then without its place in the file, so that an edit above
# it does not make it look new. What is counted is how often a file has a message.
for one in PlatformMac PlatformHost ds_pad ds_padTests; do
  sed -e 's/\x1b\[[0-9;]*m//g' "$work/$one.log" | grep -E '^[^ ].*\.swift:[0-9]+:[0-9]+: error: ' \
    | sort -u | tr '\\\\' '/' | sed -E 's#^.*/(Sources|Tests)/#\1/#; s#:[0-9]+:[0-9]+: error: #: #'
done | sort | uniq -c | sed -E 's/^ +//' > "$work/errors.txt"
total="$(wc -l < "$work/errors.txt" | tr -d ' ')"

if [ "$mode" = --save ]; then
  cp "$work/errors.txt" "$out/$name.txt"
  echo "saved $out/$name.txt: $total different errors"
  exit 0
fi
[ -f "$out/$name.txt" ] || { echo "no $out/$name.txt: run --save $name on the tree before the change" >&2; exit 2; }
# New: a (file, message) that was not there, or is there more often.
awk 'NR==FNR { n=$1; $1=""; before[$0]=n; next } { n=$1; $1=""; if (!($0 in before) || n > before[$0]) print n "" $0 }' \
  "$out/$name.txt" "$work/errors.txt" > "$work/new.txt"
new="$(wc -l < "$work/new.txt" | tr -d ' ')"
echo "$total different errors now, $(wc -l < "$out/$name.txt" | tr -d ' ') in $name; new or more frequent: $new"
cat "$work/new.txt"
[ "$new" -eq 0 ]
