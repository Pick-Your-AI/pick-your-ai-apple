# Apple evaluator parity and offline boundary report

Related work package: [Apple #70](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/70),
Apple/iOS 09.01, “Integrate the governed evaluator”. This is the named output of
#70: the record of the Swift adapter boundary, the golden-vector comparison, the
offline limits, the changed interfaces and what remains unverified.

## What changed

The Apple client already decoded a frozen-v1 evaluation report
(`EvaluationReport.decode`) and admitted it through the request-generation and
identity gate (`AnalysisStore<EvaluationReport>.receive(_:for:)`). Nothing tied
those steps to an evaluator, and nothing said what the app shows when the
evaluator cannot be reached or when a report contradicts itself.

`Packages/PlannerCore/Sources/PlannerCore/GovernedEvaluator.swift` adds:

| Interface | Behavior |
| --- | --- |
| `GovernedEvaluationTransport` | The Swift/backend adapter boundary. One call sends the selected governed input identity (build, revision, catalog snapshot, ruleset ID and version, dependency graph ID and revision) to the canonical evaluator and returns its unmodified response bytes. The transport owns network, authority and retries. |
| `GovernedEvaluationTransportError` | `offline` and `serviceUnavailable`, kept distinct from any other failure. |
| `GovernedEvaluator.evaluate(_:in:)` / `complete(_:in:)` | Begins (or completes) an `AnalysisStore` attempt, decodes through `EvaluationReport.decode`, refuses a report for other governed inputs, and lets only the existing store gate make a report current. |
| `GovernedVerdict` | `reported(result:readiness:)`, `held(_:reportedResult:readiness:)` or `unavailable(_:)`. `isPass` is true only for a reported `valid` result. |
| `GovernedUnavailableReason` | `offline`, `service_unavailable`, `transport_failed`, `rejected_report`, `identity_mismatch`, `superseded`, `cancelled`. |
| `GovernedHoldReason` | `summary_disagrees_with_findings`. |
| `GovernedFindingTally` | Counts of reported findings by outcome and severity, exactly as reported. |
| `GovernedEvaluation` | The requested identity, the verdict and the preserved report. `describes(_:)` is true only for an admitted report for exactly those inputs. |

No existing public interface changed. `EvaluationReport`, `AnalysisStore`,
`AnalysisIdentity` and the frozen-v1 contract are untouched.

### Rules the adapter follows

1. **No local evaluator.** The device never computes a compatibility result. With
   no connection the verdict is `unavailable(offline)`, never a guess and never pass.
2. **The report is the evaluator's.** Outcomes, severities, result and readiness are
   preserved. The adapter adds no rule and changes no finding.
3. **Pass is narrow.** Only `reported(result: valid, …)` is pass. Deployment
   readiness stays separate: `valid` with `needs_review` passes compatibility and is
   still not ready to deploy.
4. **Self-contradicting reports are held.** If the summary counts differ from the
   outcomes of the report's own findings, the report is still admitted and shown,
   but its result is not the verdict (`held(summary_disagrees_with_findings, …)`).
   The client does not decide which part is right; that is the evaluator owner's
   call through [#34](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/34).
5. **Only the current request can publish.** Starting a new attempt (an edit or a
   retry) stops the earlier result being current. A late response, a late failure
   or a duplicate completion for a replaced request is `superseded` and changes
   nothing.
6. **Failures are visible in the store.** Transport, decode and identity failures end
   the attempt as `failed` (cancellation as `cancelled`), so no earlier pass for the
   same inputs survives as current.

## Golden-vector comparison

| Input | Exact identity |
| --- | --- |
| Canonical vectors | `Packages/PlannerCore/Tests/PlannerCoreTests/Fixtures/evaluation-vectors.json`, SHA-256 `aa7b7cdffdff0e7d810ffb68c271bfdc5258574ed3ce8e8fec9c357b68fcd137`, unchanged by this work |
| Vector lock | contract `1.0.0`, research revision `7acbefbf4e4e700231e88be272bc89e3a73dde15`, import manifest `ef6d5801eec10f3169e2bf84653e7026b33088e305a987991ec52faadcd7f554`, bundle `apple-contract-preparation-1` |
| Expectations | `Packages/PlannerCore/Tests/PlannerCoreTests/Fixtures/governed-evaluator-golden.json`, derived by `tools/conformance/governed_golden.py` (Python, no Swift) |
| Swift check | `GovernedEvaluatorTests` in `Packages/PlannerCore` |
| Python check | `tools/conformance/tests/test_governed_golden.py` |

Every one of the 45 pinned vectors has one expectation, in the same order:

| Expected verdict | Vectors | Pass |
| --- | --- | --- |
| `reported(valid, needs_review)` | `valid`, `outcome/pass/error`, `outcome/pass/warning`, `outcome/pass/info` | yes (4) |
| `held(summary_disagrees_with_findings, valid, needs_review)` | `outcome/fail/*`, `outcome/unknown/*`, `outcome/skipped/*` | no (9) |
| `unavailable(rejected_report)` | 14 missing fields, 14 null fields, `future-version`, `unknown-field`, `invalid-finding/outcome`, `invalid-finding/severity` | no (32) |

For every admitted vector the Swift test compares, against the expectation file:
the verdict kind, result, readiness, pass flag, the full outcome × severity count
matrix, whether the summary agrees, the first finding's outcome and severity, that
the report equals the canonical decode of the same bytes, that the store holds it
as current, and that it describes only revision 1. Across the vectors, all four
outcomes (pass, fail, unknown, skipped) appear at all three severities (error,
warning, info).

The nine `outcome/fail|unknown|skipped` vectors are canonical mutations that
change one finding and keep the original summary (`passed: 41, failed: 0,
unknown: 0, skipped: 4`) and result (`valid`). They are schema-valid, so the
boundary admits them. Before this change nothing stopped a client showing
`valid` for a report whose own finding failed; now each is held and not pass.

### Offline and transport cases

Each case first admits a passing report for the same inputs, then evaluates again:

| Transport | Expected verdict | Store state |
| --- | --- | --- |
| offline | `unavailable(offline)` | `unavailable(failed)` |
| service unavailable | `unavailable(service_unavailable)` | `unavailable(failed)` |
| other error | `unavailable(transport_failed)` | `unavailable(failed)` |
| cancelled | `unavailable(cancelled)` | `unavailable(cancelled)` |
| bytes `ff` (not UTF-8) | `unavailable(rejected_report)` | `unavailable(failed)` |
| empty body | `unavailable(rejected_report)` | `unavailable(failed)` |

In every case the earlier pass is no longer current, `isPass` is false and no report
is attached.

### Rapid-edit and identity cases

- Revision 1 is requested, then revision 2. Revision 1's report arrives late:
  `superseded`, store still pending revision 2. A late offline failure for revision 1
  is also `superseded` and does not fail revision 2.
- Revision 2's report then becomes current and describes revision 2 only. Completing
  the same attempt again is `superseded` and leaves the store unchanged.
- A valid report for revision 1 returned to a revision 2 request is
  `identity_mismatch`; the attempt fails and nothing is current.
- The transport receives exactly the requested identity once.

## Criterion results

| #70 criterion | Status in this change |
| --- | --- |
| Apple verdicts match approved policy and fixtures. | Matched against the pinned canonical fixtures (45 of 45 in CI on this PR). No executable ruleset policy is approved yet ([#34](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/34) owns that decision), so policy parity beyond these fixtures is unverified. |
| Compare pass/fail/unknown/skipped outcomes and severity against approved golden vectors; unavailable offline evaluation remains explicit and never becomes pass. | Covered by `GovernedEvaluatorTests` and the Python derivation, all four outcomes at all three severities; six transport cases and the rapid-edit cases stay explicit and never pass. |
| The Apple evaluator parity and offline boundary report is linked with criterion results, exact versions, limitations and receiving-review disposition. | This file. Receiving-review disposition: **pending**. The governed evaluator and Apple consumer reviewers named in #70 have not reviewed it. |

## Limitations

- **No live evaluator.** No canonical service endpoint, authority or staging access
  is accepted for Apple yet ([#23](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/23)).
  Every transport here is a test stub. A network transport is the next step once
  that service and its versioned handoff exist.
- **No offline evaluation.** Offline means no verdict. Caching the last report for
  display while offline, if wanted, needs a product decision and must stay labelled
  as not current.
- **Not wired to a screen.** No view observes `GovernedEvaluator` yet. The
  presentation model for [#29](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/29)
  is in draft [#514](https://github.com/Pick-Your-AI/pick-your-ai-apple/pull/514).
- **Prerequisites.** [#29](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/29),
  [#36](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/36) and
  [#37](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/37) gate
  integration acceptance; this change is the preparation and fixtures the issue
  allows to proceed independently.
- **Store reason.** Offline and service failures end the attempt with the store's
  existing `failed` reason; the precise reason travels on `GovernedEvaluation`.
  [#518](https://github.com/Pick-Your-AI/pick-your-ai-apple/pull/518) adds
  reconnect handling to `AnalysisStore`; this change does not touch that file.
- **Evidence stages.** CI runs macOS `swift test` (Debug and Release), an iOS
  Simulator SDK build and package XCTest on iPhone and iPad simulators. There is no
  physical-device, TestFlight, App Store or production evidence.
- **Synthetic data only.** No vendor, price, benchmark or exhibitor data is used.

## Reproduce

```sh
python3 tools/conformance/governed_golden.py --check
python3 -m unittest discover -s tools/conformance/tests -p test_governed_golden.py -v
cd Packages/PlannerCore && swift test --filter GovernedEvaluatorTests
```

If the pinned vectors change, rerun `governed_golden.py --write`, review the diff
and update this report.
