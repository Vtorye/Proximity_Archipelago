#!/usr/bin/env bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/../.." && pwd)"
task_root="$(mktemp -d -t colony-terrain-ui-XXXXXX)"
capture_root="${COLONY_OUTPUT_ROOT:-/tmp/colony-validation}/terrain"
mkdir -p "$capture_root"
trap 'rm -rf "$task_root"' EXIT
source "$project_root/dev/tools/test_project.sh"
if ! prepare_test_project "$project_root" "$task_root"; then
  cp "$task_root/"*.log "$capture_root/"
  exit 1
fi
export COLONY_SOURCE_REVISION="$(git -C "$project_root" rev-parse HEAD)"
for size in 1280x720 960x600; do
  export COLONY_CAPTURE_DIR="$capture_root/$size"
  mkdir -p "$COLONY_CAPTURE_DIR"
  movie=()
  if [ "$size" = 1280x720 ]; then movie=(--write-movie "$COLONY_CAPTURE_DIR/terrain.avi"); fi
  # Allow the physical delivery walkthrough to finish even when rendering is slow.
  # A complete UI TESTS PASS report remains mandatory below.
  python3 "$project_root/dev/tools/run_terrain_process.py" --output "$COLONY_CAPTURE_DIR" --frame-budget 12000 -- \
    "${GODOT_BIN:-godot}" --path "$task_root/project" --display-driver x11 --audio-driver Dummy --resolution "$size" --fixed-fps 30 --quit-after 12000 "${movie[@]}" res://dev/tests/terrain_visual.tscn
done
ffmpeg -hide_banner -loglevel error -y -i "$capture_root/1280x720/terrain.avi" -c:v libx264 -crf 18 -pix_fmt yuv420p -an "$capture_root/1280x720/terrain.mp4"
cp "$capture_root/1280x720/terrain.mp4" "$capture_root/terrain.mp4"
rm "$capture_root/1280x720/terrain.avi"
