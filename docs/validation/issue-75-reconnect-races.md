# Reconnect and out-of-order analysis races

This is the race, cancellation and reconnect reproducibility record for
[Apple #75 / IOS-09.06](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/75).
It builds on the request-generation and exact-identity gates recorded in
[analysis-identity.md](analysis-identity.md) and covers the analysis store in
[PlannerCore](../../Packages/PlannerCore/README.md). It does not cover a screen,
a real service transport or an installed app.

## Changed interfaces

All changes are in
[AnalysisStore.swift](../../Packages/PlannerCore/Sources/PlannerCore/AnalysisStore.swift).
The request-generation check that `receive`, `fail` and `cancel` share is
unchanged.

| Interface | Behavior |
| --- | --- |
| `reconnect() -> AnalysisRequest?` (new) | After `disconnect()`, starts a fresh attempt for the visible selection. Returns nil and changes nothing when the store is connected or empty, so a pending attempt or current result survives a redundant reconnect. |
| `admits(_:) -> Bool` (new) | Whether a request is still the active attempt for the visible selection. A transport can use it to stop superseded work early. Correctness never depends on it. |
| `select(_:)` (changed) | Selecting new inputs while disconnected keeps the reason `.disconnected` instead of `.notRequested`, so `reconnect()` analyzes the revision on screen rather than one edited away while offline. Behavior while connected is unchanged. |

`disconnect()` keeps its existing behavior: it invalidates pending work and any
current result for the visible selection, and no callback issued before it can
publish afterwards.

## Reproducible cases

[AnalysisReconnectRaceTests](../../Packages/PlannerCore/Tests/PlannerCoreTests/AnalysisReconnectRaceTests.swift)
has six methods. All inputs are synthetic identities and string values. No
timer, sleep or cooperative cancellation decides the outcome; each transport
in the concurrent case ignores cancellation on purpose.

| Method | Input | Expected result |
| --- | --- | --- |
| `testReconnectWhileThreeRevisionsFinishOutOfOrderInEveryInterleaving` | Revisions 1, 2 and 3 in flight. The three original callbacks in all 6 orders, merged in all 20 ways with disconnect, reconnect and the reconnected revision 3 callback: 120 schedules. | Revisions 1 and 2 are always rejected. The original revision 3 is accepted only before the disconnect. After every step, nothing but revision 3 is current. Afterwards, cancel and fail of every request return false and a duplicate or late callback is rejected, so the reconnected result stays current. |
| `testEditsWhileDisconnectedReconnectOnlyTheVisibleRevision` | Revisions 1 and 2 in flight, disconnect, offline edits to revisions 3 and 4, reconnect, then the revision 4 result before late revision 1 and 2 callbacks. | The offline state is disconnected for revision 4. Reconnect starts revision 4 only, and late callbacks and cancellation cannot replace or erase its result. |
| `testConcurrentRapidEditsAcrossReconnectPublishOnlyTheVisibleRevision` | 12 rapid edits, disconnect, reconnect on edit 12, 13 concurrent gated transports released one at a time in a shuffled order for seeds 1 to 16. | Only the reconnected edit 12 is accepted, including over the original edit 12 attempt. Nothing else is ever current. |
| `testReconnectLeavesAConnectedOrEmptyStoreUnchanged` | Reconnect when empty, pending, current, already reconnected and cleared. | Reconnect returns nil and leaves the state alone in every case except right after a disconnect. |
| `testReconnectedAttemptRejectsWrongBuildOldRevisionAndStaleServiceResults` | After reconnect, responses for another build, an older revision, an older catalog lock and missing locks, then the matching response. | Each mismatch is rejected, the attempt stays pending and admitted, and the matching response then becomes current. |
| `testAdmitsTracksTheActiveAttemptAcrossEditsDisconnectAndReconnect` | An edit, a disconnect, a reconnect and a completed result. | `admits` is true only for the active attempt and false once it is superseded, disconnected or finished. |

From the repository root, with the selected Swift toolchain:

```sh
swift test --package-path Packages/PlannerCore --filter AnalysisReconnectRaceTests
swift test --package-path Packages/PlannerCore
swift test --package-path Packages/PlannerCore --configuration release
```

The `macos-core-validation` job in
[swift-core.yml](../../.github/workflows/swift-core.yml) runs the whole Core
suite in Debug and Release on macOS, compiles it for the iOS Simulator SDK and
runs it on the pinned iPhone and iPad simulators.

## Execution record

This change was written without a local Swift toolchain. Its first compile and
run is the pull request's CI. Record the head commit, the workflow run links and
the per-method results for that run on the pull request and on #75; do not copy
them here as if they were part of the tested tree.

## Limitations

- The cases exercise the store's acceptance gate. A visible screen and a real
  analysis transport are not exercised. The presentation model that a screen
  observes is proposed separately for
  [Apple #29](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/29); once
  it lands, it can call `reconnect()` on connection recovery and replay these
  schedules through it.
- `disconnect()` still drops a result that was already current. Keeping a
  received result across a connection drop is a separate product decision.
- Recomputing or marking every affected result after an edit is the output of
  [Apple #71](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/71) and is
  not part of this record.
- Simulator runs are not physical-device, TestFlight, App Store or installed
  release evidence. Governed-evaluator and Apple-consumer receiving review
  remains open.
