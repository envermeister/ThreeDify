#!/bin/bash
# Builds the walkthrough GIF in the README from the app itself. Needs macOS and ffmpeg.
#   tool/make_walkthrough.sh /path/to/video.mp4
# Don't cover the app window while it runs.
set -euo pipefail
cd "$(dirname "$0")/.."
video=$(realpath "$1")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

flutter test integration_test/walkthrough_test.dart -d macos \
  --dart-define=WALKTHROUGH=true --dart-define=VIDEO="$video" --dart-define=OUTPUT="$work"

mkdir -p docs/images
ffmpeg -v error -y -f concat -i "$work/frames.txt" -filter_complex \
  "fps=8,scale=800:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" \
  docs/images/walkthrough.gif

still='crop=1120:630:0:33,scale=560:-1'
ffmpeg -v error -y -i "$work/still_2d.png" -i "$work/still_depth.png" -i "$work/still_3d.png" -filter_complex \
  "[0]$still[a];[1]$still[b];[2]$still[c];[a][b][c]hstack=inputs=3" -q:v 3 docs/images/conversion.jpg
ls -la docs/images
