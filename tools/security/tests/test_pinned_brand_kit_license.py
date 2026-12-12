"""Pinned MIT license proof tests for the Pick Your AI brand-check workflow."""

from __future__ import annotations

import base64
from contextlib import redirect_stderr, redirect_stdout
import importlib.util
import io
import json
import os
from pathlib import Path
import sys
import unittest
from unittest.mock import patch


SCRIPT = Path(__file__).resolve().parents[1] / "check_dependency_review.py"
SPEC = importlib.util.spec_from_file_location("brand_kit_dependency_review", SCRIPT)
assert SPEC is not None and SPEC.loader is not None
REVIEW = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = REVIEW
SPEC.loader.exec_module(REVIEW)

LICENSE_TEXT = (
    b"MIT License\n\n"
    b"Copyright (c) 2026 Pick Your AI\n\n"
    b"Permission is hereby granted, free of charge, to any person obtaining a copy\n"
    b"of this software and associated documentation files (the \"Software\"), to deal\n"
    b"in the Software without restriction, including without limitation the rights\n"
    b"to use, copy, modify, merge, publish, distribute, sublicense, and/or sell\n"
    b"copies of the Software, and to permit persons to whom the Software is\n"
    b"furnished to do so, subject to the following conditions:\n\n"
    b"The above copyright notice and this permission notice shall be included in all\n"
    b"copies or substantial portions of the Software.\n\n"
    b"THE SOFTWARE IS PROVIDED \"AS IS\", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR\n"
    b"IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,\n"
    b"FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE\n"
    b"AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER\n"
    b"LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,\n"
    b"OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE\n"
    b"SOFTWARE.\n"
)
TOKEN = "SYNTHETIC-READ-ONLY-TOKEN"


def brand_row(**overrides: object) -> dict[str, object]:
    row: dict[str, object] = {
        "change_type": "added",
        "manifest": ".github/workflows/brand-check.yml",
        "ecosystem": "actions",
        "name": REVIEW.BRAND_KIT_WORKFLOW,
        "version": REVIEW.BRAND_KIT_COMMIT,
        "package_url": (
            f"pkg:githubactions/{REVIEW.BRAND_KIT_WORKFLOW}@{REVIEW.BRAND_KIT_COMMIT}"
        ),
        "license": None,
        "source_repository_url": None,
        "scope": "runtime",
        "vulnerabilities": [],
    }
    row.update(overrides)
    return row


class _Response(io.BytesIO):
    status = 200


class _Transport:
    def __init__(self, body: bytes):
        self.body = body
        self.requests = []

    def open(self, request, *, timeout: float):
        self.requests.append((request, timeout))
        return _Response(self.body)


def _run(changes, invalid, *, outcome="success", policy="MIT, Apache-2.0", body=None):
    payload = body or json.dumps(
        {
            "type": "file",
            "path": "LICENSE",
            "sha": REVIEW.BRAND_KIT_LICENSE_BLOB,
            "size": len(LICENSE_TEXT),
            "encoding": "base64",
            "content": base64.encodebytes(LICENSE_TEXT).decode("ascii"),
        }
    ).encode()
    transport = _Transport(payload)
    env = {
        "DEPENDENCY_CHANGES": json.dumps(changes),
        "INVALID_LICENSE_CHANGES": json.dumps(invalid),
        "ALLOWED_DEPENDENCY_LICENSES": policy,
        "DEPENDENCY_REVIEW_TOKEN": TOKEN,
        "GITHUB_REPOSITORY": "Pick-Your-AI/pick-your-ai-apple",
        "GITHUB_EVENT_NAME": "pull_request",
        "DEPENDENCY_REVIEW_OUTCOME": outcome,
        "DEPENDENCY_SNAPSHOT_OUTCOME": "success",
    }
    out, err = io.StringIO(), io.StringIO()
    with patch.dict(os.environ, env, clear=True), patch.object(
        REVIEW, "build_opener", return_value=transport, create=True
    ):
        with redirect_stdout(out), redirect_stderr(err):
            status = REVIEW.main()
    return status, out.getvalue(), err.getvalue(), transport


class PinnedBrandKitLicenseTests(unittest.TestCase):
    def test_exact_pinned_brand_kit_workflow_license_recovers_cleanly(self):
        row = brand_row()
        invalid = {"unlicensed": [row], "unresolved": [], "forbidden": []}
        status, out, err, transport = _run([row], invalid, outcome="success")
        self.assertEqual(status, 0, err)
        report = json.loads(out)
        self.assertTrue(report["accepted"])
        self.assertEqual(report["pinned_license_resolutions"], 1)
        self.assertEqual(report["unlicensed_dependencies"], 0)
        self.assertEqual(len(transport.requests), 1)
        self.assertEqual(transport.requests[0][0].full_url, REVIEW.BRAND_KIT_LICENSE_URL)

    def test_unresolved_category_and_repo_url_also_accepted(self):
        row = brand_row(
            source_repository_url="https://github.com/Pick-Your-AI/pick-your-ai-brand-kit"
        )
        invalid = {"unlicensed": [], "unresolved": [row], "forbidden": []}
        status, out, err, _ = _run([row], invalid, outcome="success")
        self.assertEqual(status, 0, err)
        self.assertTrue(json.loads(out)["accepted"])

    def test_mutated_commit_manifest_or_license_fails_closed(self):
        bad_commit = brand_row(version="0" * 40, package_url="pkg:githubactions/other@0")
        status, _, _, _ = _run(
            [bad_commit], {"unlicensed": [bad_commit], "unresolved": [], "forbidden": []}
        )
        self.assertEqual(status, 1)

        row = brand_row()
        tampered = json.dumps(
            {
                "type": "file",
                "path": "LICENSE",
                "sha": "0" * 40,
                "size": len(LICENSE_TEXT),
                "encoding": "base64",
                "content": base64.encodebytes(LICENSE_TEXT).decode("ascii"),
            }
        ).encode()
        status, _, _, _ = _run(
            [row], {"unlicensed": [row], "unresolved": [], "forbidden": []}, body=tampered
        )
        self.assertEqual(status, 1)

    def test_upstream_failure_is_rejected_without_network_fetch(self):
        row = brand_row()
        invalid = {"unlicensed": [row], "unresolved": [], "forbidden": []}
        status, _, _, transport = _run([row], invalid, outcome="failure")
        self.assertEqual(status, 1)
        self.assertEqual(len(transport.requests), 0)

    def test_combined_pinned_action_and_brand_kit_gap_fails_closed(self):
        pinned_action_row = {
            "change_type": "added",
            "manifest": ".github/workflows/dependency-review.yml",
            "ecosystem": "actions",
            "name": "actions/dependency-review-action",
            "version": REVIEW.PINNED_ACTION_COMMIT,
            "package_url": (
                f"pkg:githubactions/actions/dependency-review-action@{REVIEW.PINNED_ACTION_COMMIT}"
            ),
            "license": None,
            "source_repository_url": None,
            "scope": "runtime",
            "vulnerabilities": [],
        }
        kit_row = brand_row()
        changes = [pinned_action_row, kit_row]
        invalid = {"unlicensed": [pinned_action_row, kit_row], "unresolved": [], "forbidden": []}
        with patch.object(REVIEW, "verify_pinned_license") as pinned_mock, patch.object(
            REVIEW, "verify_brand_kit_license"
        ) as brand_kit_mock:
            status, _, _, transport = _run(changes, invalid, outcome="success")
        self.assertEqual(status, 1)
        self.assertEqual(len(transport.requests), 0)
        pinned_mock.assert_not_called()
        brand_kit_mock.assert_not_called()


if __name__ == "__main__":
    unittest.main()
