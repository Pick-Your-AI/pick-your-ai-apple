# Editor undo and debounced autosave

Implementation and replay record for [Apple #69](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/69),
built on the reviewed revision-history/lifecycle-save boundary in
[PR #158](https://github.com/Pick-Your-AI/pick-your-ai-apple/pull/158).
The undo and debounce code was first reviewed in
[PR #187](https://github.com/Pick-Your-AI/pick-your-ai-apple/pull/187), which merged
into a staging branch and never reached `main`. This record ports it onto current
`main`, keeps main's separate library, history and action notices, and adds the
process-kill replay below. The notes editor remains separate from validated
BuildSnapshot data.

## Behavior

An edit to the title or notes schedules one save after 750 milliseconds without
another edit. A newer edit cancels and supersedes that timer. Each timer also checks
the captured draft identity and generation before it can request a save. A cancelled
timer cannot save a subsequently opened draft, even if its clock completes late.
Manual Save and background lifecycle saves cancel the waiting timer and use the
same existing compare-and-swap storage path. Saves requested during another awaited
operation are drained against the latest text and committed revision. A successful
write reevaluates later input against its newly acknowledged baseline, including
text that had returned to the previous baseline while that write was suspended.

Typing remains enabled while a save or history read awaits storage. Destructive
deletion rejects binding edits, and conflicting or invalid writes retain the dirty
text. A failed autosave is not automatically retried forever: the editor shows the
failure, and a corrected edit or explicit Save can retry. A delayed open cannot
replace input that arrived in the original editor while its read was suspended.
Restoration tracks edits to each field, so typing away from and back to an earlier
value during the restore cannot be mistaken for an untouched field.

Close freezes pending input while its discard confirmation is visible. The model
cancels the timer and queued save intent, suspends lifecycle saves, and rejects
queued library/history reads that could otherwise block the destructive action.
Cancelling the decision resumes debounce; confirming it closes without committing
the amendment. A write already awaiting acknowledgement must finish before a
discard decision can start. Dismissing the dialog binding before its destructive
action cannot leave a rearmed timer able to save the discarded draft.

Undo and redo track title/notes binding changes and successful restoration changes
within the current editing session. They retain at most 100 states and 4 MiB of
combined UTF-8 text across both directions. Oldest states are discarded at those
bounds. Text too large to retain safely for redo is never silently discarded by an
undo operation. A new edit clears the redo branch; changing or closing the selected
draft clears transient history. Ordinary saves preserve that session history.

Undo after an acknowledged save makes a new dirty edit. Saving it appends a new
revision; no previously acknowledged revision is rewritten or removed. A restoration
followed by a newer edit can be undone in order, while both the restoration and the
newer saved revision remain available in durable history. These states carry no
compatibility, price, or approval evidence. Every DraftRecord still reports analysis
as not current.

## Validation

Run on the selected macOS/Xcode toolchain:

```sh
swift test --package-path Packages/PlannerUI
```

Thirteen model tests use a manually released clock and actual SQLite persistence.
The clock intentionally ignores cancellation so tests independently exercise the
generation/cancellation checks, without timing sleeps. A delayed storage adapter
exposes actor suspension points. Two additional pure history tests check entry and
byte bounds. Existing explicit-save model tests disable the timer through the
internal initializer to keep their separate race scenarios deterministic; the public
app initializer always enables the 750 ms debounce.

| Case | Required observed behavior |
| --- | --- |
| Two edits before the clock fires | Only the latest input creates revision 2; a fresh connection reopens exactly those acknowledged bytes |
| Discard confirmation remains visible | Cancelled timers and lifecycle callbacks cannot commit the pending amendment; a fresh connection retains the original revision after discard |
| Cancel the discard decision | The resumed debounce saves the retained input through the normal storage path |
| Dialog binding dismisses before its destructive action | Closing cancels the rearmed timer before it can save |
| A library/history command was queued before the discard decision | It performs no new storage read, cannot make Close busy, and cannot cause the amendment to be saved |
| Close a dirty draft, then open another | The old cancelled timer changes neither draft; the new draft saves only through its own timer |
| Second autosave while the first write is suspended | Later typing stays editable and is drained as the next revision |
| Input returns to the old baseline during a suspended write | The acknowledged write starts a new debounce; the final reverted input becomes the next durable revision |
| Late binding input while another draft is opening | Original selection and new input survive; the other draft is unchanged |
| A field changes and returns to its old value during restoration | That newer input is preserved and autosaved; the untouched field receives restored text |
| Invalid title during autosave | No acknowledgement or extra revision; corrected explicit retry succeeds |
| Undo/redo after saved edits | New revisions append without deleting the earlier saved text; a new edit invalidates redo |
| Restore, save a newer edit, then undo twice | Newer text and restoration remain in history while undo appends revisions in sequence |
| History entry and memory bounds | Both directions remain bounded; an oversized current state cannot be discarded by an unsafe undo |

The ported tests disable the debounce in the older explicit-save model tests,
including those added on `main` after PR #187, so their race scenarios stay
deterministic.

## Restored revisions stay labelled

`DraftRecord.restoredFrom` already marks a revision made by explicit restoration,
and every record reports `analysisIsCurrent == false`. The editor now also shows
`restorationNotice` while the current revision is a restoration, including after a
relaunch: it names the source revision and says its notes are historical and are
not current compatibility or pricing evidence. A later edit or an undo that returns
to restored text saves an ordinary revision (`restoredFrom == nil`); it does not
claim to be a restoration, and no revision carries analysis.

## Process-kill replay

[`EditorCrashReplayTests`](../../Packages/PlannerUI/Tests/PlannerUITests/EditorCrashReplayTests.swift)
runs on macOS as part of `swift test --package-path Packages/PlannerUI`. Each parent
test seeds a synthetic draft with two acknowledged revisions, then starts this test
bundle again in a separate process with `xcrun xctest`, selecting only the child
entry point. The child uses the public model initializer, so the production 750 ms
debounce drives every autosave. It opens the draft, restores revision 1 (revision 3,
`restoredFrom == 1`), types a newer edit that the debounce saves as revision 4, then
undoes that edit. The debounce autosaves the undo through a storage wrapper that
writes a marker line at the chosen boundary. The parent sends SIGKILL when it sees
the marker, so no cleanup, scene-phase save or deinitializer runs.

The parent then checks the file with the system `sqlite3` integrity check, opens a
fresh `DraftStore` and a fresh model, and requires:

- the newer edit (revision 4) is still in history with its text, and is not marked
  as a restoration;
- revision 3 is the only restoration and still names revision 1;
- every record reports that its analysis is not current;
- the relaunched editor opens exactly the durable current revision, is clean, has
  no undo or redo (the session stack is not resurrected), shows no notice and no
  restoration label for an ordinary current revision;
- a new edit saves as the next revision with no stale compare-and-swap conflict.

| Kill point | Expected durable result |
| --- | --- |
| Undo autosave entered storage, no write started | Current revision 4 with the newer edit; history 4, 3, 2, 1. The unacknowledged undo is lost |
| Undo autosave committed, model never acknowledged | Current revision 5 with the undone text as an ordinary revision; revision 4 kept |
| SIGKILL races the real write | Exactly one whole state: revision 4 (history 4–1) or revision 5 (history 5–1) |
| Typing waits for the debounce | Current revision 4; the typed text never reached storage and is not recovered |

Reproduce on the pinned macOS toolchain:

```sh
python3 App/scripts/toolchain.py -- swift test --package-path Packages/PlannerUI --filter EditorCrashReplayTests
```

The CI `native-simulator` job's "Test native editor model" step runs the same
tests on every pull request and keeps the log in the `native-local-drafts-evidence`
artifact. That log, the pull request head commit and the job's recorded Xcode and
macOS versions are the replay's exact identity; this record does not copy results
that a later run could contradict.

## Limitations

- The replay kills a macOS host test process running the same model and SQLite
  store the app uses. It does not tap the iOS UI, and it is not an iPhone or iPad
  simulator or physical-device termination. Those journeys stay with #69 and the
  lifecycle matrix in [#107](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/107).
- The undo stack is session state only. After any termination, undo and redo
  start empty; acknowledged revisions remain the recovery path.
- Text typed after the last committed autosave can be lost when the process is
  killed. The debounce narrows that window to about 750 ms of typing.
- The editor edits a title and free-text notes. The issue's full builder journey
  (selection, settings changes, optional-tier removal) needs the builder screens
  from other Apple issues; it is not exercised here.
- No evaluator result is stored with drafts yet, so "stale analysis" is covered by
  every record reporting `analysisIsCurrent == false` and by the restoration label.
  Integration with a future evaluator must keep that boundary.
- No database or shared contract format changes.

## Receiving review

No receiving-review disposition is recorded. The issue names Apple domain and UX
reviewers; none has reviewed this replay. Passing CI is implementation evidence, not
acceptance.
