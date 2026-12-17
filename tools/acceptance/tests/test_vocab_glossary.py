"""Offline checks for GLOSSARY.md upper-ontology IDs, local citations, and label splits."""

from __future__ import annotations

import re
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[3]
GLOSSARY_PATH = REPO_ROOT / "GLOSSARY.md"
CATALOG_ITEM_PATH = REPO_ROOT / "Packages/PlannerTransfer/Sources/PlannerTransfer/CatalogItem.swift"

CANONICAL_UPPER_IDS = frozenset(
    {
        "upper.Agent",
        "upper.Role",
        "upper.Artifact",
        "upper.Offering",
        "upper.Configuration",
        "upper.Rule",
        "upper.Claim",
        "upper.Evidence",
        "upper.Measurement",
        "upper.Activity",
        "upper.Status",
        "upper.Document",
        "upper.Classification",
        "upper.Identifier",
        "upper.Scope",
        "upper.WorkItem",
    }
)

UPPER_TOKEN_RE = re.compile(r"`(upper\.[A-Za-z0-9_]+)`")
LINK_RE = re.compile(r"\[[^\]]+\]\(([^)#]+)(?:#L(\d+))?\)")
REQUIRED_AMBIGUOUS_LABELS = ("model", "source", "evidence", "build", "unknown", "context", "memory")


class VocabGlossaryTests(unittest.TestCase):
    """Verify GLOSSARY.md upper IDs, local file/line citations, and CatalogKind count."""

    def test_upper_ids_are_canonical(self) -> None:
        self.assertTrue(GLOSSARY_PATH.is_file(), "GLOSSARY.md must exist at repository root")
        text = GLOSSARY_PATH.read_text(encoding="utf-8")
        used = set(UPPER_TOKEN_RE.findall(text))
        self.assertTrue(used, "GLOSSARY.md must attach terms to canonical upper.* IDs")
        unknown = used - CANONICAL_UPPER_IDS
        self.assertEqual(unknown, set(), f"Non-canonical upper IDs in GLOSSARY.md: {sorted(unknown)}")

    def test_local_links_and_line_anchors_resolve(self) -> None:
        text = GLOSSARY_PATH.read_text(encoding="utf-8")
        line_counts: dict[Path, int] = {}
        for target, line_str in LINK_RE.findall(text):
            if target.startswith(("http://", "https://")):
                continue
            resolved = REPO_ROOT / target
            self.assertTrue(resolved.is_file(), f"Missing GLOSSARY.md citation target: {target}")
            if line_str:
                if resolved not in line_counts:
                    line_counts[resolved] = len(resolved.read_text(encoding="utf-8").splitlines())
                line_num = int(line_str)
                self.assertLessEqual(
                    line_num,
                    line_counts[resolved],
                    f"Line anchor #L{line_num} exceeds {target} length ({line_counts[resolved]})",
                )

    def test_catalog_kind_count_matches_swift_enum(self) -> None:
        swift_text = CATALOG_ITEM_PATH.read_text(encoding="utf-8")
        cases = [line for line in swift_text.splitlines() if line.strip().startswith("case ")]
        self.assertEqual(len(cases), 29, "CatalogKind must have 29 frozen-v1 cases")
        glossary_text = GLOSSARY_PATH.read_text(encoding="utf-8")
        self.assertIn("29", glossary_text)

    def test_ambiguous_labels_section_covers_required_splits(self) -> None:
        text = GLOSSARY_PATH.read_text(encoding="utf-8")
        self.assertIn("## Ambiguous labels split into distinct concepts", text)
        for label in REQUIRED_AMBIGUOUS_LABELS:
            self.assertIn(f"`{label}`", text)

    def test_core_term_swift_line_anchors_contain_declared_label(self) -> None:
        text = GLOSSARY_PATH.read_text(encoding="utf-8")
        core_section = text.split("## Core domain terms", 1)[1].split("## ", 1)[0]
        checked = 0
        for line in core_section.splitlines():
            if not line.startswith("| `term."):
                continue
            cells = [cell.strip() for cell in line.strip("|").split("|")]
            label = cells[1].strip("`")
            if not label or not label[0].isupper():
                continue
            for target, line_str in LINK_RE.findall(cells[4]):
                if not target.endswith(".swift") or not line_str:
                    continue
                target_lines = (REPO_ROOT / target).read_text(encoding="utf-8").splitlines()
                anchored_line = target_lines[int(line_str) - 1]
                self.assertIn(
                    label,
                    anchored_line,
                    f"{target}#L{line_str} must declare `{label}` (got: {anchored_line.strip()})",
                )
                checked += 1
        self.assertGreater(checked, 15)

        source_row = next(
            row for row in text.splitlines() if row.startswith("| `source` |")
        )
        self.assertIn("CatalogItem.swift#L16", source_row)
        self.assertIn("dataSource", CATALOG_ITEM_PATH.read_text(encoding="utf-8").splitlines()[15])


if __name__ == "__main__":
    unittest.main()
