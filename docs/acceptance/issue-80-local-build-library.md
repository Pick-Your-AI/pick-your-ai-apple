# #80: Local build library evidence

Scope: [Apple #80](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/80),
prepared on 2026-12-16. This record covers the local draft library in
`PlannerData` and its existing library UI. It does not establish device-release
qualification, protected-data behavior, imported-build management, sharing or
remote synchronization.

## What the library already provides

The library operations were merged before this record and are unchanged here:

| Subtask | Implementation on main |
| --- | --- |
| Rename, duplicate and delete | [`DraftStore`](../../Packages/PlannerData/Sources/PlannerData/DraftStore.swift) `rename`, `duplicate` and `delete`, each a compare-and-swap transaction on the current revision. Delete removes the draft and its history and retires the identity so a delayed write cannot recreate it. The [library view](../../Packages/PlannerUI/Sources/PlannerUI/DraftLibraryView.swift) offers Duplicate and a confirmed Delete; renaming is a saved title change in the editor, which appends a revision. |
| Revision and evidence state | Each row shows its local revision. The list and editor state that compatibility and pricing are unknown, and `DraftRecord.analysisIsCurrent` is always false, so no stored draft is shown as current analysis. Unreadable drafts and revisions are counted and disclosed as preserved, never dropped. |
| Large libraries and corrupt records | Paged reads in stable ID order return readable records plus `unreadableCount`. A corrupt head cannot be renamed, duplicated, deleted, overwritten or restored over, and its stored bytes stay as they were. |

## New tests

[`DraftLibraryRecoveryTests`](../../Packages/PlannerData/Tests/PlannerDataTests/DraftLibraryRecoveryTests.swift)
adds five methods. The fixture holds 2,007 drafts: 2,000 bulk drafts, store-made
drafts with three-revision history and restoration provenance, one retired
identity, and three corrupt heads (invalid payload, invalid UTF-8 title, missing
head revision). Each rename, duplicate and delete target sorts directly beside a
corrupt record. "Restart" is a new store and connection over the same file.

| Method | What it shows |
| --- | --- |
| `testRenameDuplicateAndDeleteBesideCorruptRecordsPreserveUnrelatedRowsAcrossRestart` | After rename, duplicate and delete beside corrupt records and a restart, every unrelated head, history row (title and payload compared as exact bytes) and retired identity is unchanged; the corrupt rows are byte-identical; integrity check is `ok` at schema 3; paging finds every expected readable draft once and three unreadable ones. |
| `testOperationsOnCorruptRecordsAreRefusedWithoutChangingStorage` | Read, rename, duplicate, delete, save and create-over on each corrupt kind fail with `corruptRecord`, create no duplicate, and leave the whole database unchanged across restart. |
| `testFailedOperationsBesideCorruptRecordsRollBackThenRetryAfterRestart` | Faults after the history write and before commit roll back rename, duplicate and delete beside corrupt records; after restart the same operations succeed and unrelated rows are unchanged. |
| `testPagingAcrossRestartVisitsEveryReadableDraftOnceAndCountsEachCorruptOne` | Page sizes 1, 37 and 500 each visit all 2,004 readable drafts exactly once and count three unreadable ones; page order is identical after restart. |
| `testCorruptHistoryRevisionDoesNotBlockRenameDuplicateOrDeleteOfItsDraft` | A corrupt older revision is disclosed in history and cannot be restored, but the draft can still be renamed, duplicated (with clean history) and deleted; the neighbor is unchanged and the deleted identity stays retired after restart. |

The storage receipt in [`consumer_receipts.py`](../../tools/conformance/consumer_receipts.py)
now requires these five methods, and the [storage workflow](../../.github/workflows/swift-storage.yml)
requires them on macOS and on the iPhone and iPad simulators, raising the exact
PlannerData total from 93 to 98.

## Execution so far

| Execution | Result |
| --- | --- |
| Linux, Swift 6.1.3, SQLite 3.45.1, warnings as errors | All five new methods passed. The PlannerData suite passed 90 of 90 with the Apple-only `LocalDraftLocationTests` left out, because they do not compile on Linux. |
| Mutation check on Linux | Deleting by `<=` instead of `=`, hiding unreadable counts, and committing before the fault point each made the new tests fail. |
| Receipt guard tests | `tools/conformance/tests/test_consumer_receipts.py`: 19 tests passed. |
| macOS, iPhone SE and iPad simulators | Pending the pull request's `Swift local storage` run. |

Reproduce with the [PlannerData instructions](../../Packages/PlannerData/README.md#reproduce).

| Source | SHA-256 |
| --- | --- |
| `Packages/PlannerData/Sources/PlannerData/DraftStore.swift` (unchanged) | `2f2e8832e77d223a0e6e32b7b167e2b6f1f2af32ac621db36e7af1be87340f37` |
| `Packages/PlannerData/Tests/PlannerDataTests/DraftLibraryRecoveryTests.swift` | `5ee947c48bd928848495bfb6fbd87372f7a0432f63cc8b94fa1ae802b226dde3` |

## Criterion disposition

| Live #80 criterion | Evidence and result |
| --- | --- |
| Library operations preserve unrelated builds and durable metadata. | Shown by the first three methods: exact-byte comparison of every unrelated head, history row, restoration provenance and retired identity after successful and failed operations and a restart. |
| Rename/delete one entry beside a corrupt record in a large library; recover the valid entries and preserve unrelated metadata across restart. | Shown by the first and fourth methods on a 2,007-draft library with three corrupt kinds. |
| The durable library CRUD and corrupt-record tests are linked with criterion results, exact versions, limitations and receiving-review disposition. | This record links the tests, versions and limitations. Receiving review by the Apple storage and privacy reviewers is still to happen on the pull request. |

## Limitations and remaining work

- There is no user action to remove an unreadable draft. The library discloses and preserves it; removal would need a separately reviewed, explicit operation.
- Imported-build (fork) deletion in the transfer UI is the separate T05 finding in [the data threat register](../validation/issue-98-data-threats.md) and is not changed here.
- Round-trips of pinned builds with the web, revoked links and unavailable versions belong to the transfer and sharing issues [#82](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/82), [#83](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/83) and [#84](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/84), not this local library.
- Physical-device and minimum-OS behavior remain [#107](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/107); protected-data behavior remains [#99](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/99).
- All fixtures are synthetic and temporary. This record makes no product, privacy, store or release approval.
