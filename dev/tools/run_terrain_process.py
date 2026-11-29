#!/usr/bin/env python3
"""Preserve one GUI-check process's exit, log and runner lifecycle evidence.

Used by terrain and physical build-delivery checks; the entry-point filename is
retained so existing diagnostic commands continue to work.
"""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time


def memory_events():
    result = {}
    vmstat = Path("/proc/vmstat")
    if vmstat.exists():
        result["oom_kill"] = next(int(line.split()[1]) for line in vmstat.read_text().splitlines() if line.startswith("oom_kill "))
    events = Path(f"/sys/fs/cgroup/user.slice/user-{os.getuid()}.slice/memory.events")
    if events.exists():
        result["user_memory_events"] = events.read_text()
    groups = Path("/proc/self/cgroup")
    if groups.exists():
        for line in groups.read_text().splitlines():
            if line.startswith("0::"):
                current = Path("/sys/fs/cgroup") / line[3:].lstrip("/") / "memory.events"
                if current.exists(): result["process_memory_events"] = current.read_text()
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--frame-budget", type=int, required=True)
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    if args.frame_budget <= 0:
        parser.error("--frame-budget must be positive")
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    if not command:
        parser.error("an engine command is required after --")
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    # Keep convenient current paths without destroying evidence on a rerun.
    # Moving every prior artifact also keeps an old success out of this attempt.
    existing = [path for path in output.iterdir() if path.name != "previous"]
    if existing:
        history = output / "previous"
        history.mkdir(exist_ok=True)
        attempt = Path(tempfile.mkdtemp(prefix="attempt-", dir=history))
        for path in existing:
            shutil.move(str(path), str(attempt / path.name))
    env = os.environ.copy()
    env["COLONY_CAPTURE_DIR"] = str(output)
    env["COLONY_RUN_TRACE"] = str(output / "lifecycle.jsonl")
    before = memory_events()
    started = time.monotonic()
    with (output / "engine.log").open("w") as log:
        try:
            child = subprocess.run(command, env=env, stdout=log, stderr=subprocess.STDOUT)
            returncode = child.returncode
        except OSError as error:
            log.write(str(error) + "\n")
            returncode = None
    text = (output / "engine.log").read_text(errors="replace")
    print(text, end="", flush=True)
    events = []
    trace = output / "lifecycle.jsonl"
    if trace.exists():
        for line in trace.read_text().splitlines():
            try:
                events.append(json.loads(line))
            except json.JSONDecodeError:
                pass  # An interrupted final line stays preserved in the raw trace.
    final = None
    report_path = output / "ui-report.json"
    if report_path.exists():
        try:
            final = json.loads(report_path.read_text())
        except json.JSONDecodeError:
            pass
    last_frame = max((event.get("frame", 0) for event in events), default=0)
    if returncode is None:
        outcome = "launch_error"
    elif returncode < 0:
        outcome = "signal"
    elif re.search(r"SCRIPT ERROR|ERROR:|leaked", text):
        outcome = "engine_error"
    elif "UI FAIL" in text or isinstance(final, dict) and final.get("failures"):
        outcome = "assertions_failed"
    elif returncode != 0:
        outcome = "exit_error"
    elif isinstance(final, dict) and final.get("completed") is True and final.get("failures") == [] and "UI TESTS PASS\n" in text:
        outcome = "passed"
    elif any(event.get("event") == "window_close" for event in events):
        outcome = "window_close"
    elif last_frame >= args.frame_budget - 1:
        outcome = "frame_budget"
    else:
        outcome = "premature_clean_exit"
    report = {
        "command": command, "returncode": returncode,
        "signal": -returncode if returncode is not None and returncode < 0 else None,
        "outcome": outcome, "seconds": time.monotonic() - started,
        "last_frame": last_frame, "frame_budget": args.frame_budget,
        "last_event": events[-1] if events else None,
        "ui_report": final, "memory_before": before, "memory_after": memory_events(),
    }
    (output / "process-report.json").write_text(json.dumps(report, indent=2) + "\n")
    print("TERRAIN PROCESS " + json.dumps(report), flush=True)
    return 0 if outcome == "passed" else 1


if __name__ == "__main__":
    sys.exit(main())
