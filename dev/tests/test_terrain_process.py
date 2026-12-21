"""Run actual Godot exit modes against the terrain launcher's reporting boundary."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class TerrainProcessTests(unittest.TestCase):
    def test_reused_output_preserves_failed_attempt_and_rejects_old_success(self):
        with tempfile.TemporaryDirectory(prefix="colony-terrain-history-") as temporary:
            project = Path(temporary)
            (project / "project.godot").write_text('[application]\nconfig/name="Terrain history fixture"\n')
            fixture = project / "dev/tests"
            fixture.mkdir(parents=True)
            for name in ["terrain_process_fixture.gd", "terrain_process_fixture.tscn"]:
                shutil.copyfile(ROOT / "dev/tests" / name, fixture / name)
            output = project / "output"
            command = ["python3", str(ROOT / "dev/tools/run_terrain_process.py"), "--output", str(output), "--frame-budget", "8", "--", os.environ.get("GODOT_BIN", "godot"), "--headless", "--path", str(project), "--quit-after", "8", "res://dev/tests/terrain_process_fixture.tscn", "--"]
            first = subprocess.run(command + ["early"], capture_output=True, text=True)
            original = (output / "engine.log").read_bytes()
            (output / "capture.png").write_bytes(b"previous screenshot")
            second = subprocess.run(command + ["complete"], capture_output=True, text=True)
            third = subprocess.run(command + ["early"], capture_output=True, text=True)
            self.assertEqual([first.returncode, second.returncode, third.returncode], [1, 0, 1])
            self.assertEqual(json.loads((output / "process-report.json").read_text())["outcome"], "premature_clean_exit")
            self.assertTrue((output / "previous").is_dir(), "rerunning the launcher must preserve its earlier failed evidence")
            previous = list((output / "previous").iterdir())
            self.assertEqual(len(previous), 2)
            failed = next(path for path in previous if json.loads((path / "process-report.json").read_text())["outcome"] == "premature_clean_exit")
            self.assertEqual((failed / "engine.log").read_bytes(), original)
            self.assertEqual((failed / "capture.png").read_bytes(), b"previous screenshot")
            self.assertTrue((failed / "lifecycle.jsonl").exists())

    def test_native_exit_modes_remain_distinguishable(self):
        cases = {
            "complete": "passed",
            "early": "premature_clean_exit",
            "stale_report": "premature_clean_exit",
            "incomplete_report": "premature_clean_exit",
            "missing_terminal": "premature_clean_exit",
            "exit_error": "exit_error",
            "assertion_failure": "assertions_failed",
            "frame_budget": "frame_budget",
            "window_close": "window_close",
            "signal": "signal",
            "script_error": "engine_error",
        }
        with tempfile.TemporaryDirectory(prefix="colony-terrain-process-") as temporary:
            project = Path(temporary)
            (project / "project.godot").write_text('[application]\nconfig/name="Terrain process fixture"\n')
            fixture = project / "dev/tests"
            fixture.mkdir(parents=True)
            for name in ["terrain_process_fixture.gd", "terrain_process_fixture.tscn"]:
                shutil.copyfile(ROOT / "dev/tests" / name, fixture / name)
            for mode, expected in cases.items():
                with self.subTest(mode=mode):
                    output = project / mode
                    if mode == "stale_report":
                        output.mkdir()
                        (output / "ui-report.json").write_text(json.dumps({"completed": True, "failures": []}))
                        (output / "engine.log").write_text("UI TESTS PASS\n")
                    result = subprocess.run([
                        "python3", str(ROOT / "dev/tools/run_terrain_process.py"),
                        "--output", str(output), "--frame-budget", "8", "--",
                        os.environ.get("GODOT_BIN", "godot"), "--headless", "--path", str(project),
                        "--quit-after", "8", "res://dev/tests/terrain_process_fixture.tscn", "--", mode,
                    ], capture_output=True, text=True)
                    self.assertTrue((output / "process-report.json").exists(), result.stderr)
                    report = json.loads((output / "process-report.json").read_text())
                    self.assertEqual(report["outcome"], expected, report)
                    self.assertEqual(result.returncode, 0 if mode == "complete" else 1)
                    if mode == "signal":
                        self.assertLess(report["returncode"], 0)
                    elif mode in ["exit_error", "assertion_failure"]:
                        self.assertEqual(report["returncode"], 1)
                    else:
                        self.assertEqual(report["returncode"], 0)
                    print(json.dumps({"case": mode, "outcome": report["outcome"], "native_returncode": report["returncode"], "last_frame": report["last_frame"]}), flush=True)


if __name__ == "__main__":
    unittest.main()
