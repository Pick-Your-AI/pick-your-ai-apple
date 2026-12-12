# Bounded iPhone demo smoke path for the current local preview

This record scopes what the Apple app on `main` can show if someone asks for
an iPhone segment in the event demo prepared under
[Pick-Your-AI/pick-your-ai-website#359](https://github.com/Pick-Your-AI/pick-your-ai-website/issues/359).
That issue owns the demo script, claim/evidence table, and the
mobile-browser rehearsal for the website. This record does not add the native app
to that demo or approve any wording for it. It gives the smallest native path
that matches the app's actual behavior, and states which evidence tier each step needs.

## What the current app is

The app is the unsigned local preview described in [App/README.md](../../App/README.md):
display name `Pick Your AI Local`, version 0.1.0 / build 1, bundle ID
`invalid.pickyourai.localpreview`, iPhone and adaptive iPad, iOS 17.0 minimum.
It composes `PlannerUI`'s draft library with `PlannerData`'s local SQLite store.
It has no catalog, compatibility evaluation, pricing, export, account or service
connection. Both app build configurations set `CODE_SIGNING_ALLOWED = NO`.

The visible notices state those limits on the screen. A demo must not claim
more than they say. Compatibility and pricing are unknown, and a saved note is not
a validated build.

## Overlap with existing work

| Work | Relationship to this path |
| --- | --- |
| [#211](https://github.com/Pick-Your-AI/pick-your-ai-apple/pull/211) (draft) `App/UI_JOURNEY.md`, catalog browser and XCUITest journeys | Owns the automated simulator notes and synthetic catalog journeys. When it merges, its journey supersedes the manual simulator steps below. Do not build a competing UI test. |
| [#240](https://github.com/Pick-Your-AI/pick-your-ai-apple/pull/240), [#273](https://github.com/Pick-Your-AI/pick-your-ai-apple/pull/273), [#184](https://github.com/Pick-Your-AI/pick-your-ai-apple/pull/184) | Own catalog details, source links and Files workflows. Not on `main`, so they are not part of this path. |
| [#107 lifecycle matrix](issue-107-device-lifecycle-matrix.md) | Owns installed-app lifecycle, minimum-OS and physical-device qualification rows. This path adds no row result. |
| [#31 fixture inventory](issue-31-fixture-inventory.md) | Owns synthetic fixture labeling. The current app shows no fixture, so this path uses only text the operator types. |
| [#116](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/116), [#117](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/117), [#113 policy](issue-113-policy.md) | Own store listing, launch readiness and current Apple submission requirements. |

## Evidence tiers

Keep each tier's result separate. A pass in one tier does not imply a pass in another.

| Tier | Where | What it can establish | What it cannot establish |
| --- | --- | --- | --- |
| 1. Linux host | Any checkout with Python 3 | The anchors in this record still match the Swift source, and the project still disables signing for the reserved bundle ID | That the app compiles, launches or behaves as described |
| 2. macOS simulator | The existing `native-ui` workflow and a separate manual rehearsal with the pinned simulator toolchain | The workflow checks unsigned build and launch/terminate. The rehearsal observes the steps below. | Physical-device, minimum-OS 17, accessibility or store behavior |
| 3. Physical iPhone | Not available | Nothing at present: the reserved bundle ID with signing disabled cannot be installed on a device | Any demo claim that the app runs on an iPhone |
| 4. TestFlight / App Store | Not authorized | Nothing | Availability, approval or release |

### Tier 1: Linux host check

```sh
python3 -m unittest discover -s App/scripts/tests -p 'test_iphone_demo_smoke.py' -v
```

This guard reads only checked-in files. It fails if an anchor below no longer
appears in the app's Swift source, or if either app configuration enables signing
or changes the reserved bundle ID. In either case, update this record in the same change.
The [submission SDK workflow](../../.github/workflows/submission-sdk.yml) discovers
this test when its macOS verification job runs. Use the command above for a focused
Linux result and follow the applicable [contributor gates](../../CONTRIBUTING.md).

### Tier 2: simulator run

Use the [native UI workflow](../../.github/workflows/native-ui.yml) for the automated
unsigned build and launch checks. The [launch-smoke runner](../../App/scripts/simulator-smoke.py)
terminates the app and deletes the simulator it created. Record that run's result separately
from the manual rehearsal.

For the rehearsal, follow the [local SDK verification](submission-sdk.md#local-reproduction-and-negative-checks)
with the [simulator Xcode pin](../../App/submission-toolchain.json) and
[SDK pin](../../App/submission-sdk.json). After verification succeeds, use the verified
`DEVELOPER_DIR` for the workflow's unsigned Debug simulator build. Create and boot a
separate fresh iPhone simulator on a runtime supported by that Xcode. Install and open the built
`.build/native/Build/Products/Debug-iphonesimulator/Planner.app` there, then perform the
steps below by hand. Record the source commit, Xcode version and build, SDK version,
simulator runtime and device type, and the result and screenshot for each step.

## Smoke steps and on-screen anchors

Use only synthetic text. For example, name the draft `Demo stack notes` and use
`First rehearsal note` and `Second rehearsal note` as the two saved note texts.
Keep real customer, account and workload data out of the rehearsal.
The editor's compatibility and pricing notice remains visible before and after saving.

| Step | Action | Expected anchor |
| --- | --- | --- |
| 1 | Launch the app | `Your drafts` |
| 2 | Read the library notice aloud as the scope statement | `Local drafts only. Compatibility is unknown. Pricing is unknown. No evaluation or service connection is available.` |
| 3 | Tap New draft; the editor opens on the new `Untitled draft` | `Edit local draft` |
| 4 | Enter the synthetic name and first rehearsal note | `Unsaved changes` |
| 5 | Tap Save and wait for the save status to update | `Saved locally` |
| 6 | Replace the first note with the second. Tap Save, wait for `Saved locally`, then tap Load saved revisions. Check that the two edited saves appear ahead of the initial empty revision and record their revision numbers. | `Local revision` |
| 7 | Tap Restore revision for the first edited save recorded in step 6. Capture the confirmation dialog with its Restore revision button visible, then tap that button. | `Restore revision` |
| 8 | Check that the first note reappears. Close and reopen the draft, confirm the note is still present and load history again. Check that the latest entry names the first edited save as its source and both edited saves remain. | `Restored from local revision` |

The path stops there. It does not cover duplication, deletion, pagination,
background/termination, corrupt data, Dynamic Type, VoiceOver or iPad layouts.

## Claims

| May be said after a passing manual rehearsal on the exact demo build | Must not be said |
| --- | --- |
| A local, unsigned iOS preview saves draft notes with revision history on a simulator | That it runs on an iPhone, is in TestFlight or is on the App Store |
| Compatibility and pricing are shown as unknown | Any compatibility result, price or estimate |
| | That the app uses the catalog, real data or a shared service |

## Gates that stay open

- A physical-iPhone run needs an accepted production or development application
  identity, a Developer Team, and signing/provisioning set up by someone with that
  authority. None is granted by the repository scope, and this record does not choose one.
- Whether the native app appears in the event demo at all is a decision for the
  #359 owner and the receiving reviewer. It is not decided here.
- A dedicated Linux job for this guard would require ordinary
  [native-scope](native-scope.md) workflow review.
