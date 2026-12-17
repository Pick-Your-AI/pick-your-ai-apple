# Apple #53: Information architecture and interaction prototype

Status: **implemented interaction prototype, not a reviewed prototype or usability finding**. Prepared 2026-12-16 UTC for [Apple #53](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/53), planning coordinate IOS-06.01. It builds on the [#20 guest journey map](issue-20-journey-map.md) and the accepted [#22 platform ADR](../decisions/issue-22-platform.md). No participant sessions, usability review, VoiceOver pass, device run or receiving review has taken place; those criteria stay open below.

## What the prototype adds

The app opens a planner shell (`PlannerRootView`) instead of the bare draft list. One navigation state (`PlannerNavigationState`) and one editor model (`DraftLibraryModel`) back every layout.

| Section | Purpose in the journey | State in this build |
| --- | --- | --- |
| Build | Discover the planner, start or resume a stack, edit its parts list and notes, look back at saved revisions, then review before sharing | Working local editor. Revision history pages saved revisions and restores one after confirmation, with the same guards as before. Review before sharing explains what a share would include; nothing is published |
| Catalog | Look for parts while a stack stays active | Labelled placeholder with one component-details screen. No catalog data is shown |
| Compare | Weigh options for the active stack | Labelled placeholder with one comparison-result screen. No result is calculated |
| Library | Keep, reopen, duplicate and delete saved stacks | Existing draft library; opening a draft makes it the active stack in Build. While the active stack has unsaved changes, opening, adding, duplicating, deleting and paging are disabled and one line asks the user to save or close the stack first |

Layouts:

- **Compact width (iPhone):** a tab bar with Build, Catalog, Compare and Library. Each tab has its own navigation stack.
- **Regular width (iPad, large windows, macOS test host):** a sidebar with the same four sections and the same detail screens.

Both layouts read the same state, so a size-class change keeps the section, each section's path and the active stack.

## Keeping the stack while moving around

- Moving between sections never changes the active stack, its unsaved input or another section's path.
- The stack editor sits in Build, not in a modal sheet, so a user can leave an unsaved parts list, look at Catalog or Compare, and come back to the same text.
- Outside Build, a bar names the active stack, says in words whether it has unsaved changes, and offers **Return to stack**. One tap returns to Build at the stack's own screen. Catalog and Compare keep their places for the next visit.
- Opening a different draft makes it the active stack and drops a share review or revision history that belonged to the previous one. Closing or deleting the stack removes the bar.
- Scene storage keeps the section, the paths and the active stack's identity, not its name or any other unsaved input. After a relaunch the stack reopens at its **last saved revision** and takes its name from that record: unsaved input is never claimed to survive termination, which matches the #20 interruption promise (A05). If the stack was deleted meanwhile (for example from another iPad window), the stack is dropped and the notice says the draft is no longer on this device. Unreadable or newer-format stored state falls back to the default shell.

## Mapping to the #20 journeys

| #20 step | Where it happens in the prototype |
| --- | --- |
| A1 / B1 Enter | Build with no stack: scope text, the evidence notice, Start a new stack, Open a saved stack |
| A2–A3 Frame and assemble | Build: stack name, parts list and notes. Catalog marks where part selection attaches |
| A4 / B2 Inspect and compare | Compare marks where comparison attaches; the stack bar keeps the stack in view |
| A5 / B3 Interrupt | Leaving Build for another section keeps unsaved input in memory; leaving the app saves on backgrounding, as before |
| A6 / B4 Return | Return to stack; relaunch restores section, paths and the saved stack |
| A7 / B6 Review and share | Build → Review before sharing. Publishing stays with [#48](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/48) |
| A8 Revisit | Not covered: needs a share service |

## Criterion results

| Criterion | Result | Evidence |
| --- | --- | --- |
| Prototype builder/catalog/compare/library navigation | Implemented, unreviewed | `PlannerRootView.swift`, `PlannerNavigation.swift` |
| Preserve parts-list context and one-tap return to current stack | Implemented and unit-tested, unreviewed on device | `PlannerNavigationTests`, including `testReturningFromComparisonKeepsTheSameStackAndUnsavedInput` and `testEditorInputSurvivesATripToCompare` |
| Discovery through sharing on compact and large layouts; returning from comparison finds the same parts list and incomplete draft | Model behavior tested; on-screen behavior **unverified** | Unit tests cover the state. No simulator UI journey or screenshot exists for this change; the simulator job only launches the app |
| Validate flow comprehension with authorized usability review | **Not started** | Needs an authorized reviewer and session plan |
| VoiceOver, accessibility text sizes, keyboard navigation, light/dark mode, Reduce Motion | **Unverified** | No manual inspection recorded. The bar states unsaved changes in words, not colour alone, and uses system controls and colours |
| Reviewed prototype and journey findings linked with versions, limitations and receiving-review disposition | **Open** | Requires the Apple UX and accessibility reviewers named in the issue triage |

## Limitations and boundaries

- Catalog and Compare contain no catalog, compatibility, pricing or comparison data. Their placeholder screens say so. [#59](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/59), [#61](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/61) and the comparison work attach their screens to these sections through `PlannerRoute`.
- "Parts list" is the existing notes field. Structured component selection belongs to the builder and picker issues.
- Sharing is a review screen only. No export, link or service call exists.
- Multiple windows are not handled specially; each scene keeps its own navigation state.
- Library actions wait for a clean stack rather than offering to save or discard from Library. Whether that extra step is acceptable is a question for the usability review.
- No keyboard shortcuts were added. Keyboard navigation relies on system tab bar, sidebar and button behavior and has not been checked.
- No frozen v1 contract, schema or service boundary changes.
