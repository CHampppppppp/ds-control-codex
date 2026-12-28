#!/bin/bash
# The window of the DMG as Finder keeps it: assets/dmg/DS_Store, and the picture at both sizes in one file. Run it on a Mac
# after changing assets/dmg/background@2x.png or the places below; package-app.sh only copies what it leaves. It opens the window for
# a moment, and macOS asks once whether Finder may be controlled.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
work="$(mktemp -d)"; volume="DS Control"; mount=""
trap '[ -z "$mount" ] || hdiutil detach "$mount" -quiet || true; rm -rf "$work"' EXIT
[ ! -e "/Volumes/$volume" ] || { echo "先推出已经打开的「$volume」" >&2; exit 1; }
sips -s dpiWidth 144 -s dpiHeight 144 "$root/assets/dmg/background@2x.png" --out "$work/b@2x.png" >/dev/null
sips -z 480 720 -s dpiWidth 72 -s dpiHeight 72 "$root/assets/dmg/background@2x.png" --out "$work/b.png" >/dev/null
tiffutil -cathidpicheck "$work/b.png" "$work/b@2x.png" -out "$root/assets/dmg/background.tiff"
# Finder only needs something of that name; the icon is asked for each time.
mkdir -p "$work/stage/DS Control.app/Contents" "$work/stage/.background"
cp "$root/assets/dmg/background.tiff" "$work/stage/.background/"
ln -s /Applications "$work/stage/Applications"
hdiutil create -volname "$volume" -srcfolder "$work/stage" -format UDRW -size 20m "$work/window.dmg" -quiet
hdiutil attach "$work/window.dmg" -readwrite -noverify -noautoopen -quiet
mount="/Volumes/$volume"
# Bounds are the window with its title bar (28 points).
osascript <<SCRIPT
tell application "Finder"
  tell disk "$volume"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set pathbar visible of container window to false
    set bounds of container window to {240, 160, 960, 668}
    set options to icon view options of container window
    set arrangement of options to not arranged
    set icon size of options to 112
    set text size of options to 13
    set background picture of options to file ".background:background.tiff"
    set position of item "DS Control.app" of container window to {190, 340}
    set position of item "Applications" of container window to {530, 340}
    update without registering applications
    delay 2
    close
  end tell
end tell
SCRIPT
sync; sleep 2
cp "$mount/.DS_Store" "$root/assets/dmg/DS_Store"
echo "assets/dmg/DS_Store、background.tiff 已更新"
