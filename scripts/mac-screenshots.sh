#!/bin/bash
# Takes the Mac screenshots for the README and saves them in docs/images.
#
#   bash scripts/mac-screenshots.sh            build and install Reelmark first, then take the screenshots
#   bash scripts/mac-screenshots.sh --no-build use the Reelmark already in /Applications
#
# It walks you through each picture: you set up the screen, take the screenshot with a macOS shortcut
# (it goes to the clipboard), and press Return here to save it. Reelmark runs in screenshot mode meanwhile,
# so its recording bar and preview card can be captured (normally they are hidden from all captures).
# Windows screenshots are made by the GitHub build instead (Reelmark.exe --screenshots).

set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$PWD/docs/images"
APP="/Applications/Reelmark.app"
mkdir -p "$OUT"

if [[ "${1:-}" != "--no-build" ]]; then
    bash mac/build.sh --install
fi
[[ -d "$APP" ]] || { echo "Reelmark isn't in /Applications. Run: bash mac/build.sh --install"; exit 1; }

echo "→ Restarting Reelmark in screenshot mode"
osascript -e 'quit app "Reelmark"' >/dev/null 2>&1 || true
sleep 1.5
open --env REELMARK_SCREENSHOT_MODE=1 -a "$APP"
sleep 2

clear_clipboard() { osascript -e 'set the clipboard to ""' >/dev/null 2>&1 || true; }

# Writes the PNG on the clipboard to a file. Fails if the clipboard holds no picture.
save_clipboard() {
    local file="$1"
    osascript - "$file" >/dev/null 2>&1 <<'APPLESCRIPT'
on run argv
    set png to (the clipboard as «class PNGf»)
    set fh to open for access (POSIX file (item 1 of argv)) with write permission
    set eof of fh to 0
    write png to fh
    close access fh
end run
APPLESCRIPT
}

# shot <file name> <max width in pixels> <instructions…>
shot() {
    local name="$1" width="$2"
    shift 2
    echo
    echo "━━ $name"
    for line in "$@"; do echo "   $line"; done
    while true; do
        clear_clipboard
        read -r -p "   Press Return when the screenshot is on the clipboard (or type s to skip): " answer
        if [[ "$answer" == "s" ]]; then echo "   Skipped."; return; fi
        if save_clipboard "$OUT/$name"; then
            local current
            current=$(sips -g pixelWidth "$OUT/$name" | awk '/pixelWidth/ {print $2}')
            if (( current > width )); then sips --resampleWidth "$width" "$OUT/$name" >/dev/null; fi
            echo "   ✓ Saved docs/images/$name"
            return
        fi
        echo "   No picture on the clipboard yet. Take the screenshot, then press Return again."
    done
}

WINDOW="press ⌃⇧⌘4, then Space, then click"
SCREEN="press ⌃⇧⌘3 to copy the whole screen"

echo
echo "Tip: tidy the desktop first. Close private windows; they would show up in the full-screen pictures."

shot "mac-settings.png" 1800 \
    "Open Settings from Reelmark's menu bar icon and pick the Video section." \
    "Then $WINDOW the Settings window."

shot "mac-library.png" 2000 \
    "Choose Recordings… from Reelmark's menu (have a few recordings with nice names in it)." \
    "Then $WINDOW the Recordings window."

shot "mac-area.png" 2400 \
    "Press ⌃⇧2 and drag an area over something nice to look at, for example a web page." \
    "With the area and its toolbar showing, $SCREEN." \
    "Then press Esc to cancel the selection."

shot "mac-recording-bar.png" 1400 \
    "Turn on Microphone in Reelmark's menu, press ⌃⇧1 to record, and talk or play some music." \
    "While the waves are moving, $WINDOW the recording bar at the bottom of the screen." \
    "Keep recording until the next step."

shot "mac-preview.png" 1000 \
    "Press ⌃⇧0 to stop. When the preview card appears in the corner, move the pointer over it so it stays," \
    "then $WINDOW the card."

echo
echo "→ Restarting Reelmark normally"
osascript -e 'quit app "Reelmark"' >/dev/null 2>&1 || true
sleep 1.5
open -a "$APP"

echo
echo "Done. The screenshots are in docs/images:"
ls -1 "$OUT"
