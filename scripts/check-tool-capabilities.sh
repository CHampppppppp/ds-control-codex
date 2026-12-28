#!/usr/bin/env bash
# AC-COVER B1 (supplement §四 1): what a package's Agent tool can do, and whether it takes away what the installed
# DS Control has, so a newer build never quietly removes the Agents' tool.
#
#   scripts/check-tool-capabilities.sh <new .app> [<installed .app>]
#
# Prints the new package's capabilities, one per line: `tool:dsctl`, `tool:agent-skill`, then what its
# `dsctl --capabilities` lists (`wire:<n>`, `cmd:<name>`). The installed App's list is its Info.plist's
# `DSControlToolCapabilities`; one from before the list counts as `tool:dsctl` when it has a dsctl (that dsctl is never
# run). A new wire version is not a loss: dsctl and the App in one package speak the same one. Anything else the
# installed App has and the new one lacks is listed on stderr and the script exits 1, unless DS_ALLOW_TOOL_LOSS=1
# (the maintainer's call).
set -euo pipefail
new_app="$1"
installed_app="${2:-/Applications/DS Control.app}"

new=()
if [ -x "$new_app/Contents/MacOS/dsctl" ]; then
  new+=("tool:dsctl")
fi
if [ -f "$new_app/Contents/Resources/agent-skill/ds-control/SKILL.md" ]; then
  new+=("tool:agent-skill")
fi
if [ -x "$new_app/Contents/MacOS/dsctl" ]; then
  while IFS= read -r capability; do
    if [ -n "$capability" ]; then new+=("$capability"); fi
  done < <("$new_app/Contents/MacOS/dsctl" --capabilities)
fi

installed=()
plist="$installed_app/Contents/Info.plist"
if [ -f "$plist" ]; then
  if count=$(plutil -extract DSControlToolCapabilities raw -o - "$plist" 2>/dev/null); then
    for ((i = 0; i < count; i++)); do
      installed+=("$(plutil -extract "DSControlToolCapabilities.$i" raw -o - "$plist")")
    done
  elif [ -x "$installed_app/Contents/MacOS/dsctl" ]; then
    installed+=("tool:dsctl")
  fi
fi

new_wire=false
for capability in "${new[@]+"${new[@]}"}"; do
  if [[ "$capability" == wire:* ]]; then new_wire=true; fi
done
lost=()
for capability in "${installed[@]+"${installed[@]}"}"; do
  if [[ "$capability" == wire:* ]] && $new_wire; then continue; fi
  found=false
  for have in "${new[@]+"${new[@]}"}"; do
    if [ "$have" = "$capability" ]; then found=true; break; fi
  done
  $found || lost+=("$capability")
done

if [ "${#lost[@]}" -gt 0 ]; then
  echo "This package's Agent tool lacks what the installed DS Control has ($installed_app):" >&2
  printf '  %s\n' "${lost[@]}" >&2
  if [ "${DS_ALLOW_TOOL_LOSS:-0}" != 1 ]; then
    echo "Not packaged. If that is meant, the maintainer runs it again with DS_ALLOW_TOOL_LOSS=1." >&2
    exit 1
  fi
  echo "DS_ALLOW_TOOL_LOSS=1: packaging anyway." >&2
fi
printf '%s\n' "${new[@]+"${new[@]}"}"
