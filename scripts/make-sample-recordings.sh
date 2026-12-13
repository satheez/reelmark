#!/bin/bash
# Makes a few short, made-up "recordings" for the README screenshots, so the Recordings window shows sample
# videos instead of anyone's real ones. Needs ffmpeg. Used by the GitHub build.
#
#   bash scripts/make-sample-recordings.sh <folder>

set -euo pipefail
OUT="${1:?Usage: make-sample-recordings.sh <folder>}"
mkdir -p "$OUT"

# name | seconds | first colour | second colour | hours ago
SAMPLES=(
    "Product demo|42|0x4f46e5|0x06b6d4|1"
    "Bug report - export button|18|0xf97316|0xef4444|3"
    "Onboarding walkthrough|95|0x10b981|0x3b82f6|27"
    "Design review notes|64|0xa855f7|0xec4899|30"
    "Weekly update|128|0x0ea5e9|0x22c55e|74"
    "Release checklist|27|0xeab308|0xf97316|122"
)

for entry in "${SAMPLES[@]}"; do
    IFS='|' read -r name seconds c0 c1 hours <<<"$entry"
    file="$OUT/$name.mp4"
    # A soft gradient "desktop" with a light app window on it, at a low frame rate to keep it quick.
    ffmpeg -hide_banner -loglevel error -y \
        -f lavfi -i "gradients=s=1280x800:r=5:d=$seconds:c0=$c0:c1=$c1:speed=0.004" \
        -vf "drawbox=x=170:y=110:w=940:h=580:color=white@0.92:t=fill,drawbox=x=170:y=110:w=940:h=46:color=0x1f2937@0.95:t=fill,drawbox=x=210:y=200:w=380:h=24:color=0x9ca3af@0.6:t=fill,drawbox=x=210:y=250:w=640:h=16:color=0xd1d5db@0.8:t=fill,drawbox=x=210:y=282:w=560:h=16:color=0xd1d5db@0.8:t=fill,drawbox=x=210:y=340:w=860:h=300:color=$c0@0.25:t=fill" \
        -c:v libx264 -preset veryfast -pix_fmt yuv420p -movflags +faststart "$file"

    # Spread the samples over the last few days, so the library shows day groups.
    if [[ "$(uname)" == "Darwin" ]]; then
        stamp=$(date -v-"${hours}"H "+%m/%d/%Y %H:%M:00")
        SetFile -d "$stamp" -m "$stamp" "$file" 2>/dev/null || touch -t "$(date -v-"${hours}"H "+%Y%m%d%H%M")" "$file"
    else
        touch -d "$hours hours ago" "$file"
    fi
done

ls -l "$OUT"
