# #73: Qualified capacity estimates

Status, 2026-12-16: **portable consumer implemented with rejection and explanation
tests; native UI binding and receiving review remain open**. This record belongs to
[Apple #73](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/73).

## Problem

The Transfer package could decode a frozen-v1 `resource-estimate` and compare two
historical estimates, but nothing decided whether an estimate is good enough to
say a selected configuration fits. Without that boundary a weights-only figure,
an estimate for an earlier revision or another runtime, or a label nobody approved
could be shown as a fit.

## Boundary

[`CapacityQualification`](../../Packages/PlannerTransfer/Sources/PlannerTransfer/CapacityQualification.swift)
is a read-only consumer in the existing Transfer package. It adds no wire schema,
estimator, measurement, persistence format, remote service, dependency or App
route, and it does not change frozen v1.

Inputs are the visible `BuildSnapshot`, one `ResourceEstimate`, the locked
`CatalogSnapshot` and a `CapacityConfidencePolicy` supplied by the receiving
owner. There is no default policy: an empty policy qualifies nothing.

## Rules

A **configuration tuple** is the one enabled self-hosted model (`serving_mode`
`weights`), context policy, inference engine and accelerator selection. None, or
more than one of a kind, leaves the verdict unknown.

An estimate row is **qualified** only when all of these hold. Each failure is
recorded on the row, in order, and the row is then ignored:

| Rejection | Meaning |
| --- | --- |
| `mismatchedBuild` | The estimate names another build or revision. |
| `configurationUnresolved` | The build has no single selected tuple to bind to. |
| `unsupportedMetric`, `unitMismatch`, `unreadableValue` | Not a `gb` memory row. |
| `unknownSelection` | A named selection is not in the build. |
| `weightsOnly` | No context-policy binding, so no KV cache or concurrency. |
| `modelNotBound`, `runtimeNotBound`, `acceleratorNotBound` | Part of the tuple is missing. |
| `wrongModel`, `wrongContextPolicy`, `wrongRuntime`, `wrongAccelerator` | It names another selection of that kind. |
| `confidenceNotApproved` | The label is outside the supplied policy. |

The **memory pool** is the accelerator catalog item pinned by the selection's id
and version in the locked catalog: `vram_gb` per device times `device_count`.
It is not treated as pooled, unified or allocatable memory. A missing item, a
`vram_gb` of 0, or a device count outside 1 to 4096 leaves the pool unknown.

The **conservative bound** for each metric is the largest qualified row, never an
average or a pairing:

- `inference.estimated_required_vram_gb` is compared with the device total.
- `inference.estimated_peak_per_device_vram_gb` is compared with one device.

The verdict is:

- **unknown** when the build or revision differs, the catalog is not the locked
  one, the tuple or pool is unknown, or context or concurrency is unstated;
- otherwise **doesNotFit** when any qualified bound is above its limit, even if
  another estimate is missing;
- otherwise **unknown** when there is no qualified required-memory row, or
  several devices have no qualified per-device row;
- otherwise **fits**.

A fits or doesNotFit verdict never carries unknown reasons.

Rejected rows never move the verdict in either direction. The model catalog's
`min_weights_vram_gb` is shown as a weights-only reference and never used.

## Explanation shown with every result

- the tuple's selection IDs and the pool (item, per-device GB, count, total);
- stated context, reserved output, KV cache precision, objective and workload
  concurrency, batch tokens, precision and tensor parallel size, as exact text;
- each row with its estimator, confidence, assumptions and rejections;
- the bounds and the cautions: estimates are not measurements, accepted labels
  are not verified, device memory is not pooled, concurrency sources differ, and
  rejected rows were ignored.

`describes(_:)` is true only for the build identity and revision the result was
computed for, so a result is never relabeled as current after an edit.

## Evidence

[`CapacityQualificationTests`](../../Packages/PlannerTransfer/Tests/PlannerTransferTests/CapacityQualificationTests.swift)
covers the required case with synthetic fixtures only: weights-only rows,
wrong-runtime rows, an earlier revision after an edit, another build, a
different catalog, zero device memory, an unsupported device count, a missing
accelerator version, multi-device per-device checks, limits at and above the
bound, repeated rows, rejected rows that cannot flip a verdict, policy labels,
concurrency disclosure, API-served models and duplicate selection identities.

The macOS Transfer job runs them. No figure in them is a vendor specification or
a measured value, and no commercial benchmark or pricing source was used.

## Not claimed

- No PlannerUI view binds this result yet; PlannerUI does not depend on Transfer.
- No approved confidence policy exists; the owner of #70 supplies it.
- No device, simulator, TestFlight or production evidence.
- Receiving review by the governed evaluator and Apple consumer reviewers named in
  the issue.
