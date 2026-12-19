# Finding explanations and setting links

Related work package: [Apple #72](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/72),
Apple/iOS 09.03, "Explain findings and possible fixes". This builds on the
read-only explanation slice recorded in
[issue-72-finding-explanations.md](issue-72-finding-explanations.md) (#419).

## What changed

`PlannerCore` gains `FindingExplanationSet`, a pure projection of one validated
`EvaluationReport`. For every finding it keeps, side by side and unchanged:

| Part | Source | Rule |
| --- | --- | --- |
| Attention | Reported outcome only | fail: a corrective step is needed; unknown: missing input is needed; pass: nothing to correct; skipped: not evaluated. Severity and evidence presence never change it. |
| Severity | Reported severity | Shown separately from attention. |
| Missing evidence | `evidence` presence | Absent, empty or supplied, as before. |
| Cause | Reported message | Verbatim. |
| Next step | Reported remediation | Nonblank text is kept verbatim. Omitted, empty or whitespace-only text is "not described"; no fix is inferred. |
| Versions | Report ruleset ID and version, evidence source versions | Verbatim. |
| Participants | `selection_ids` in reported order | Resolved only against settings the caller supplies. |

The caller supplies `FindingSettingsContext`: the build ID, the build revision and
the settings it currently shows. Participant links follow three rules:

1. No settings supplied: no link is offered and the report says why.
2. The report's build and revision match exactly: a participant that names a
   supplied setting offers one link to that setting; one that does not says it is
   not a setting in the current build and offers no link.
3. Any other build or revision (a newer edit, or an older result arriving out of
   order): every link is withheld and the report names both revisions.

IDs are compared byte for byte, so canonically equivalent spellings stay distinct.
A link carries the exact build and revision, so its receiver can refuse a link from
another revision. Opening a setting moves to it and never changes it.

`EvaluationReportView` keeps `init(report:)` and adds
`init(report:settings:openSetting:)`. It shows the attention line under severity,
a count of findings that need action, the link availability, an "Open setting"
button per resolvable participant with a VoiceOver hint, and a "Findings needing
attention" accessibility rotor that moves VoiceOver between fail and unknown
findings. All earlier text is unchanged.

## Tests

- `FindingExplanationTests` (Core, 7 methods): all 32 accepted shared vectors keep
  outcome, severity, evidence, cause, rule and versions, and map attention only from
  outcome; reported remediation stays verbatim and blank remediation is never
  replaced; links resolve only for the exact revision; newer, older and other-build
  results and a missing context withhold every link without hiding the finding;
  empty participant lists offer nothing; the context rejects blank, duplicate and
  invalid input.
- `EvidenceRenderingTests.testFindingParticipantOpensItsExactCurrentSettingAndStaleResultsOfferNoLink`
  (native macOS UI automation, seventh method): the current scenario shows the
  attention line and offers only the resolvable link, pressing it opens exactly
  `sel_z_limit` at revision 7 in the synthetic settings pane, and the newer-revision
  scenario offers no link and shows the withheld notice. The receipt qualifier now
  requires all seven methods, and a six-method receipt cannot qualify.

## Limits

UI automation reads the accessibility tree; it does not run VoiceOver. The rotor
has no automated VoiceOver check, and no simulator or device VoiceOver session is
recorded here. The synthetic pane records which setting a link opened; moving
VoiceOver focus there is left to the production settings screen. The production app has no
build-settings editor on main yet, so no production screen passes
`openSetting`; the synthetic pane stands in for it. Prerequisites
[#56](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/56) and
[#70](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/70) still govern
input/conflict labels and approved policy parity; this change does not claim them.
CI results for this change are recorded on its pull request.
