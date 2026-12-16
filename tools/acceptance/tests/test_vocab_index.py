"""Offline verification that INDEX.md resolves to existing files and covers core surfaces."""

from __future__ import annotations

import re
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[3]
INDEX_PATH = REPO_ROOT / "INDEX.md"

LINK_RE = re.compile(r"\[[^\]]+\]\(([^)#]+)(?:#[^)]+)?\)")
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
            resolved = REPO_ROOT / target
            self.assertTrue(
                resolved.exists(),
                f"Local link target in INDEX.md does not exist: {target}",
            )

        for required in REQUIRED_INDEXED_PATHS:
            self.assertIn(required, local_targets, f"INDEX.md must index {required}")


if __name__ == "__main__":
    unittest.main()
