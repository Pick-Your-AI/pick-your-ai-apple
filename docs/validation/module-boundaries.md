# Module boundaries and stale-analysis cancellation (#29)

Record for [#29 UI, domain and data boundaries](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/29).
It describes the module graph on `main` and the presentation boundary that connects
`AnalysisStore` to SwiftUI. It is a source record, not a completion receipt: no
criterion is marked complete until the native CI run below is linked and a
receiving reviewer accepts it.

## Module dependency diagram

Taken from each `Package.swift` and the app project's package references. Arrows
point from a module to what it imports.

```mermaid
graph TD
  App["App (Planner.xcodeproj)"] --> UI[PlannerUI]
  App --> Data[PlannerData]
  UI --> Core[PlannerCore]
  UI --> Data
  UI --> Catalog[PlannerCatalog]
  UI --> Transfer[PlannerTransfer]
  Transfer[PlannerTransfer] --> Core
  Transfer --> Data
  Transfer --> Catalog
  Conformance["PlannerConformance (tests)"] --> Core
  Conformance --> Transfer
```

| Layer | Module | Holds | Must not import |
| --- | --- | --- | --- |
| Presentation | `App`, `PlannerUI` | SwiftUI views and `@MainActor` models | — |
| Domain | `PlannerCore` | Contract types, revision identity, `AnalysisStore` | SwiftUI, storage, networking |
| Repositories | `PlannerData` | Local SQLite draft storage | SwiftUI |
| API adapters | `PlannerCatalog`, `PlannerTransfer` | Public artifact client, import/export and evaluation adapters | SwiftUI |

`PlannerCore` imports only Foundation. `PlannerData` does not depend on
`PlannerCore` today; the [#22 platform decision](../decisions/issue-22-platform.md)
allows that dependency but does not require it.

## Presentation boundary

[`AnalysisPresentationModel`](../../Packages/PlannerUI/Sources/PlannerUI/AnalysisPresentationModel.swift)
is the `@MainActor` model a SwiftUI screen observes. It takes an adapter closure
that returns a validated `AnalysisResponse` and owns one `AnalysisStore`.

- Evaluation and networking run in detached tasks, so the main actor only
  receives finished state snapshots.
- `request(_:)` cancels the previous task. Store transitions (begin, cancel,
  clear) start in the order the main actor called them, so a later request is
  never superseded by an earlier one that was scheduled late.
- A transport that ignores cancellation still cannot publish. The store rejects
  the superseded token, and the model drops snapshots from older generations.
- Errors become `failed`; cancellation becomes `cancelled`. A response whose
  identity does not match the request becomes `failed` instead of staying
  pending.
- `cancel()` and `clear()` take effect at once, even while the transport keeps
  running.

## Async cancellation tests

[`AnalysisPresentationModelTests`](../../Packages/PlannerUI/Tests/PlannerUITests/AnalysisPresentationModelTests.swift)
uses synthetic identities only (`synthetic-build`, `synthetic-catalog`).

| Test | Case |
| --- | --- |
| `testDelayedRevisionCannotReplaceNewerResult` | Required case: revision N waits on a gate that ignores cancellation while N+1 completes. The main actor serves other work meanwhile, N observes its cancellation, evaluation never runs on the main thread, and N cannot replace N+1. |
| `testOlderCompletionWhileNewerPendingIsRejected` | Opposite order: N finishes while N+1 is still pending; N+1 stays pending, then becomes current. |
| `testExplicitCancellationThenRetry` | Cooperative cancellation records `cancelled`; a later request succeeds. |
| `testCancellationIsImmediateForUncooperativeTransport` | `cancel()` shows `cancelled` at once and a late response cannot revive it. |
| `testFailureAndMismatchedResponseAreFailedNotPending` | Thrown errors and mismatched response identities become `failed`. |
| `testDelayedFailureCannotReplaceNewerResult` | A late failure for N leaves N+1 current. |
| `testClearInvalidatesRunningWork` | `clear()` empties state while work is still running. |
| `testRapidRequestsKeepCallOrder` | Twenty back-to-back requests end on the last one. |

These run in the existing `native-simulator` job of
[native-ui.yml](../../.github/workflows/native-ui.yml)
(`swift test --package-path Packages/PlannerUI`).

## Evidence and limitations

- The source was written without a local Swift toolchain. The native CI run on
  the pull request is the first compile and test execution; link that run here
  when it passes.
- No screen observes the model yet. Wiring a specific SwiftUI screen, and the
  simulator journeys the issue names (cold start, backgrounding, invalid
  environment configuration), remain open and overlap #26 and #28.
- The mutation gate in `swift-core.yml` covers `AnalysisStore`; it does not yet
  cover this model.
- Receiving review by the Apple engineering and CI reviewer roles named in #29
  is still required.
