import importlib
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parents[3] / ".github" / "scripts"
sys.path.insert(0, str(SCRIPTS))
routine = importlib.import_module("pullfrog_routine")
review_context = importlib.import_module("pullfrog_context")
with patch.dict(os.environ, {"REPO": "example/repo", "GITHUB_RUN_ID": "1", "GITHUB_RUN_ATTEMPT": "1"}):
    final = importlib.import_module("pullfrog_final")


class EvidenceTests(unittest.TestCase):
    def render_diff(self, diff):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            review = root / "review"
            review.mkdir()
            context = review / "context.json"
            context.write_text("{}")
            (root / ".git").mkdir()
            stage = root / "stage"
            old_cwd = os.getcwd()
            try:
                os.chdir(root)
                with patch.object(final, "CONTEXT", context), patch.object(final, "stage_directory", return_value=stage):
                    final.stage_evidence({"diff": diff, "evidence_files": []}, expected_model="test")
            finally:
                os.chdir(old_cwd)
            return ([p.read_text() for p in sorted(stage.glob("page-*.txt"))],
                    (stage / "index.txt").read_text())

    def test_diff_distinguishes_separator_from_literal_escape(self):
        diff = "@@ -1 +1 @@\n-old\u2028text\n[L1] +old\\u2028text\n"
        pages, index = self.render_diff(diff)
        rendered = "".join(pages)
        self.assertIn("-old\\u2028text\n", rendered)
        self.assertIn("[L1] +old\\\\u2028text\n", rendered)
        self.assertIn("literal backslashes are doubled", index)

    def test_wrapped_line_marks_continuation_and_keeps_source_number(self):
        first = "[L12] +" + "x" * (900 - len("[L12] +"))
        pages, index = self.render_diff(first + "[L30] is source text\n[L30] +other change\n")
        rendered = "".join(pages)
        self.assertIn(first + "\n[continued] [L30] is source text\n", rendered)
        self.assertIn("[L30] +other change\n", rendered)
        self.assertIn("even across pages", index)
        self.assertIn("number at the beginning of its first piece", routine.LEAD_POLICY)

    def test_finding_policy_cites_added_lines_and_uses_context_to_explain_impact(self):
        replacement = "@@ -6,2 +6,2 @@\n-    if item is not None:\n+    if True:\n         item.save()\n"
        deletion = "@@ -6,2 +6 @@\n-    validate(item)\n     item.save()\n"
        head = "a" * 40
        context = {"head_sha": head, "file_inventory": [
            {"path": "app.py", "status": "M", "changed_lines": review_context.changed_line_ranges(replacement)},
            {"path": "other.py", "status": "M", "changed_lines": review_context.changed_line_ranges(deletion)},
        ]}
        self.assertIn("[L6] +    if True:\n[L7]          item.save()", routine.numbered(replacement))
        self.assertIn("[L6]      item.save()", routine.numbered(deletion))
        added = {"path": "app.py", "line": 6}
        file_level = {"path": "other.py", "line": 0}
        self.assertEqual(routine.anchored_findings([added, file_level], context),
                         [added, file_level | {"source_sha": head}])
        for path, line in (("app.py", 7), ("app.py", 0), ("other.py", 6)):
            with self.subTest(path=path, line=line), self.assertRaises(ValueError):
                routine.anchored_findings([{"path": path, "line": line}], context)
        self.assertIn("Cite an added line within file_inventory.changed_lines for that path", routine.LEAD_POLICY)
        self.assertIn("Use unchanged context line numbers only to explain the impact", routine.LEAD_POLICY)
        self.assertIn("If the file has no added-line ranges, use line 0", routine.LEAD_POLICY)
        self.assertNotIn("Report that number", routine.LEAD_POLICY)

    def test_prepare_numbers_source_sections_but_not_svg_tokens(self):
        svg = ('diff --git a/diagram.svg b/diagram.svg\n'
               '--- a/diagram.svg\n+++ b/diagram.svg\n@@ -200 +200 @@\n-old\n+new\n')
        source = ('diff --git a/app.py b/app.py\n'
                  '--- a/app.py\n+++ b/app.py\n@@ -1 +1 @@\n-old\n+new\n')
        for role in ("lead", "behavior"):
            for split in (False, True):
                with self.subTest(role=role, split=split), tempfile.TemporaryDirectory() as td:
                    root = Path(td)
                    context = root / "context.json"
                    packet = {"repository": "example/repo", "pr": 1, "head_sha": "a" * 40,
                              "base_sha": "b" * 40, "diff_base": "b" * 40, "title": "title",
                              "body": "", "issues": [], "evidence_limits": [], "related_sources": [],
                              "files": ["diagram.svg", "app.py"], "diff": svg + source,
                              "diff_parts": [], "evidence_files": [], "file_inventory": [
                                  {"path": "diagram.svg", "changed_lines": [[1, 1]],
                                   "representation": "Lossless SVG token diff: token fragments"},
                                  {"path": "app.py", "changed_lines": [[1, 1]]}]}
                    if split:
                        packet.update(diff="sharded", diff_parts=["evidence-0001.txt"],
                                      evidence_files=["evidence-0001.txt"])
                        (root / "evidence-0001.txt").write_text(json.dumps(svg + source) + "\n")
                    context.write_text(json.dumps(packet))
                    env = {"REVIEW_LANE": role, "REVIEW_MODEL": routine.ROLES[role][0]}
                    with patch.object(routine, "CONTEXT", context), patch.object(final, "load_packet", return_value=packet), \
                         patch.object(routine.subprocess, "run"), patch.object(final, "stage_evidence") as stage, \
                         patch.dict(os.environ, env, clear=True):
                        routine.prepare()
                    diff = stage.call_args.args[0]["diff"]
                    self.assertIn("@@ -200 +200 @@\n-old\n+new\n", diff)
                    self.assertIn("[L1] +new", diff)
                    self.assertNotIn("[L200]", diff)
                    self.assertIn("file_inventory.changed_lines", (root / "task.txt").read_text())

    def test_stage_preserves_git_line_with_embedded_separators(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            review = root / "review"
            review.mkdir()
            context = review / "context.json"
            context.write_text("{}")
            (root / ".git").mkdir()
            stage = root / "stage"
            separators = "\r\v\f\x1c\x1d\x1e\x85\u2028\u2029"
            diff = "@@ -0,0 +1 @@\n[L1] +before" + separators + "after\n"
            old_cwd = os.getcwd()
            try:
                os.chdir(root)
                with patch.object(final, "CONTEXT", context), patch.object(final, "stage_directory", return_value=stage):
                    final.stage_evidence({"diff": diff, "evidence_files": []}, expected_model="test")
            finally:
                os.chdir(old_cwd)
            pages = "".join(p.read_text() for p in sorted(stage.glob("page-*.txt")))
            escaped = "".join(f"\\u{ord(ch):04x}" for ch in separators)
            self.assertIn("[L1] +before" + escaped + "after\n", pages)
            self.assertFalse(any(ch in pages for ch in separators))


if __name__ == "__main__":
    unittest.main()
