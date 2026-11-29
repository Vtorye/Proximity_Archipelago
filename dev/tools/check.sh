#!/usr/bin/env bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/../.." && pwd)"
check_root="$(mktemp -d -t colony-check-XXXXXX)"
trap 'rm -rf "$check_root"' EXIT
source "$project_root/dev/tools/test_project.sh"
prepare_test_project "$project_root" "$check_root"
godot_binary="${GODOT_BIN:-godot}"
"$godot_binary" --headless --path "$check_root/project" --script res://dev/tools/check_dialogue_assets.gd
if ! "$godot_binary" --headless --path "$check_root/project" --fixed-fps 60 res://dev/tests/test_runner.tscn > "$check_root/tests.log" 2>&1; then cat "$check_root/tests.log"; exit 1; fi
cat "$check_root/tests.log"
if rg -qi '(script error|error):|leaked|tests fail' "$check_root/tests.log" || ! rg -q '^TESTS PASS$' "$check_root/tests.log"; then exit 1; fi
if ! "$godot_binary" --headless --path "$check_root/project" res://dev/tests/nest_test.tscn > "$check_root/nest.log" 2>&1; then cat "$check_root/nest.log"; exit 1; fi
cat "$check_root/nest.log"
if rg -qi '(script error|error):|leaked|nest test fail' "$check_root/nest.log" || ! rg -q '^NEST TEST PASS$' "$check_root/nest.log"; then exit 1; fi

# Exercise real audio-thread retirement independently of scene delta and match speed.
for timing in real fixed; do
  timing_args=()
  if [ "$timing" = fixed ]; then timing_args=(--fixed-fps 60); fi
  for speed in 1 2 4; do
    status=0
    "$godot_binary" --headless --path "$check_root/project" "${timing_args[@]}" res://dev/tests/shutdown_test.tscn -- "$speed" > "$check_root/shutdown.log" 2>&1 || status=$?
    cat "$check_root/shutdown.log"
    # The fixture intentionally requests a nonzero exit code to verify forwarding.
    if [ "$status" -ne 7 ] || rg -qi '(script error|error):|leaked' "$check_root/shutdown.log" || ! rg -q '^AUDIO SHUTDOWN PASS' "$check_root/shutdown.log"; then exit 1; fi
  done
done

# Native exit modes must stay distinguishable even when Godot exits with code zero.
python3 "$check_root/project/dev/tests/test_terrain_process.py"
