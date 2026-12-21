#!/usr/bin/env bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/../.." && pwd)"
task_root="$(mktemp -d -t colony-build-delivery-ui-XXXXXX)"
capture_root="${COLONY_OUTPUT_ROOT:-/tmp/colony-validation}/build-delivery"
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
  if [ "$size" = 1280x720 ]; then movie=(--write-movie "$COLONY_CAPTURE_DIR/build-delivery.avi"); fi
  python3 "$project_root/dev/tools/run_terrain_process.py" --output "$COLONY_CAPTURE_DIR" --frame-budget 3000 -- \
    "${GODOT_BIN:-godot}" --path "$task_root/project" --display-driver x11 --audio-driver Dummy --resolution "$size" --fixed-fps 30 --quit-after 3000 "${movie[@]}" res://dev/tests/build_delivery_visual.tscn
done
# Exercise native minimization and fresh-pixel readback through the same runner.
python3 "$project_root/dev/tools/run_terrain_process.py" --output "$capture_root/minimized-capture" --frame-budget 1000 -- \
  "${GODOT_BIN:-godot}" --path "$task_root/project" --display-driver x11 --audio-driver Dummy --resolution 640x360 --fixed-fps 30 --quit-after 1000 res://dev/tests/minimized_capture.tscn
ffmpeg -hide_banner -loglevel error -y -i "$capture_root/1280x720/build-delivery.avi" -c:v libx264 -crf 18 -pix_fmt yuv420p -an "$capture_root/1280x720/build-delivery.mp4"
cp "$capture_root/1280x720/build-delivery.mp4" "$capture_root/build-delivery.mp4"
rm "$capture_root/1280x720/build-delivery.avi"
