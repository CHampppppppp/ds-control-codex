#!/bin/bash
# Builds the HAL plug-in bundle DSControlAudio.driver (Drivers/BluetoothAudio) into the given directory.
# The root helper ds-control-audiod installs it from DS Control.app; nothing here installs anything.
# Usage: build-audio-plugin.sh <output dir> <version> <build stamp> [arm64|universal]
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
out="$1"; version="$2"; build="$3"; architectures="${4:-universal}"
src="$root/Drivers/BluetoothAudio"
bundle="$out/DSControlAudio.driver"
rm -rf "$bundle"; mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
arch_flags=(-arch arm64); [ "$architectures" = universal ] && arch_flags+=(-arch x86_64)
clang -bundle -O2 -std=c11 -Wall -Werror -fvisibility=hidden -mmacosx-version-min=14.0 "${arch_flags[@]}" \
  -I "$src/shared/include" \
  "$src/plugin/ds5_plugin.c" "$src/shared/ds5_port.c" "$src/shared/ds5_shm.c" "$src/shared/ds5_ring.c" "$src/shared/ds5_protocol.c" \
  -framework CoreAudio -framework CoreFoundation \
  -o "$bundle/Contents/MacOS/DSControlAudio"
sed -e "s/@VERSION@/$version/" -e "s/@BUILD@/$build/" "$src/plugin/Info.plist" > "$bundle/Contents/Info.plist"
plutil -lint "$bundle/Contents/Info.plist" >/dev/null
cp "$src/LICENSE" "$bundle/Contents/Resources/LICENSE.txt"
nm -gU "$bundle/Contents/MacOS/DSControlAudio" | grep -q "_DSControlAudio_Create" || { echo "factory symbol missing" >&2; exit 1; }
echo "$bundle"
