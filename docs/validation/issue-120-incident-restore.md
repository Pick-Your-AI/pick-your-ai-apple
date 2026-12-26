# #120 incident and restore preparation

Prepared 2026-11-18 (America/New_York) against Apple source
`fe5612d3e9c7b73b3db23ebb86e1806ad232a336`. This is an offline runbook and
controlled synthetic scenario specification, **not an executed tabletop or live
drill**. No backup, service restore, manifest publication, installed old client,
feature-flag change, emergency message or recovery owner is supplied here.
[Apple #120](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/120)
remains open; independent support/service/data operating receiving review is pending.

## Readiness and authority

Use the accepted [service decision and O1–O6 gates](../decisions/issue-23-services.md),
[maintenance procedure](issue-123-compatibility-maintenance.md),
[privacy threat model](../security/local-draft-threat-model.md) and
[support boundary](../../SUPPORT.md#security-and-private-information).
Apple consumes canonical services; this repository appoints no backend operator
or recovery custodian and provides no service backup/restore command. Canonical
Website #15–#18 and Research #40/#41/#42/#60 retain their stated data, contract,
evidence, lifecycle and reuse authorities. This record changes no interface.

| Required input / gate | Available preparation; exact unresolved input | Responsible role and next manual procedure (all operational steps unexecuted) |
| --- | --- | --- |
| #51: Apple retries are bounded and observable without exposing sensitive content | Named output gates implementation/decision commitment. PublicArtifactClient has bounded requests and no automatic retry; this does not receive all #51 behavior | Existing #51 assignee/receiving role must supply the accepted retry/receipt policy and evidence; reconcile its exact output before a drill commitment |
| #119: Operational signals diagnose failures without collecting prohibited content | Named output gates implementation/decision commitment. No approved monitoring stream or operational channel is provided | Existing #119 assignee/operating receiver must supply accepted signal fields, privacy review and diagnostic evidence; use only manually reviewed synthetic metadata meanwhile |
| O1 operating and recovery responsibility | Role definitions exist; actual accepted holders, custody/access and drill authorization are missing | Shared-service operating owner, separate recovery custodian and receiving reviewer: obtain their distinct accepted responsibilities and authorized isolated scope |
| O2–O4 backup/restore readiness | No actual backup identity, location/retention approval, custody, restore target, validated procedure or measured loss/time result | Canonical service/data operators and recovery custodian: provide authorized backup and independent-export procedures, isolated target and validation/abort plan under #23 |
| O5 interface, eligibility and old-client coexistence | Frozen relative `/v1` is a contract, not a deployed origin. Actual service releases, authority reconciliation, eligible rollback and compatibility decision are missing | Canonical service/data owners and affected Apple/Android/web receivers: adopt exact interface/releases and allowed old-client behavior before state changes |
| O6 response and distribution | No authorized outage, tested flags, emergency channel, distributed older binary or signed hotfix | Support/service/data operating reviewers and authorized release responsibility: accept containment, communication review and candidate/channel evidence for the specific drill |
| Confidential intake | No verified private/security destination or receiving duty exists for this preview | Support/security receiving responsibility: verify a real private route before confidential intake; do not send private details through public forms |

These are role requirements, not assignments. Refresh live issue assignees,
related work and accepted receipts before future execution; this offline record
cannot establish current ownership. For unresolved roles use
[repository routing](../../CONTRIBUTING.md#routing-decisions), preserving existing
ownership and unresolved dispositions. Routing grants no operations authority.

## Intake record and triage

Create one record for each future authorized exercise. Before action, retain:

- Record category (synthetic exercise or actual incident), safe symptom, scope,
  expected/observed behavior, first observation time with zone and unknowns.
- Accepted Apple coordinator, support receiver, canonical service operating owner,
  separate recovery custodian, data/publication receiver, release responsibility
  and independent reviewer; record acceptance receipts or explicit missing roles.
- Exact authorized environment and action boundary, affected versions, original
  failed attempt identity, intended containment, abort conditions and approval
  receipts. Keep access material outside public Git and reports.
- Reproduction with invented data, persistence acknowledgment, cancellation/retry
  status, expected loss/time measurements and actual observations when available.
  Set no recovery target, response promise or deprecation date by inference.

Use the [manual diagnostic preview](../../SUPPORT.md#review-diagnostic-content-before-sharing).
For public intake retain only app/source version, OS/device family,
simulator/physical context, safe status and invented reproduction. Diagnostics
are optional. Exclude draft text, titles, names, account/record IDs, credentials,
private URLs/paths, raw logs, databases, exception text and screenshots of real
content. Hashes do not anonymize private data; do not publish private-store hashes
or stable private identifiers. Inspect every final attachment and its metadata.

Triage the boundary before choosing recovery: artifact GET/validation, local
persistence/selection, uncertain remote write, service outage, publication
eligibility or client defect. Compare typed codes and version metadata with the
exact expected case; do not log response bodies or transport descriptions.
An uncertain write can already be committed. Preserve local edits and obtain the
adopted authorized head/operation receipt before retry; never manufacture success.
Sensitive symptoms cannot enter public intake until safely reduced to metadata;
confidential handling remains unavailable until its receiving route is verified.

## Containment and separate recovery decisions

1. Preserve original state and the first failure. Stop the affected refresh or
   proposed activation through existing cancellation boundaries. Do not delete,
   corrupt, reset, rewrite or downgrade real drafts/cache/history to reproduce a
   problem. Reproduce only in a new isolated synthetic directory.
2. Continue eligible local editing with checks explicitly unknown/unavailable.
   Preserve drafts, CAS revisions, immutable history, retired identities and exact
   pins. Do not substitute latest data, zero prices or a passing compatibility
   result. Rights withdrawal may make prior data ineligible even if readable.
3. Select the applicable outcome below with its responsible accepted role. If
   authority, isolation, current rights or restore validation is unresolved, leave
   the proposed service/data candidate inactive and stop that action. The client
   repository supplies no remote containment switch.
4. Record support wording for review: affected build, safe symptom, local-data
   preservation, unavailable checks and actual next step. No message is sent in
   this preparation. Public report routes are not an emergency broadcast system.

| Outcome | Future procedure and validation | Boundary / stop condition |
| --- | --- | --- |
| Service backup restore | Canonical operator and separate custodian use their accepted isolated backup/PITR or independent-export procedure; record backup/target identity, before/after service versions, measured loss/time and integrity result. Reconcile current authority, revocations, deletions and committed operations before enabling private reads/writes/sharing | No backend command or actual backup is defined here. Restored bytes do not restore authority; failed validation leaves the candidate inactive. Both O4 restore paths need their own evidence |
| Catalog/data manifest rollback | Canonical publisher selects a previously accepted still-eligible release; retain exact before/after publisher manifest and catalog/pricebook hashes, rights/freshness and compatibility receipt. Recheck old and fixed clients against that release | Publisher rollback is separate from database restore. An internal CacheManifest is not a publisher manifest or publication permission; no canonical rollback mechanism is supplied |
| Explicit local preview selection | In an isolated fixture only, retain complete pair/resources, then use existing OfflineReleaseStore.activate with the exact OfflineReleaseSelection and syntheticPreview; reopen through load and compare exact pins/bytes/dates | This selects already retained public synthetic resources; it is neither service restore nor publisher rollback. Preparation may change CatalogCache active state independently; selector failure cannot undo that preparation |
| Client containment and forward fix | Apple engineering preserves failing source/build, prepares the smallest reviewed fix, repeats affected regressions and qualifies the actual candidate with the maintenance/release gates | Do not assume installed apps or local storage can downgrade. No verified feature flag/kill switch exists in the inspected App/Packages; flag testing requires an adopted mechanism and receiver. Release and installed behavior require separate receipts |

## Controlled scenario specification

All rows below are **UNEXECUTED**. They specify future expected states and evidence,
not recovery observations. Use invented A/B pairs, rules and drafts only; keep
original fixture bytes and exact input digests. Existing package fixtures and
validators retain their limited synthetic admission. No live outage is needed
for these optional offline checks, and none can satisfy the service drill.

| Failure / future synthetic case | Expected safe state and recovery | Evidence to collect; corrective action if expectation fails |
| --- | --- | --- |
| Timeout, 429 or disconnect during B's second artifact | Prior complete A envelope/pair stays readable; fixed typed error, no automatic retry. Explicit successful retry validates both B artifacts before activation | NetworkArtifactRecoveryTests request counts, first failure, envelope equality, reopen and retry; correct transport/coordinator behavior before rerun |
| Malformed bytes or schema-shaped replacement under original pin | Reject digest/identity/contract mismatch; preserve original bytes and immutable ledger, no mixed pair | Original/changed public fixture hashes and rejection, exact historical lookup; correct publisher input or client validation, never rewrite an immutable pin |
| Cancellation while second download is suspended; newer draft save | Cancellation before synchronous commit preserves cache; newer CAS revision and history survive reopen; cancellation after commit does not undo publication | Exact request stop/completion, saved revision/history and stale-CAS rejection; fix stale callback handling, retain unknown/noncurrent checks |
| Pair B prepared but rules B missing/invalid; activate B tuple | Existing selection A remains; pair cache may already select B from preparation. Read selected exact A after restart; corrected B requires retention then explicit activation | OfflineReleaseStoreTests/RulesetCacheValidatorTests: selection and underlying cache bytes before/after; correct preparation/selection sequencing |
| Requested historical combination never committed, corrupt retained envelope, future storage format or exhausted bounds | Explicit miss/rejection, no latest fallback, deletion, eviction or blind refresh; preserve evidence. Only a separately reviewed recovery of previously validated complete synthetic bytes may restore availability | Exact requested pair, typed error, untouched files and reopen observations in temporary fixtures; seek explicit storage recovery/migration rather than data reset |
| Outage or lost remote acknowledgment | Durable draft remains independent; current checks unavailable; reconcile actual authorized remote head/receipt before retry | Tabletop only until adopted service/receipt interface exists; record before/after heads privately, sanitized outcome and any duplicate/loss; correct retry policy through canonical owner |
| Restore backup while older supported client remains installed | Recovered service validates integrity and current authority; old client keeps exact pins/history and has accepted success/rejection behavior, no resurrected revoked/deleted authority | Actual isolated backup/restore receipts, old-client observations and loss/time measurements are missing; operator/custodian correct failed checks before activation |
| Publisher rollback plus client forward fix; flag/emergency response | Eligible prior publisher release is independently validated; unchanged old binary and proposed fixed binary each have explicit outcomes. Test flags only if adopted; communication requires accepted channel and review | Separate manifest, service and client identities/results, flag scope and reviewed message receipt; stop unsupported operation, fix relevant owner input; no binary downgrade claim |

Existing behavior references:
[transport](../../Packages/PlannerCatalog/Sources/PlannerCatalog/PublicArtifactClient.swift),
[pair cache](../../Packages/PlannerCatalog/README.md),
[history](../../Packages/PlannerCatalog/HISTORY.md),
[selection](../../Packages/PlannerCatalog/OFFLINE_RELEASE.md),
[#106](issue-106-network-cache-recovery.md). Preserve #106's original execution
identity as qualified in [#123](issue-123-compatibility-maintenance.md#original-executed-evidence);
those existing accepted slices are not new execution of this document or its scenarios.

## Exact old-client and recovery receipt

Before a future authorized service drill record both the unchanged supported old
client and proposed fixed client: source/tree, app version/build, executable/archive
SHA-256, signing/provisioning and channel receipts, device/OS, SDK/toolchain and
supported scope. Missing old binary or operating authority stops the service
exercise; a package fixture cannot stand in for an installed client.

For each client capture before/failure/recovered observations for each separate
service and publisher state: environment/API/schema/release identity; eligible
catalog and pricebook kind/schema/ID/revision/captured timestamp/SHA-256; rules
schema/ID/version/published timestamp/SHA-256; graph identity and original digest;
build/revision and retained immutable history, local selection/cache dates and
analysis/evidence tuple. The selector does not store a graph/build or prove their
compatibility. Keep private draft identifiers/content in authorized local custody;
use invented labels in public summaries. Record unavailable fields explicitly.

Observe baseline online/offline read/edit/reopen; changed-service read or adopted
rejection; second-artifact failure; stale callback and uncertain write; service
restore; publisher rollback; and proposed forward fix. Compare exact bytes/pins,
CAS revision/history, stale/unknown labels, current authority and operation
receipts before enabling affected operations. Record failure and recovery
separately; describe unsupported directions without attempting a downgrade.

## Future checks and acceptance disposition

Optional offline checks below use existing synthetic suites on the configured
Apple toolchain. **Every command below is UNEXECUTED here**, including the native
probe. Retain exact checkout/toolchain, complete logs and fail/skip counts; a
Linux CryptoKit skip, source inspection or static documentation check is not a
native recovery pass. Configured CI/device/release gates remain separate.

```sh
swift test --package-path Packages/PlannerTransfer --filter NetworkArtifactRecoveryTests
swift test --package-path Packages/PlannerCatalog
swift test --package-path Packages/PlannerTransfer --filter RulesetCacheValidatorTests
swift test --package-path Packages/PlannerData --scratch-path .build-storage -Xswiftc -warnings-as-errors
python3 tools/storage/crash_replay.py .build-storage/debug/DraftCrashProbe
```

For actual service restore or publisher rollback, the future manual procedure is
to obtain the canonical operator's approved exact procedure, environment and
inputs, review its stop/validation conditions with the custodian and affected
clients, then execute only under separate authorization. No substitute command
exists in this Apple repository. Retain failed and recovered artifacts, corrective
source/release, rerun cases, loss/privacy effects, residual gaps and independent
support/service/data receiving disposition. Link the exact artifact/review from
#120 only through separately authorized delivery.

| Literal #120 criterion | Current result / remaining evidence |
| --- | --- |
| Runbook is demonstrated against realistic failure and restore scenarios. | Prepared scenario specification only; demonstrated drill and observed recovery remain unverified |
| Restore a service backup and roll back a data manifest while old clients are installed; exercise client containment/forward-fix separately from server/data rollback. | Distinct procedures and required tuples prepared; actual backup, eligible publisher manifest, authorized isolated environment, installed old client and operating acceptance remain missing |
| The incident/restore drill, recovery results and corrective actions is linked with criterion results, exact versions, limitations and receiving-review disposition. | This preparation records criteria, source identity, limits and corrective-action fields; actual drill results, exact service/client versions, independent receiving disposition and authorized issue linkage remain pending |

Documentation/link/criterion/whitespace review can qualify this preparation only.
No native, simulator, device, service, backup, flag, communication, store or
production result is claimed. No broader incident policy or release authority is
created; #120's operational criteria remain open.
