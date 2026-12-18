#!/usr/bin/env python3
"""Require all six real native evidence-rendering XCTest methods to pass."""
import argparse
from pathlib import Path
import re

import swift_mutations


REQUIRED = {
    "EvidenceRenderingTests.testSharedEvidenceVectorsRenderReportedOutcomesSeverityAndEveryPresenceState",
    "EvidenceRenderingTests.testReportedPassAndReadyRemainSeparateFromMissingEvidenceOnCompactAndWideViews",
    "EvidenceRenderingTests.testClaimGradesRequireTheirExistingInspectionAndIndependentSupportInputs",
    "EvidenceRenderingTests.testCorrectionAndFreshnessNoticesPreserveRetainedIdentityAndRequireARecheck",
    "EvidenceRenderingTests.testCaptureDateLocaleChangesPreserveGregorianDayAndRetainedEvidence",
    "EvidenceRenderingTests.testClaimCopyLocaleRTLAndRecoveryPreserveVerbatimEvidenceAndRecheck",
}


def require_rendering_receipt(output):
    roots = re.findall(r"^Test Suite '(All tests|Selected tests)' started at .+$", output, flags=re.MULTILINE)
    if len(roots) != 1:
        raise ValueError("Exactly one complete native rendering XCTest session is required")
    result = swift_mutations.suite_results(output, roots[0], "passed", module="PlannerEvidenceUITests", require_module=True)
    if result is None:
        raise ValueError("Missing complete, uniquely qualified native rendering XCTest execution")
    cases, failures, unexpected, _ = result
    if cases != {name: "passed" for name in REQUIRED} or failures != 0 or unexpected != 0:
        raise ValueError("The six exact native rendering tests did not all pass without failures or skips")


def require_sharded_rendering_receipts(outputs):
    """Require complete, non-overlapping shard receipts covering all six methods."""
    if not outputs:
        raise ValueError("At least one native rendering XCTest log is required")
    seen = set()
    for output in outputs:
        roots = re.findall(r"^Test Suite '(All tests|Selected tests)' started at .+$", output, flags=re.MULTILINE)
        if len(roots) != 1:
            raise ValueError("Exactly one complete native rendering XCTest session is required per shard")
        result = swift_mutations.suite_results(output, roots[0], "passed", module="PlannerEvidenceUITests", require_module=True)
        if result is None:
            raise ValueError("Missing complete, uniquely qualified native rendering XCTest execution")
        cases, failures, unexpected, _ = result
        if not cases or failures != 0 or unexpected != 0:
            raise ValueError("A native rendering shard did not pass all executed tests without failures or skips")
        for name, outcome in cases.items():
            if outcome != "passed" or name not in REQUIRED:
                raise ValueError(f"Unexpected or non-passing native rendering test case: {name}")
            if name in seen:
                raise ValueError(f"Duplicate native rendering test case across shards: {name}")
            seen.add(name)
    if seen != REQUIRED:
        missing = sorted(REQUIRED - seen)
        raise ValueError(f"Missing native rendering test cases across shards: {', '.join(missing)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs", nargs="+", type=Path)
    args = parser.parse_args()
    if len(args.logs) == 1:
        require_rendering_receipt(args.logs[0].read_text())
    else:
        require_sharded_rendering_receipts([log.read_text() for log in args.logs])
    print(f"PASS {len(REQUIRED)} actual native evidence-rendering methods; {', '.join(log.name for log in args.logs)}")


if __name__ == "__main__":
    main()
