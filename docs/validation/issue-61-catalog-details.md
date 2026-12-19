# #61: Component details, conditions and evidence

Status, 2026-12-16: **portable Transfer consumer implemented with XCTest coverage;
SwiftUI detail sheet, native execution receipts and receiving review remain open**.
This record belongs to
[Apple #61](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/61).

## Overlapping work

- Draft [#240](https://github.com/Pick-Your-AI/pick-your-ai-apple/pull/240) and
  draft [#273](https://github.com/Pick-Your-AI/pick-your-ai-apple/pull/273) carry a
  detail sheet and a source-link review on the unmerged
  [#211](https://github.com/Pick-Your-AI/pick-your-ai-apple/pull/211) browser stack.
  They stay open; this change targets current main and does not edit their branches.
- `CatalogItemDetails.swift` and `CatalogItemDetailsTests.swift` are the reviewed
  projection posted in the
  [#240 bounded receiving comment](https://github.com/Pick-Your-AI/pick-your-ai-apple/pull/240#issuecomment-6967055035),
  applied without edits. Their Git blobs are
  `250703312a3971eff37ea80c6f84f328f03d93ba` and
  `9abaa42b6037c974d45cadc16aaa855521fb3ba3`, matching that comment, and the
  posted patch hashes to the recorded SHA-256
  `fb185474daf1def42997fa57a993cd797486f8f78eebad18db40af0536457c2b`.
- [#59](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/59) (browse,
  search and build context) gates the integrated screen. Everything here is
  portable model code that a #59 browser or the builder can call.

## What the change adds

All new code is in the existing `PlannerTransfer` package. There is no schema,
fixture, dependency, workflow, App target or persistence change.

| File | Behavior |
| --- | --- |
| [`CatalogItemDetails.swift`](../../Packages/PlannerTransfer/Sources/PlannerTransfer/CatalogItemDetails.swift) | Typed specification and license (terms) fields from the frozen schema, with missing, unknown, empty, false and zero kept distinct, plus raw provenance. |
| [`CatalogDetailEvidence.swift`](../../Packages/PlannerTransfer/Sources/PlannerTransfer/CatalogDetailEvidence.swift) | `CatalogDetailEvidenceReport`: one material claim per specification field, license field, billing class and lifecycle status. Each claim carries declared evidence (weakest recorded grade, source record indices) or an explicit gap. Reports stale evidence (older than the record's own update, or older than a caller-supplied age policy), conflicting declarations, same-version contradictions with field paths, lifecycle status and other versions (variants). |
| [`CatalogSourceLink.swift`](../../Packages/PlannerTransfer/Sources/PlannerTransfer/CatalogSourceLink.swift) | `CatalogSourceLinkPolicy` admits only printable ASCII, lowercase `https://`, an exact allowlisted DNS host with no user info or port, and a URL that parses back to the same host. `CatalogSourceNavigationGate` releases an eligible destination once, for the current review only; replacing, cancelling or a rejected review opens nothing. The fictional preview's allowlist is empty. |
| [`CatalogDetailSelection.swift`](../../Packages/PlannerTransfer/Sources/PlannerTransfer/CatalogDetailSelection.swift) | Explicit **Add** and **Replace** intents pinned to exact kind, id and version. Retired items are refused; a replacement must keep its kind and differ from the current pin; every shown limitation must be acknowledged. An intent changes no draft. |

Grades are declarations copied from the record. A recorded `verified` becomes
"declared verified" and is never shown as inspected or independently verified.
Frozen-v1 provenance is item-wide, so every declared claim also carries the
`sourceNotFieldSpecific` limitation.

## Criterion map

| #61 criterion | Evidence in this change | Still open |
| --- | --- | --- |
| Every material claim has inspectable evidence or an explicit gap | `testEveryMaterialClaimOfEveryKindHasEvidenceOrAnExplicitGap` (all 29 kinds), `testUnknownMissingAndEmptyValuesBecomeGapsWithoutAGrade` | Bind the report to the SwiftUI detail sheet and record Apple UX / catalog-consumer review |
| Open a stale or contradictory specification and an unsafe source URL; expose the limitation and allow only validated navigation | `testStaleContradictorySpecificationWithUnsafeSourceExposesEveryLimitation`, `testUnsafeOrUnapprovedSourcesAreRejectedWithAReason`, both navigation gate tests | Simulator journey through the real sheet and system URL handoff |
| Results linked with versions, limitations and receiving disposition | This record and the PR's exact-head CI run | Independent receiving review |
| Specifications, variants, terms, dates, grades, unknowns; add/replace actions | `CatalogItemDetailsTests` (six donor tests), `testVariantsListOtherVersionsOfTheSameItemOnly`, `testLifecycleStatusIsAClaimWithItsOwnLimitation`, `CatalogDetailSelectionTests` | Accessible presentation and the builder applying an intent |

Required cases from the issue's validation section: known (fixture values),
unknown (`declaredUnknown`, `partlyUnknown`), incompatible (kind mismatch on
replace, retired item), empty (`emptyText`, `emptyCollection`) and failed
(rejected sources, refused intents, invalid timestamps).

## Execution

```sh
swift test --package-path Packages/PlannerTransfer
```

No Swift toolchain was available where this change was written. The tests run
in the existing hosted `Swift build transfer` workflow (macOS 15, Xcode 16.4),
which also compiles the package for the iOS Simulator. The PR's exact-head run is
the execution receipt; nothing here claims simulator UI, device, TestFlight or
App Store evidence.
