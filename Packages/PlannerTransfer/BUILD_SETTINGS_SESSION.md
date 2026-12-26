# Settings proposal confirmation preparation

This bounded follow-up to [PR #430](https://github.com/Pick-Your-AI/pick-your-ai-apple/pull/430)
addresses the M2 local confirmation gap in the
[receiving review](https://github.com/Pick-Your-AI/pick-your-ai-apple/pull/430#issuecomment-6336440088).
Its exact starting commit is `8a7428e5d751eb57c67607031ef7c41ea772f4f2`.
It changes only the settings source, focused tests and this note. Graph input,
fixtures, schemas, persistence, manifests, workflows and app callers are unchanged.

`BuildSettingsEdit.prepare` still validates a pure, immutable proposal against the
bundled frozen contract. A valid proposal was never evidence of a storage or
security failure. The changed public API makes `proposed` internal so ordinary
external consumers must use `BuildSettingsEditSession.confirm` to obtain this
API's edited snapshot. Existing direct consumers must migrate; `@testable`
validation tests deliberately retain access to check the exact proposal. This is
not a general prohibition on constructing a valid Build through other APIs.

The session follows the existing `AlternativeReplacementSession` token-first
pattern and reuses `AlternativeSelectionOwner`; it introduces no third owner
shape or persistence implementation. Store ID, local draft ID, durable revision
and selection-session ID must come from the actual owning controller. For
objectives the selection-session ID identifies that editor presentation. It is
not inferred from a wire Build, settings, graph or lifecycle label. A future
shared session factoring remains separate from this bounded API preparation.

The review exposes field names, target, lifecycle transition, environment and
direct graph impact. It exposes no edited values, private Build fields or
saveable proposed snapshot. Identifiers/impact remain local display content,
not a sanitizing export. All old-revision analysis must be retired after a
successful save; the impact preview does not permit reuse of old results.

The native receiving flow must:

1. Prepare from the actual current Build, matching graph and explicitly resolved
   before/after environments; retain the resulting proposal generation.
2. Present using the actual local owner. Every presentation gets a fresh token,
   including identical content and A-to-B-to-A presentations.
3. Invalidate on edits, navigation, dismissal, lifecycle/ownership changes or
   unavailable inputs. Reopening an editor requires a new session identity.
4. On confirmation supply the current owner, proposal, complete Build and graph,
   target and both environments. Exact JSON equality compares complete content;
   target selection IDs compare UTF-8 bytes. A matching token with failed
   freshness is consumed; an older/foreign token cannot consume a newer review.
5. Save the confirmed snapshot with the existing durable expected revision.
   Confirmation performs no write. A competing writer can still win after
   confirmation; handle CAS conflict without retry-overwriting that winner.
   Only acknowledge saved/current state and retire prior analysis after the
   durable save succeeds. Uncertain-save reconciliation remains the caller's.
6. After the save succeeds, call `BuildSettingsAnalysisRetirement.retire` for
   each analysis store, passing the original Build, the confirmed snapshot and
   the payload the store returned for that write. It moves the store to the new
   revision's identity, dropping current and pending results for the earlier
   revision and refusing their late responses. It throws `unacknowledgedSave`
   and changes nothing unless the payload decodes to exactly the confirmed
   snapshot and that snapshot is a later revision of the same Build, so a
   rejected edit, an unsaved confirmation or a lost compare-and-save keeps the
   last valid revision's analysis current.

The actor cannot authenticate its caller or independently discover current store
state. Retaining stale inputs and failing to invalidate is not repaired by this
API. Confirmation is a local consumer safeguard, not persistence, server-write,
credential, source-use or evaluator authority. No caller/UI integration is added.

The original 25 settings methods and their assertions are retained unchanged.
Ten additional methods cover metadata/settings/objectives confirmation; foreign
actors; dismissal/reopening; supersession/A-B-A; identical re-preparation;
every local owner coordinate; complete Build/graph freshness under unchanged
claimed pins; Unicode-exact JSON freshness; explicit target and all four
before/after environment coordinates; and post-confirmation durable CAS conflict
with winner/history preservation. These are declared synthetic regression cases,
not executed results for this change.

`swift test --package-path Packages/PlannerTransfer --filter BuildSettingsEditTests`
was attempted in the preparation environment and exited 127 because Swift was
unavailable. Native compilation and all 35 focused methods remain **UNEXECUTED**.
The complete Transfer suite, repository macOS/iOS SDK workflows and receiving
review must qualify the final integrated tree. A future ordinary-module check
must demonstrate that `edit.proposed`, `review.token` and constructing a review
are inaccessible, while a consumer can present and confirm via the public API;
`@testable` tests alone cannot establish that access boundary.

All three [issue #67](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/67)
criteria remain partial. This preparation preserves existing unsafe-value/raw
credential rejection and last-valid-value tests, and adds local confirmation
freshness coverage. Actual native forms, analysis retirement, interrupted
persistence/uncertain outcomes, restoration, optional-tier removal and the full
empty-draft-to-restoration journey still require integrated evidence and Apple
domain/UX receiving disposition. Historical donor CI qualifies its own tree,
not this change; neither static checks nor unexecuted tests close #67.
