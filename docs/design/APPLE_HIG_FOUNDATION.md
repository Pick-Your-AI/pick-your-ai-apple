# Apple Human Interface Guidelines & Design Resources Foundation

Checked against primary Apple sources on **2026-12-09**:
- [Apple Human Interface Guidelines (HIG)](https://developer.apple.com/design/human-interface-guidelines/)
- [Apple Design Resources (UI Kits, SF Symbols, Typography, Icon Composer)](https://developer.apple.com/design/resources/)
- [HIG — App Icons](https://developer.apple.com/design/human-interface-guidelines/app-icons)
- [HIG — Materials & Liquid Glass](https://developer.apple.com/design/human-interface-guidelines/materials)
- [HIG — Layout & Split Views](https://developer.apple.com/design/human-interface-guidelines/split-views)
- [HIG — Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)
- [HIG — Typography](https://developer.apple.com/design/human-interface-guidelines/typography)
- [HIG — Right to Left](https://developer.apple.com/design/human-interface-guidelines/right-to-left)

This document defines the repository-wide engineering and design rules aligning
`Pick-Your-AI/pick-your-ai-apple` with Apple's Human Interface Guidelines and
Design Resources while preserving the accepted [#22 platform ADR](../decisions/issue-22-platform.md),
[repository scope](../REPOSITORY_SCOPE.md), and [evidence rendering contract](../../Packages/PlannerUI/EVIDENCE_RENDERING.md).

---

## 1. Dual-SDK & Liquid Glass Compatibility Baseline

| Boundary | Selected configuration | HIG & engineering implication |
| --- | --- | --- |
| Deployment floor ([#22 ADR](../decisions/issue-22-platform.md)) | **iOS / iPadOS 17.0**, iPhone and adaptive iPad (`TARGETED_DEVICE_FAMILY = "1,2"`; Mac/watch/TV/visionOS disabled) | All runtime views use SwiftUI APIs available in iOS 17.0+ (and macOS 14.0+ for the `EvidenceHarness` rendering host). |
| Development & rendering pin ([`App/toolchain.json`](../../App/toolchain.json)) | **Xcode 16.4 (`16F6`)**, Swift 6 language mode | Package tests and `EvidenceHarness` macOS/simulator checks must compile cleanly without Xcode 26-only syntax unless guarded. |
| Submission & simulator pin ([`App/submission-sdk.json`](../../App/submission-sdk.json)) | **Xcode 26.3 (`17C529`)**, **iOS/iPadOS 26.2 SDK** | Standard SwiftUI containers (`NavigationSplitView`, `NavigationStack`, `List`, `Form`, `.toolbar`, `ContentUnavailableView`) automatically adopt **Liquid Glass** navigation bars, floating iPad sidebars, and dynamic refraction on iOS/iPadOS 26. |

**Core material rule:** Do not hand-roll custom faux-glass blur stacks or stack
translucent materials atop one another. Let native SwiftUI navigation, sidebar,
toolbar, and sheet containers render the functional Liquid Glass control layer
above standard system content backgrounds.

---

## 2. Design Resources, App Icons & Color System (`pick-your-ai-brand-kit` v1.0.0)

### App Icons & Apple Icon Composer
- Runtime icons live in [`App/Assets.xcassets/AppIcon.appiconset`](../../App/Assets.xcassets/AppIcon.appiconset/Contents.json) as three full-bleed `1024×1024` 8-bit opaque sRGB PNGs (no alpha channel, no pre-masked squircle corners) derived directly from [`Pick-Your-AI/pick-your-ai-brand-kit`](https://github.com/Pick-Your-AI/pick-your-ai-brand-kit) `logo/mark.svg` (`a53316ddb35572ca004598b862df6c9cc6bd7655`, Decision `0002`):
  - **Light (`AppIcon-Light.png`):** Full-bleed brand teal tile (`#0f766e` / `--color-brand`) with unmodified white `"P"` outline (`#ffffff` / `--color-on-brand`) and signature amber dot (`#fbbf24` / `--color-brand-dot`).
  - **Dark (`AppIcon-Dark.png`):** Dark navy background (`#080e16` / `navy.950`) framing the unmodified `#0f766e` rounded square tile (`824×824` safe zone) with white `"P"` outline and `#fbbf24` dot.
  - **Tinted (`AppIcon-Tinted.png`):** Pure `#000000` background with `#ffffff` monochrome `"P"` outline and dot per Apple's Tinted Home Screen luminance specification (`mark-mono-white` equivalent).
- Three vector SVG authoring layers (`01-Tile.svg`, `02-LetterP.svg`, `03-Dot.svg`) live in [`App/DesignResources/IconLayers/`](../../App/DesignResources/README.md) for direct import into **Apple Icon Composer** without inflating the compiled `.app` bundle.
- `INFOPLIST_KEY_CFBundleDisplayName` is set to `"Pick Your AI"` (12 characters, per [#22 ADR](../decisions/issue-22-platform.md)) so compact iPhone Home Screens do not truncate the label with an ellipsis.

### Semantic Color & High Contrast (`tokens/tokens.flat.json`)
- [`App/Assets.xcassets/AccentColor.colorset`](../../App/Assets.xcassets/AccentColor.colorset/Contents.json) uses exact `--color-accent` and WCAG AAA high-contrast tokens from `pick-your-ai-brand-kit`:
  - **Any (Light):** `#13775e` (`mint.700` / `--color-accent` light)
  - **High-Contrast Light:** `#0f5f45` (`green.800`)
  - **Dark:** `#69e5bd` (`mint.300` / `--color-accent` dark)
  - **High-Contrast Dark:** `#83eac0` (`green.200`)
- All semantic surfaces and status badges source [`PlannerBrandPalette`](../../Packages/PlannerUI/Sources/PlannerUI/PlannerDesignSystem.swift) (`tokens/tokens.flat.json` v1.0.0) alongside SwiftUI semantic typography hierarchy (`.primary`, `.secondary`).

---

## 3. Non-Color-Only Status & Domain Truth (`PlannerDesignSystem`)

Pick Your AI's shared contract rules require that **incomplete**, **unknown**,
and **incompatible/failed** remain distinct across every visual and assistive
path (`unknown` is never `pass`; missing price is never `0`).

[`PlannerDesignSystem.swift`](../../Packages/PlannerUI/Sources/PlannerUI/PlannerDesignSystem.swift) enforces Apple HIG's *Differentiate Without Color* and *Increased Contrast* guidelines using `PlannerBrandPalette` tokens from `pick-your-ai-brand-kit`:

| `PlannerStatusTone` | SF Symbol silhouette | Brand-kit token (Light / Dark) | Domain semantics |
| --- | --- | --- | --- |
| `.verified` | `checkmark.seal.fill` (seal) | `statusPass` (`#0f5f45` / `#83eac0`) | Independently verified evidence, reported `valid` / `pass`, durable local save |
| `.checked` | `info.circle.fill` (circle) | `statusInfo` (`#2b4f86` / `#91b8fa`) | Source-checked claim, informational finding, newer-version notice |
| `.incomplete` | `circle.dashed` (dashed ring) | `statusSkipped` (`#52716e` / `#b9c7cd`) | Unsaved draft changes, user-supplied uninspected input, `skipped` rule |
| `.unknown` | `questionmark.diamond.fill` (diamond) | `statusUnknown` (`#7a4d13` / `#f8d09d`) | Unverified/estimated evidence, missing observations, `indeterminate` / `unknown` compatibility or cost |
| `.warning` | `exclamationmark.triangle.fill` (triangle) | `statusUnknown` (`#7a4d13` / `#f8d09d`) | Warning severity, snapshot review notice, preserved unreadable/corrupt rows |
| `.critical` | `xmark.octagon.fill` (octagon) | `statusFail` (`#922f2a` / `#ffada6`) | `invalid` / `fail` compatibility, `error` severity, unavailable source, recheck required, failed write/conflict |

- **Distinct shapes:** All six tones use unique geometric silhouettes (enforced by `PlannerDesignSystemTests.testEveryStatusToneUsesDistinctGeometricSymbolSilhouette`). In `EvaluationFindingView`, `FindingSeverity` uses distinct outline symbols (`exclamationmark.octagon`, `exclamationmark.triangle`, `info.circle`) so **rule outcome** and **severity** never share identical iconography on the same card.
- **Assistive tree hygiene:** Decorative status icons carry `.accessibilityHidden(true)` alongside verbatim `Text` nodes so VoiceOver and `EvidenceRenderingTests` / XCUITest queries (`app.staticTexts[...]`) read exact logical text once without duplicate icon announcements.
- **Increased Contrast:** `PlannerNoticeBanner` and `.plannerSurfaceCard(tone:)` automatically render explicit high-contrast stroke borders whenever `@Environment(\.accessibilityDifferentiateWithoutColor)` or `@Environment(\.colorSchemeContrast) == .increased` is active.

---

## 4. Adaptive Layout, Navigation & Input Patterns

- **iPhone vs. iPad Adaptive Navigation (`#55`):**
  - On **compact horizontal size class** (iPhone, narrow iPad Slide Over / compact Split View), [`DraftLibraryView`](../../Packages/PlannerUI/Sources/PlannerUI/DraftLibraryView.swift) uses `NavigationStack` + modal `.sheet` with `.interactiveDismissDisabled(model.dirty || model.busy)`.
  - On **regular horizontal size class** (iPad landscape/portrait and macOS), `DraftLibraryView` uses `NavigationSplitView` with a persistent Drafts sidebar and trailing detail editor (or `ContentUnavailableView` selection prompt).
  - `@StateObject` model ownership and `.task` / `scenePhase` observers live above the size-class branch so resizing an iPad multitasking window between compact and regular layouts preserves unsaved keystrokes and selection identity without re-running startup loads.
  - Closing or dismissing a dirty compact sheet, as well as switching drafts, creating a draft, duplicating, or paging from the iPad sidebar while `model.dirty == true`, prompts the `"Discard unsaved changes?"` confirmation dialog and executes the requested action only if confirmed.
- **Empty, Busy & Error Recovery (`#57`):**
  - Launch storage failure in [`PlannerApp.swift`](../../App/PlannerApp.swift) presents `ContentUnavailableView` with a `"Try Again"` primary button and automatic retry when `scenePhase` becomes `.active` (never forcing users to swipe-kill the app after unlocking or freeing disk space).
  - Empty library pages present `ContentUnavailableView` with an immediate `"Create Draft"` action on page 0.
  - Active async storage operations surface a toolbar `ProgressView` with an accessibility label alongside `.disabled(model.busy)`.
- **Gestures, Touch Targets & Hardware Keyboards (`#20` Journey B, `#54`):**
  - Draft rows maintain at least a `44pt` hit target (`PlannerMetrics.minimumHitTarget`), support `.refreshable` pull-to-refresh, trailing `.swipeActions(allowsFullSwipe: false)` (`Delete`, `Duplicate`), and SF-Symbol `.contextMenu` actions.
  - Hardware keyboard shortcuts bind `⌘N` to `"New draft"` and `⌘S` to `"Save"`; iOS software keyboards get a `.keyboard`-placement `"Done"` button (`finishDraftEditing`) to dismiss focus cleanly from multiline `TextEditor` notes.

---

## 5. Typography, Dynamic Type & Right-to-Left Presentation

- **Dynamic Type & `@ScaledMetric`:** All text uses SwiftUI system text styles (`.title2`, `.headline`, `.body`, `.caption`, `.footnote`) with `.fixedSize(horizontal: false, vertical: true)` on multi-line cards and `@ScaledMetric` on container spacings and `TextEditor` minimum height (`160pt` base scaling with `.body`).
- **Tabular Numerals:** Revision counters, summary pass/fail/unknown/skipped counts, participant indices, and ISO dates apply `.monospacedDigit()` so digits align cleanly without horizontal jitter.
- **Bidirectional Text Isolation (`#58`):** [`ClaimEvidenceView`](../../Packages/PlannerUI/Sources/PlannerUI/ClaimEvidenceView.swift) wraps displayed values in Unicode First Strong Isolate / Pop Directional Isolate (`U+2068`…`U+2069`, per Unicode UAX #9) so punctuation-heavy identifiers (such as `method:%@` or `receipt:**literal**`) do not visually reorder beside Arabic RTL labels, while passing clean logical strings to `.accessibilityLabel`.
- **Motion (`#54`):** Avoid non-essential motion; respect `@Environment(\.accessibilityReduceMotion)` for any transition introduced in future views.

---

## 6. Evidence Boundary & Remaining Qualification Gates

Per [`AGENTS.md`](../../AGENTS.md) and [`CONTRIBUTING.md`](../../CONTRIBUTING.md), source alignment with Apple HIG does **not** substitute for downstream execution gates:

| Stage | Status in this slice | Remaining qualification gate |
| --- | --- | --- |
| Source, Asset Catalog & Design Token structure | Implemented in `App/` and `Packages/PlannerUI/` | Normal PR review and hosted macOS CI |
| Portable Python & contract/acceptance guards | Verifiable locally via `unittest` suites | Hosted CI confirmation on PR |
| Native Xcode 16.4 (`EvidenceHarness`) & Xcode 26.3 (`Planner.app` + `PlannerUITests`) | Pending hosted macOS CI run on PR push (`Xcode.app` is not installed on this workstation) | [`native-ui.yml`](../../.github/workflows/native-ui.yml) and [`submission-sdk.yml`](../../.github/workflows/submission-sdk.yml) |
| Complete end-to-end UX journey, physical-device VoiceOver & large-text audit | Open under [#53](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/53)–[#58](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/58) and [#105](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/105) | Physical iPhone/iPad assistive-technology recordings and receiving UX/accessibility review |
| App Store screenshots, Accessibility Nutrition Labels & signed binary metadata | Open under [#113](../validation/issue-113-policy.md), [#114](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/114), and [#116](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/116) | Signed release candidate, verified Developer Team, and device-audited feature claims |
