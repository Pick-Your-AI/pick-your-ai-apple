"""Synthetic parser probes are never evidence that a native view was rendered."""
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import qualify_evidence_rendering as qualifier


class EvidenceRenderingReceiptTests(unittest.TestCase):
    def receipt(self, module="PlannerEvidenceUITests", methods=None, bare=False):
        methods = sorted(qualifier.REQUIRED) if methods is None else methods
        lines = ["Test Suite 'Selected tests' started at 2026-10-18"]
        for method in methods:
            cls, name = method.split(".")
            identity = f"{cls}.{name}" if bare else f"-[{module}.{cls} {name}]"
            lines += [f"Test Case '{identity}' started.", f"Test Case '{identity}' passed (0.010 seconds)."]
        lines += ["Test Suite 'Selected tests' passed at 2026-10-18",
                  f"\t Executed {len(methods)} tests, with 0 failures (0 unexpected) in 0.040 (0.040) seconds"]
        return "\n".join(lines) + "\n"

    def test_exact_native_ui_module_and_all_six_methods_are_required(self):
        qualifier.require_rendering_receipt(self.receipt())
        qualifier.require_rendering_receipt(self.receipt().replace("Selected tests", "All tests"))
        for text in [self.receipt(module="PlannerCoreTests"), self.receipt(module="PlannerUITests"),
                     self.receipt(module="OtherModule"), self.receipt(bare=True),
                     self.receipt(methods=sorted(qualifier.REQUIRED)[:-1]),
                     self.receipt().replace("EvidenceRenderingTests", "EvidenceRenderingTestsExtra"),
                     self.receipt().replace(sorted(qualifier.REQUIRED)[0].split(".")[1], "testOther")]:
            with self.assertRaises(ValueError):
                qualifier.require_rendering_receipt(text)

    def test_empty_skipped_duplicate_and_incomplete_output_cannot_qualify(self):
        complete = self.receipt()
        lines = complete.splitlines()
        for text in ["Build complete!", self.receipt(methods=[]), "Test run with 0 tests passed",
                     complete.replace("passed (0.010 seconds).", "skipped (0.010 seconds).", 1),
                     complete.replace(lines[1] + "\n", "", 1),
                     complete.replace(lines[1], lines[1] + "\n" + lines[1], 1),
                     complete.replace(lines[2], lines[2] + "\n" + lines[2], 1),
                     complete.replace("Executed 6 tests", "Executed 5 tests"),
                     complete.replace("with 0 failures", "with 1 failure"),
                     complete.replace("(0 unexpected)", "(1 unexpected)"),
                     "\n".join(lines[:-1]), complete + lines[2] + "\n",
                     complete + complete.replace("Selected tests", "All tests"),
                     "Test Suite 'All tests' started at SYNTHETIC\n" + complete]:
            with self.subTest(text=text), self.assertRaises(ValueError):
                qualifier.require_rendering_receipt(text)

    def test_previous_four_method_receipt_cannot_qualify_the_date_extension(self):
        previous = sorted(qualifier.REQUIRED - {
            "EvidenceRenderingTests.testCaptureDateLocaleChangesPreserveGregorianDayAndRetainedEvidence",
            "EvidenceRenderingTests.testClaimCopyLocaleRTLAndRecoveryPreserveVerbatimEvidenceAndRecheck",
        })
        self.assertEqual(len(previous), 4)
        with self.assertRaises(ValueError):
            qualifier.require_rendering_receipt(self.receipt(methods=previous))

    def test_previous_five_method_receipt_cannot_qualify_the_copy_extension(self):
        previous = sorted(qualifier.REQUIRED - {
            "EvidenceRenderingTests.testClaimCopyLocaleRTLAndRecoveryPreserveVerbatimEvidenceAndRecheck"
        })
        self.assertEqual(len(previous), 5)
        with self.assertRaises(ValueError):
            qualifier.require_rendering_receipt(self.receipt(methods=previous))

    def test_sharded_receipts_require_exact_partition_without_duplicates_or_gaps(self):
        methods = sorted(qualifier.REQUIRED)
        shard_a = self.receipt(methods=methods[:1])
        shard_b = self.receipt(methods=methods[1:])
        qualifier.require_sharded_rendering_receipts([shard_a, shard_b])
        for bad in [
            [],
            [shard_a],
            [shard_a, shard_a, shard_b],
            [shard_a, self.receipt(methods=methods[2:])],
        ]:
            with self.assertRaises(ValueError):
                qualifier.require_sharded_rendering_receipts(bad)


if __name__ == "__main__":
    unittest.main()
