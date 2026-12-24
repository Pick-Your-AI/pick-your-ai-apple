# #116: Store metadata preparation and candidate comparison

Status: **offline draft preparation only**, checked 2026-11-18 UTC for
[Apple #116](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/116).
Every live acceptance criterion remains open. No screenshots, signed archive,
installed candidate, App Store Connect record, submitted answers or public URL
qualification are supplied. Receiving review by an authorized release/App Store
maintainer is pending; no person or ongoing operating owner is appointed here.
The refreshed issue has no assignee. This file changes no application interface.

## Inputs and evidence boundary

Source inspected: `fe5612d3e9c7b73b3db23ebb86e1806ad232a336`, tree
`a48e23eb752248cfdb4a61377738389aba2c65d8`, before this new document.
The accepted [platform ADR](../decisions/issue-22-platform.md) and
[repository scope](../REPOSITORY_SCOPE.md) place this preparation in the Apple
repository. The [App README](../../App/README.md) describes a local editor.
Its historical native receipts keep their own source/run identities; they are
not evidence of a store candidate or execution performed for this document.

| Source artifact | Directly observed at the pinned source | Boundary for proposed metadata |
| --- | --- | --- |
| [App entry](../../App/PlannerApp.swift) | Opens `DraftLibraryView` with a local SQLite store; storage failure displays a recovery message | Only the reachable local draft editor is described below |
| [Project](../../App/Planner.xcodeproj/project.pbxproj) | Both configurations disable signing; reserved `invalid.pickyourai.localpreview`, display name `Pick Your AI`, source version `0.1.0` / build `1`, iPhone/iPad families, minimum iOS 17 | These are source settings, not a registered shipping identity, installed version or supported-device qualification |
| [Draft view](../../Packages/PlannerUI/Sources/PlannerUI/DraftLibraryView.swift) | Draft list, name/notes editor, save, duplicate/delete controls, paged revision history and restore confirmation; visible compatibility/pricing/evaluation/service limitations | Controls in source are not verified runtime results; retain limitations in any future listing |
| [Draft model](../../Packages/PlannerUI/Sources/PlannerUI/DraftLibraryModel.swift) and [store](../../Packages/PlannerData/Sources/PlannerData/DraftStore.swift) | Local save/history/duplicate/delete/restore paths; restore appends a revision; failures retain explicit notices | Do not claim lossless recovery, secure deletion, backup, cross-device continuity or runtime reliability from source inspection |
| [UI manifest](../../Packages/PlannerUI/Package.swift), [Data manifest](../../Packages/PlannerData/Package.swift), [Core manifest](../../Packages/PlannerCore/Package.swift) | App links UI/Data; UI declares local Data/Core; Data uses system SQLite | Final archive graph, bundled resources and indirect/system behavior require #101 reconciliation |
| [Transfer](../../Packages/PlannerTransfer/Package.swift), [Catalog](../../Packages/PlannerCatalog/Package.swift), [Conformance](../../Packages/PlannerConformance/Package.swift) | Additional package capabilities/tests exist; all six package manifests use local dependencies or no package dependencies and declare no external binary target | Package availability is not a reachable app feature. Transfer/Catalog are not declared dependencies of the inspected app/UI/Data/Core graph |
| [Catalog manifest](../../Packages/PlannerCatalog/Sources/PlannerCatalog/PrivacyInfo.xcprivacy) | Source declares file-timestamp API reason `C617.1`; Catalog explicitly processes it as a resource | A source manifest does not prove app bundling, justified final API use, no collection or privacy-label answers |
| [Support guide](../../SUPPORT.md) | Public bug/correction routes and manual redaction guidance; confidential intake and ongoing responsibility unresolved | Preserve the accepted historical intake evidence; a repository guide is not a newly verified candidate support URL |

Do not promote evaluation/claim display views elsewhere in PlannerUI, contract
harnesses, catalog cache/search, transfer/comparison, or synthetic fixtures into
advertised app functionality merely because their sources/tests exist. No
catalog, price estimate, fit verdict, inference, service connection, import/export,
remote share, account or purchase route is wired by the inspected draft view.
Unknown shipping scope, service/provider selection, account/team/signing identity,
release markets and public privacy/support URL choices remain explicit unknowns.

## Proposed copy, separate from source artifacts

All text in this table is **proposed local-preview copy**, not approved store text
or an assurance that this limited slice is suitable for App Store distribution.
Use only after the same claims are demonstrated on the actual signed candidate;
rewrite and repeat review if its scope differs. English is a drafting language,
not a claim of qualified shipping localization.

| Field | Proposed text | Source claim check |
| --- | --- | --- |
| Name | Pick Your AI | Matches provisional project display name in `App/Planner.xcodeproj/project.pbxproj`; final naming/availability decision pending |
| Subtitle | Local planning notes | Draft view exposes editable planning notes; no planning engine implied |
| Description, paragraph 1 | Keep local planning notes in named drafts. Edit and save a draft, duplicate it, or delete it and its saved revisions. | View/model/store expose these operations; candidate success and deletion/retention qualification pending |
| Description, paragraph 2 | Browse saved local revisions and restore an earlier revision as a new local revision. Save or discard unsaved changes before restoring. | View confirmation, dirty guard, model restore and store append semantics observed |
| Description, paragraph 3 | This local preview does not check compatibility, estimate prices, run evaluations or connect to planning services. Saving notes does not create a validated AI build. | Reachable view's evidence notice and editor limitation text explicitly state these limits |
| Keywords, draft | local,drafts,notes,revisions | Each describes a reachable source control; final relevance/localization review pending |
| Promotional text / what's new | Unset | No submitted version or actual release delta exists to describe |
| Category, age rating, accessibility labels, privacy answers, copyright/seller, price and markets | Unset; collect below | No guessed official field answers, legal identity or rights claims |

Manual claim comparison checked every proposed feature against the linked view,
model, store and project at the pinned source. Result: these are supported source
intentions for the local preview. Execution and candidate equivalence are
unverified. Do not add “AI recommendations,” “verified fit,” “current pricing,”
“secure/private by certification,” “all data stays on device,” “no data collected,”
“fully accessible,” “offline guarantees,” “sync,” or “sharing” without the
corresponding actual-candidate evidence and accepted scope.

## Screenshot shot-list; nothing captured

Use newly invented notes such as “Example planning notes” and “Compare options
later.” Never use personal drafts, real provider claims, customer data or account
identifiers. These are future capture instructions, not screenshot artifacts.
All rows are **unexecuted** for both accepted device families and each selected
shipping localization. Recheck Apple's current capture specifications at capture;
no pixel dimensions or required-size inventory is frozen here.

| Shot | Future setup and visible state | Claim/candidate comparison and rejection condition |
| --- | --- | --- |
| S1: Draft library | Create two invented drafts; show `Your drafts`, local revision rows and complete evidence notice | Show the actual candidate UI with its limitations readable; reject invented catalog or recommendation content |
| S2: Edit local draft | Open a synthetic draft, change title/notes and show the actual unsaved state | No claim that the edit is already saved; reject a caption that contradicts status |
| S3: Saved draft/history | Save, load revisions and capture actual history/status | Confirm revisions belong to this draft and build; do not fabricate timestamps, totals or sync status |
| S4: Restore flow | Save a second revision, select the earlier one, confirm restore, capture the resulting new revision/status | Record before/after revision identities privately; reject if later history is missing or caption implies compatibility revalidation |

Keep uncropped originals, final asset hashes, capture time, device/model/display,
OS, locale, appearance/text-size settings, app version/build, signed-artifact hash
and source identity with each asset. Review cropping/overlays and all visible
status/system text; a simulator asset must be identified as such. A planned shot
or rendering fixture is not an actual signed-candidate screenshot. Capture failures,
clipping, wrong-device assets or stale-source assets fail readiness; fix and
recapture on the identified candidate, then repeat the comparison and record both
failed and recovery results. Screenshot dimensions alone do not prove accessibility.

## Answer collection; no submission answers selected

Use the current forms at qualification time, retain the exact question/answer
export or sanitized field record and applicability rationale, and route policy
interpretations to [#113](issue-113-policy.md). This collection is specific to
metadata evidence, not a replacement policy matrix. Keep private compliance and
account documents outside public Git/issue evidence.

| Area | Source facts available now | Evidence to collect before selecting answers | Current disposition |
| --- | --- | --- | --- |
| Privacy/data collection | Local draft content/history, app file protection, SceneStorage; no remote package/binary SDK declared in the six manifests; no app-wired network route observed | #101 inventory of the exact archive, built manifests/API report, actual destinations/payload categories, retention/deletion/backup and OS/provider behavior across supported journeys; compare in-app/public policy and every disclosure answer | Unknown final answers; do not select “Data Not Collected” from static inspection |
| Tracking/diagnostics/consent | [#24](../decisions/issue-24-accounts.md) disables advertising/tracking, optional analytics and remote diagnostic upload | Verify actual binary/dependencies/configuration and any OS/service diagnostic behavior; record applicable denial/revocation results without implying disabled flows were exercised | Selected source scope only; candidate and disclosure reconciliation pending |
| Age/content | Reachable app edits local user text; no app-wired AI generation, public sharing, browser or account flow observed | Answer each current content/capability/control question against all actual candidate surfaces, bundled/imported/shared content if later enabled, selected markets and resulting ratings; reviewer records rationale | No age/category/Kids answer or rating inferred |
| Accessibility | SwiftUI controls and some labels/identifiers exist; no completed common-task assessment supplied here | For iPhone and iPad, exercise launch, create/open/edit/save, duplicate, pagination, history/restore, delete/cancel, discard/cancel and errors with the proposed feature; retain VoiceOver/focus, text scaling, contrast, motion, keyboard/orientation and localization results as applicable | Every proposed label remains unverified; controls and screenshots are insufficient |
| Encryption | App uses OS file protection; other repository packages contain crypto/transport functionality outside the reachable app dependency graph | Inspect exact binary's cryptography/system use, intended territories and actual App Store Connect questionnaire; obtain authorized determination and any required documentation, then reconcile generated Info.plist | No exemption, legal conclusion or `ITSAppUsesNonExemptEncryption` value selected |

## Support, privacy URLs and review-access checklist

[Support #122's record](../acceptance/issue-122-support-intake.md) preserves its
accepted public API delivery/triage drill and independent receipt. Its confidential
intake and continuing responsibility gaps remain open; this preparation neither
replays nor expands that acceptance. [#101](issue-101-privacy.md) supplies historical
source/privacy preparation, not measured disclosure acceptance. The historical
[#113 matrix](issue-113-policy.md) retains its own date and evidence; use its named
receiving issues for policy/identity decisions, without treating old inventory
statements as a new scan of this source.

- [ ] Select the actual signed candidate: app record/bundle ID, version/build,
  archive and installed-artifact hashes, source commit/tree, toolchain/SDK,
  entitlements, dependencies/configuration, device/OS and supported locales.
  Source `0.1.0 (1)` and `invalid.pickyourai.localpreview` do not fill this gate.
- [ ] Record the authorized release/App Store receiver's actual acceptance and
  account role separately from GitHub ownership. Reviewer identity, seller/team,
  App Store Connect record and review contact remain unknown in this packet.
- [ ] Select support and privacy-policy destinations; record their exact URLs,
  content revisions, languages, responsible receiver and checked time. Privacy
  policy destination is absent from this inspected app; final public support URL
  is unselected. No endpoint is published or externally checked by this work.
- [ ] On the candidate, follow the easily accessible in-app privacy/support
  entry points and metadata links. Verify reachable content, redirects, mobile
  layout, no unintended authentication wall and an actual usable contact route.
  Reject broken/wrong/placeholder URLs; record failure, corrected content/link
  and successful recheck with the same candidate or a newly identified build.
- [ ] Reconcile policy content with #101's actual measured data/SDK behavior,
  local history/deletion/backup limits and voluntary public GitHub reporting.
  Do not describe public issue forms as confidential or promise a response rota.
- [ ] Generate the App Privacy Report from the candidate archive (Xcode
  Organizer, Generate Privacy Report) and record its required-reason API list.
  Inspect the archived app bundle for a top-level `PrivacyInfo.xcprivacy` and
  record whether it is present and what it declares. In source, the app links
  only PlannerUI and PlannerData (with PlannerCore); the only source manifest is
  in PlannerCatalog, which the app does not link. A missing or incomplete app
  manifest is a recorded failure, not an unasked question. Select no answer here.
- [ ] Draft review notes for the actual candidate. If still limited to local
  drafts, describe launch → New draft → edit → Save → Close/open → Load saved
  revisions → restore confirmation; use invented data and retain all limitations.
  Candidate reviewer must execute the sequence, including cancel/discard,
  duplication, delete confirmation and relevant storage error/recovery cases.
- [ ] Verify whether review requires credentials or a backend on that candidate.
  Source local editing has no login or provider setup; no demo account is invented.
  If scope changes, obtain authorized working review access through the approved
  private channel, record availability/expiry safely and repeat scope/privacy review.
- [ ] Compare every listing field, screenshot and age/privacy/accessibility/
  encryption answer with the same installed signed artifact. Record observed vs
  expected results, failures/recovery, sanitized evidence identities and exact
  receiving disposition before any submission readiness claim.

These are inputs to the existing
[Apple #117](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/117)
submission/review work. This file supplies no launch runbook, upload, review,
release operation or authority to perform one.

## Dated official reference check

Official Apple pages retrieved on **2026-11-18 UTC** for these preparation
boundaries; recheck current fields and applicability for the eventual candidate.
This does not replace #113's full selected-release review or assert SDK compliance.

| Primary reference | Narrow use in this preparation |
| --- | --- |
| [App information](https://developer.apple.com/help/app-store-connect/reference/app-information/app-information) and [platform version information](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information) | Distinguish draft name/subtitle, support/privacy destinations and private review contact fields |
| [Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) | Metadata must match actual experience; screenshots show app use; privacy policy needs metadata and accessible in-app placement |
| [Screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications) | Recheck actual supported-device asset requirements at capture, rather than freeze dimensions now |
| [Age rating](https://developer.apple.com/help/app-store-connect/manage-app-information/set-an-app-age-rating) | Use actual content/capability/control answers and retain resulting ratings; do not infer a number from “planner” |
| [Accessibility labels](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/overview-of-accessibility-nutrition-labels) | Feature representations require users to complete common tasks on the applicable devices |
| [App privacy](https://developer.apple.com/help/app-store-connect/manage-app-information/manage-app-privacy) | Collect the actual policy destination and reconcile disclosure answers; no final labels selected |
| [Export compliance](https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance) | OS cryptography still requires a determination; actual questions/territories and authorized review determine answers |

## Literal criterion disposition and qualification handoff

| Live #116 criterion | Prepared result / observed check | Failure/recovery | Receiving review / remaining gap |
| --- | --- | --- | --- |
| Store metadata accurately describes the shipping binary and available features. | Source/copy matrix manually compared with pinned app entry, project, view/model/store; only local draft intentions described | Candidate comparison unexecuted; any missing feature requires copy removal or a newly qualified candidate and repeat review | Open; authorized release/App Store review and actual shipping artifact absent |
| Compare screenshots, age/privacy/accessibility answers and support/privacy URLs with the actual candidate; broken URLs or advertised unshipped features fail readiness. | Shot-list, answer collection and explicit URL/review checklist prepared | All candidate checks and recovery cases unexecuted; planned rejection conditions are not observed failures | Open; actual captures, measured disclosures, accessible journeys, working destinations and signed-candidate comparison needed |
| The store metadata package and review-access checklist is linked with criterion results, exact versions, limitations and receiving-review disposition. | This new source-pinned draft records criterion results and limits | Source checks below cannot establish candidate or authoritative Apple channel state | Open; publication/link and exact-artifact receiving disposition pending, plus candidate evidence required by the issue |

Documentation verification: `git diff --check` and relative Markdown target/anchor
checks passed for this new file; manual source-claim and canonical-reference
review completed. The separate preparation evidence records command exits and
file/patch hashes. No prose-mirroring test suite was added. Swift and Xcode are
unavailable in this environment; no native build, simulator, physical-device,
network measurement, signed installation or store operation was run here.

To unblock source publication, an authorized signer must apply the reviewed patch
to the refreshed base, repeat documentation checks, create a signed commit and
obtain independent review under repository gates. No unsigned commit or empty PR
is a substitute. To qualify the later metadata package, supply the identified
signed candidate and #101 measured reconciliation, current #113 applicability and
#122 working-channel output; execute the capture/answer/access comparisons above,
retain failure/recovery evidence and obtain the authorized receiver's exact
artifact disposition. Then reconcile the literal criteria and authoritative Apple
channel/installed-version evidence. Source publication or review alone leaves
all three #116 acceptance criteria open.
