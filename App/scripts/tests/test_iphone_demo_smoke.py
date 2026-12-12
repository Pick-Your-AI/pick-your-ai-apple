"""Portable guard for docs/validation/iphone-demo-smoke.md.

Reads checked-in files only. It proves that the runbook's on-screen anchors and
signing statements match source; it does not build, launch or test the app.
"""

from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[3]
RUNBOOK = ROOT / "docs/validation/iphone-demo-smoke.md"
PROJECT = ROOT / "App/Planner.xcodeproj/project.pbxproj"
SWIFT_SOURCES = [
    ROOT / "App/PlannerApp.swift",
    ROOT / "Packages/PlannerUI/Sources/PlannerUI/DraftLibraryView.swift",
    ROOT / "Packages/PlannerUI/Sources/PlannerUI/DraftLibraryModel.swift",
]
ANCHOR_HEADING = "## Smoke steps and on-screen anchors"


def runbook_anchors(text):
    """Return the backticked expected anchor from each numbered step row."""
    section = text.split(ANCHOR_HEADING, 1)[1].split("\n## ", 1)[0]
    anchors = []
    for line in section.splitlines():
        cells = [cell.strip() for cell in line.strip().strip("|").split("|")]
        if len(cells) == 3 and cells[0].isdigit():
            match = re.fullmatch(r"`([^`]+)`", cells[2])
            if match is None:
                raise AssertionError(f"step {cells[0]} anchor is not one backticked literal")
            anchors.append((int(cells[0]), match.group(1)))
    return anchors


def app_build_settings(project_text):
    """Return the app target's build-settings blocks (those with a bundle ID)."""
    blocks = re.findall(r"buildSettings = \{(.*?)\};", project_text)
    return [block for block in blocks if "PRODUCT_BUNDLE_IDENTIFIER" in block]


class IPhoneDemoSmokeRunbookTests(unittest.TestCase):
    def setUp(self):
        self.runbook = RUNBOOK.read_text(encoding="utf-8")
        self.swift = "\n".join(path.read_text(encoding="utf-8") for path in SWIFT_SOURCES)

    def test_steps_are_contiguous_and_anchors_exist_in_swift_source(self):
        anchors = runbook_anchors(self.runbook)
        self.assertEqual([step for step, _ in anchors], list(range(1, len(anchors) + 1)))
        self.assertGreaterEqual(len(anchors), 5)
        for step, anchor in anchors:
            with self.subTest(step=step):
                # Each anchor must start a Swift string literal; an interpolated
                # literal such as "Restored from local revision \(n)" matches its prefix.
                self.assertIn('"' + anchor, self.swift)

    def test_app_configurations_keep_signing_disabled_for_reserved_identity(self):
        settings = app_build_settings(PROJECT.read_text(encoding="utf-8"))
        self.assertEqual(len(settings), 2, "expected Debug and Release app configurations")
        for block in settings:
            self.assertIn("CODE_SIGNING_ALLOWED = NO;", block)
            self.assertIn('PRODUCT_BUNDLE_IDENTIFIER = "invalid.pickyourai.localpreview";', block)
            self.assertNotIn("DEVELOPMENT_TEAM", block)
            self.assertIn('INFOPLIST_KEY_CFBundleDisplayName = "Pick Your AI Local";', block)
        self.assertIn("`invalid.pickyourai.localpreview`", self.runbook)
        self.assertIn("`CODE_SIGNING_ALLOWED = NO`", self.runbook)

    def test_runbook_keeps_tiers_separate_and_physical_device_unclaimed(self):
        for tier in ("1. Linux host", "2. macOS simulator", "3. Physical iPhone", "4. TestFlight / App Store"):
            self.assertIn(f"| {tier} |", self.runbook)
        self.assertIn("| 3. Physical iPhone | Not available |", self.runbook)
        self.assertIn("| 4. TestFlight / App Store | Not authorized |", self.runbook)

    def test_parser_rejects_unquoted_anchor(self):
        bad = f"{ANCHOR_HEADING}\n\n| Step | Action | Expected anchor |\n| --- | --- | --- |\n| 1 | Launch | Your drafts |\n"
        with self.assertRaises(AssertionError):
            runbook_anchors(bad)


if __name__ == "__main__":
    unittest.main()
