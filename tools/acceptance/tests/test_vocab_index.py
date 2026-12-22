"""Offline verification that INDEX.md resolves to existing files and covers core surfaces."""

from __future__ import annotations

import re
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[3]
INDEX_PATH = REPO_ROOT / "INDEX.md"

LINK_RE = re.compile(r"\[[^\]]+\]\(([^)#]+)(?:#[^)]+)?\)")
SWIFT_ROW_RE = re.compile(r"^\|\s*\[[^\]]+\]\(([^)#]+\.swift)\)\s*\|\s*(.+?)\s*\|$", re.MULTILINE)
BACKTICK_TYPE_RE = re.compile(r"`([A-Z][A-Za-z0-9]+)`")
REQUIRED_INDEXED_PATHS = (
    "docs/REPOSITORY_SCOPE.md",
    "tools/conformance/contract-lock.json",
    "Packages/PlannerCore/Sources/PlannerCore/Pricebook.swift",
    "Packages/PlannerTransfer/Sources/PlannerTransfer/CatalogItem.swift",
    "Packages/PlannerCore/Sources/PlannerCore/EvaluationReport.swift",
    "Packages/PlannerCore/Sources/PlannerCore/EvidencePresentation.swift",
    "Packages/PlannerCore/Sources/PlannerCore/SourceUsePolicy.swift",
    "Packages/PlannerData/Sources/PlannerData/PendingBuildWriteStore.swift",
)


class VocabIndexTests(unittest.TestCase):
    """Verify INDEX.md exists, indexes key surfaces, and has zero broken local links."""

    def test_index_links_resolve_and_cover_authoritative_surfaces(self) -> None:
        self.assertTrue(INDEX_PATH.is_file(), "INDEX.md must exist at repository root")
        content = INDEX_PATH.read_text(encoding="utf-8")

        local_targets: set[str] = set()
        for target in LINK_RE.findall(content):
            if target.startswith(("http://", "https://")):
                continue
            local_targets.add(target)
            resolved = (REPO_ROOT / target).resolve()
            self.assertTrue(
                resolved.is_relative_to(REPO_ROOT) and resolved.exists(),
                f"Local link target in INDEX.md is missing or escapes repo root: {target}",
            )

        for required in REQUIRED_INDEXED_PATHS:
            self.assertIn(required, local_targets, f"INDEX.md must index {required}")

    def test_swift_row_identifiers_exist_in_linked_files(self) -> None:
        content = INDEX_PATH.read_text(encoding="utf-8")
        swift_rows = SWIFT_ROW_RE.findall(content)
        self.assertGreater(len(swift_rows), 0, "Expected Swift rows in INDEX.md")

        for rel_path, description in swift_rows:
            swift_text = (REPO_ROOT / rel_path).read_text(encoding="utf-8")
            for ident in BACKTICK_TYPE_RE.findall(description):
                decl_re = re.compile(rf"\b(?:struct|enum|actor|class|protocol)\s+{re.escape(ident)}\b")
                self.assertRegex(
                    swift_text,
                    decl_re,
                    f"INDEX.md row for {rel_path} names `{ident}` without matching declaration",
                )


if __name__ == "__main__":
    unittest.main()
