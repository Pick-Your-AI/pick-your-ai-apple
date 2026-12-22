"""Exercise the simulator workflow's actual aggregation step with partial reruns."""

import os
from pathlib import Path
import subprocess
import tempfile
import textwrap
import unittest


WORKFLOW = Path(__file__).resolve().parents[3] / ".github/workflows/native-ui.yml"


class NativeEvidenceTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.parts = self.root / ".build/native-parts"
        self.out = self.root / ".build/native-evidence"
        self.workflow = WORKFLOW.read_text()
        step = self.workflow.split("      - name: Combine runtime and launch logs\n", 1)[1]
        self.script = textwrap.dedent(step.split("        run: |\n", 1)[1].split("\n      - name:", 1)[0])

    def build(self, attempt):
        folder = self.parts / f"native-parts-{attempt}-build"
        folder.mkdir(parents=True)
        for name in ("simulator-product.json", "model-tests.txt"):
            (folder / name).write_text(f"{attempt}\n")

    def smoke(self, family, attempt, *, build=1, passed=True):
        folder = self.parts / f"native-parts-{build}-{family}-{attempt}"
        folder.mkdir(parents=True)
        for key in ("launch", "runtimes"):
            (folder / f"{key}-{family}.txt").write_text(f"{key} {family} {attempt}\n")
        if passed:
            (folder / f"passed-{family}.txt").write_text(f"{attempt}\n")
        return folder

    def assemble(self, current, build=1, success=True):
        result = subprocess.run(
            ["bash", "-c", self.script], cwd=self.root, capture_output=True, text=True,
            env=dict(os.environ, GITHUB_RUN_ATTEMPT=str(current), BUILD_ATTEMPT=str(build)),
            timeout=10,
        )
        self.assertEqual(result.returncode == 0, success, result.stderr)

    def test_workflow_uses_the_build_identity_and_unique_artifact_directories(self):
        self.assertIn("attempt: ${{ github.run_attempt }}", self.workflow)
        self.assertIn("name: native-simulator-app-${{ github.run_attempt }}", self.workflow)
        self.assertIn("name: native-simulator-app-${{ needs.simulator_build.outputs.attempt }}", self.workflow)
        self.assertIn("name: native-parts-${{ github.run_attempt }}-build", self.workflow)
        prefix = "native-parts-${{ needs.simulator_build.outputs.attempt }}-"
        self.assertIn("name: " + prefix + "${{ matrix.family }}-${{ github.run_attempt }}", self.workflow)
        self.assertIn("pattern: " + prefix + "*", self.workflow)
        self.assertIn("merge-multiple: false", self.workflow)

    def test_partial_reruns_combine_latest_numeric_attempts_per_family(self):
        self.build(1)
        self.smoke("iPhone", 1, passed=False)
        self.smoke("iPhone", 9, passed=False)
        self.smoke("iPhone", 10)
        self.smoke("iPad", 2)
        self.smoke("iPad", 1, passed=False)
        self.assemble(10)
        self.assertEqual((self.out / "attempts.txt").read_text(), "build=1\niPhone=10\niPad=2\n")
        for log in ("launch", "runtimes"):
            self.assertEqual((self.out / f"{log}.txt").read_text(),
                             f"=== iPhone ===\n{log} iPhone 10\n=== iPad ===\n{log} iPad 2\n")

    def test_new_build_cannot_use_previous_device_logs(self):
        self.build(1)
        self.build(2)
        self.smoke("iPhone", 1)
        self.smoke("iPad", 2, build=2)
        self.assemble(2, build=2, success=False)
        self.assertFalse((self.out / "launch-iPhone.txt").exists())

    def test_latest_failed_attempt_cannot_fall_back_to_prior_success(self):
        self.build(1)
        self.smoke("iPhone", 1)
        self.smoke("iPad", 1)
        self.smoke("iPad", 2, passed=False)
        self.assemble(2, success=False)
        self.assertEqual((self.out / "launch-iPad.txt").read_text(), "launch iPad 2\n")

    def test_empty_launch_log_cannot_pass(self):
        self.build(1)
        self.smoke("iPhone", 1)
        pad = self.smoke("iPad", 1)
        (pad / "launch-iPad.txt").write_text("")
        self.assemble(1, success=False)

    def test_mismatched_result_marker_cannot_pass(self):
        self.build(1)
        self.smoke("iPhone", 1)
        pad = self.smoke("iPad", 1)
        (pad / "passed-iPad.txt").write_text("1\n2\n")
        self.assemble(1, success=False)

    def test_lone_flattened_artifact_retains_diagnostics(self):
        self.parts.mkdir(parents=True)
        (self.parts / "build.txt").write_text("Build failed\n")
        self.assemble(1, success=False)
        self.assertEqual((self.out / "build.txt").read_text(), "Build failed\n")

    def test_full_rebuild_uses_only_current_build(self):
        for attempt in (1, 2):
            self.build(attempt)
            self.smoke("iPhone", attempt, build=attempt)
            self.smoke("iPad", attempt, build=attempt)
        self.assemble(2, build=2)
        self.assertEqual((self.out / "attempts.txt").read_text(), "build=2\niPhone=2\niPad=2\n")
