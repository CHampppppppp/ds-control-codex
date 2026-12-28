#!/bin/bash
# Refreshes Vendor/opus from an Opus checkout: the portable float build only (no SIMD, no DNN), compiled by
# SwiftPM as the COpus target. Usage: bash scripts/vendor-opus.sh <opus checkout at v1.6.1>
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
src="$(cd "$1" && pwd -P)"
commit=22244de5a79bd1d6d623c32e72bf1954b56235be # v1.6.1
[ "$(git -C "$src" rev-parse HEAD)" = "$commit" ] || { echo "checkout must be at $commit (v1.6.1)" >&2; exit 1; }
dest="$root/Vendor/opus"
rm -rf "$dest"; mkdir -p "$dest"
list() { awk -v v="$1" '$1==v{f=1;next} f&&/^[A-Z_0-9]+ *=/{f=0} f' "$src/$2" | tr -d '\\' | tr -s ' \t' '\n' | grep '\.c$' || true; }
{
  list CELT_SOURCES celt_sources.mk; list SILK_SOURCES silk_sources.mk; list SILK_SOURCES_FLOAT silk_sources.mk
  list OPUS_SOURCES opus_sources.mk; list OPUS_SOURCES_FLOAT opus_sources.mk
} | grep -v '/x86/' | while read -r f; do mkdir -p "$dest/$(dirname "$f")"; cp "$src/$f" "$dest/$f"; done
for d in celt silk silk/float silk/fixed src include celt/arm celt/x86 silk/arm silk/x86; do
  mkdir -p "$dest/$d"; cp "$src/$d"/*.h "$dest/$d/"
done
cp "$src/COPYING" "$dest/COPYING"
echo "Opus v1.6.1 ($commit), float build sources from celt/silk/opus_sources.mk; SIMD and DNN excluded." > "$dest/VERSION.txt"
