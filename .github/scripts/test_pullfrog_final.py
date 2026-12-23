"""Regression tests for pullfrog_final check ownership and review-focus wiring."""

import hashlib
import importlib
import json
import os
from pathlib import Path
import re
import sys
import tempfile
import unittest
from unittest import mock


SCRIPTS_DIR = Path(__file__).resolve().parent
WORKFLOW_PATH = SCRIPTS_DIR.parent / "workflows" / "pullfrog-final.yml"
REPO_SLUG = "Pick-Your-AI/pick-your-ai-apple"
RUN_ID = "987654321"
ATTEMPT = "1"
HEAD_SHA = "a" * 40
BASE_SHA = "b" * 40
CHECK_ID = 424242


def load_pullfrog_final():
    """Import pullfrog_final with deterministic workflow environment variables."""
    env = {
        "REPO": REPO_SLUG,
        "GITHUB_RUN_ID": RUN_ID,
        "GITHUB_RUN_ATTEMPT": ATTEMPT,
    }
    scripts_str = str(SCRIPTS_DIR)
    added = scripts_str not in sys.path
    if added:
        sys.path.insert(0, scripts_str)
    try:
        with mock.patch.dict(os.environ, env, clear=False):
            if "pullfrog_final" in sys.modules:
                return importlib.reload(sys.modules["pullfrog_final"])
            return importlib.import_module("pullfrog_final")
    finally:
        if added and scripts_str in sys.path:
            sys.path.remove(scripts_str)


class PullfrogFinalTests(unittest.TestCase):
    def setUp(self):
        self.pf = load_pullfrog_final()
        self.context_data = {
            "repository": REPO_SLUG,
            "pr": 546,
            "base_ref": "main",
            "base_sha": BASE_SHA,
            "head_sha": HEAD_SHA,
            "repository_review_focus": "Verify Apple CI scope and review-focus wiring.",
            "file_inventory": [],
        }

    def test_canonical_check_url_and_producer_run(self):
        record = {"id": CHECK_ID}
        canonical = f"https://github.com/{REPO_SLUG}/runs/{CHECK_ID}"
        self.assertEqual(self.pf.canonical_check_url(record), canonical)

        direct_url = f"https://github.com/{REPO_SLUG}/actions/runs/{RUN_ID}"
        self.assertEqual(
            self.pf.producer_run({"id": CHECK_ID, "details_url": direct_url, "output": {}}),
            RUN_ID,
        )
        self.assertEqual(
            self.pf.producer_run(
                {"id": CHECK_ID, "details_url": direct_url, "output": {"text": f"Workflow run: {direct_url}"}}
            ),
            RUN_ID,
        )
        self.assertIsNone(
            self.pf.producer_run(
                {
                    "id": CHECK_ID,
                    "details_url": direct_url,
                    "output": {"text": f"Workflow run: https://github.com/{REPO_SLUG}/actions/runs/111111"},
                }
            )
        )
        self.assertEqual(
            self.pf.producer_run(
                {"id": CHECK_ID, "details_url": canonical, "output": {"text": f"Workflow run: {direct_url}"}}
            ),
            RUN_ID,
        )
        self.assertIsNone(
            self.pf.producer_run({"id": CHECK_ID, "details_url": canonical, "output": {"text": ""}})
        )

    def _finish_check_payload(self, details_url, text=None):
        candidate = {"pr": 546, "base_sha": BASE_SHA, "head_sha": HEAD_SHA}
        if text is None:
            text = f"Workflow run: {self.pf.RUN_URL}"
        return {
            "id": CHECK_ID,
            "app": {"id": self.pf.ACTIONS_APP_ID},
            "name": self.pf.CHECK_NAME,
            "head_sha": HEAD_SHA,
            "external_id": self.pf.check_key(candidate),
            "details_url": details_url,
            "output": {"text": text},
        }

    def _run_finish(self, check_payload, focus_env_value, logged_focus_value=None, register_logged=True):
        patches = []

        def fake_request(method, path, body=None):
            if method == "GET" and path == f"check-runs/{CHECK_ID}":
                return check_payload
            if method == "GET" and path == f"actions/runs/{RUN_ID}/jobs?per_page=100":
                return {"jobs": [{"id": 777, "name": "Register final review", "conclusion": "success"}]}
            if method == "PATCH" and path == f"check-runs/{CHECK_ID}":
                patches.append(body)
                return {"id": CHECK_ID}
            raise AssertionError(f"Unexpected request: {method} {path}")

        logged_focus = self.context_data["repository_review_focus"] if logged_focus_value is None else logged_focus_value
        ext = self.pf.check_key({"pr": 546, "base_sha": BASE_SHA, "head_sha": HEAD_SHA})
        focus_hash = hashlib.sha256(logged_focus.encode("utf-8")).hexdigest()
        if register_logged:
            log_bytes = (
                f"2026-12-22T00:00:01Z Repository review focus ID: {focus_hash}\n"
                f"2026-12-22T00:00:02Z Final candidate evidence: {CHECK_ID} {ext}\n"
            ).encode("utf-8")
        else:
            log_bytes = b"2026-12-22T00:00:01Z Unrelated log line\n"

        env = {
            "CHECK_ID": str(CHECK_ID),
            "EXPECTED_HEAD": HEAD_SHA,
            "EXPECTED_BASE": BASE_SHA,
            "PR": "546",
            "PULLFROG_REVIEW_FOCUS": focus_env_value,
        }
        with (
            mock.patch.dict(os.environ, env, clear=False),
            mock.patch.object(self.pf, "request", side_effect=fake_request),
            mock.patch.object(self.pf, "load_packet", return_value=self.context_data),
            mock.patch.object(self.pf, "render", return_value=("success", "Final review passed", "All good")),
            mock.patch.object(self.pf, "verify_current"),
            mock.patch("subprocess.run", return_value=mock.Mock(returncode=0, stdout=log_bytes)),
        ):
            self.pf.finish()
        return patches

    def test_finish_direct_run_url_and_foreign_rejection(self):
        patches = self._run_finish(self._finish_check_payload(self.pf.RUN_URL), focus_env_value="")
        self.assertEqual(len(patches), 1)
        self.assertEqual(patches[0]["conclusion"], "success")

        foreign_url = f"https://github.com/{REPO_SLUG}/actions/runs/111111"
        with self.assertRaisesRegex(ValueError, "Check belongs to another workflow run"):
            self._run_finish(
                self._finish_check_payload(foreign_url, text=f"Workflow run: {foreign_url}"),
                focus_env_value="",
            )

    def test_finish_canonical_url_requires_log_attestation_even_with_output_text(self):
        canonical = self.pf.canonical_check_url({"id": CHECK_ID})
        focus = self.context_data["repository_review_focus"]

        # Valid matching log attestation + matching focus succeeds for both populated and empty output.text.
        patches = self._run_finish(self._finish_check_payload(canonical), focus_env_value=focus, logged_focus_value=focus)
        self.assertEqual(patches[0]["conclusion"], "success")
        patches_empty = self._run_finish(
            self._finish_check_payload(canonical, text=""), focus_env_value=focus, logged_focus_value=focus
        )
        self.assertEqual(patches_empty[0]["conclusion"], "success")

        # Forged output.text matching RUN_URL without trusted Register final review log entry must fail closed!
        with self.assertRaisesRegex(ValueError, "Unverified check registration"):
            self._run_finish(
                self._finish_check_payload(canonical, text=f"Workflow run: {self.pf.RUN_URL}"),
                focus_env_value=focus,
                register_logged=False,
            )

        # Missing/empty or mismatched PULLFROG_REVIEW_FOCUS in publish env must fail closed.
        with self.assertRaisesRegex(ValueError, "Unverified check registration"):
            self._run_finish(self._finish_check_payload(canonical), focus_env_value="", logged_focus_value=focus)
        with self.assertRaisesRegex(ValueError, "Unverified check registration"):
            self._run_finish(
                self._finish_check_payload(canonical), focus_env_value="Different focus", logged_focus_value=focus
            )

        # Foreign run locator in output.text on canonical details_url must fail closed even before log verification.
        foreign_url = f"https://github.com/{REPO_SLUG}/actions/runs/111111"
        with self.assertRaisesRegex(ValueError, "Check belongs to another workflow run"):
            self._run_finish(
                self._finish_check_payload(canonical, text=f"Workflow run: {foreign_url}"),
                focus_env_value=focus,
                logged_focus_value=focus,
            )

    def test_workflow_passes_review_focus_to_candidate_and_publish(self):
        workflow_text = WORKFLOW_PATH.read_text(encoding="utf-8")
        candidate_match = re.search(
            r"^  candidate:\n([\s\S]*?)^  astra:\n", workflow_text, flags=re.MULTILINE
        )
        publish_match = re.search(
            r"^  publish:\n([\s\S]*)\Z", workflow_text, flags=re.MULTILINE
        )
        self.assertIsNotNone(candidate_match)
        self.assertIsNotNone(publish_match)
        expected_env = "PULLFROG_REVIEW_FOCUS: ${{ vars.PULLFROG_REVIEW_FOCUS }}"
        self.assertIn(expected_env, candidate_match.group(1))
        self.assertIn(expected_env, publish_match.group(1))


if __name__ == "__main__":
    unittest.main()
