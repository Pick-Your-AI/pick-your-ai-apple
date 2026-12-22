# Themes, localization and units foundation

This is a library-and-copy slice of Apple
[#58](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/58). It builds on
the existing [exact decimal presentation](exact-decimal-presentation.md) and the
captured-date work in [`EVIDENCE_RENDERING.md`](../../Packages/PlannerUI/EVIDENCE_RENDERING.md).
It does not supply the screenshot matrix, VoiceOver results or the Apple UX and
accessibility receiving review that #58's acceptance criteria require.

## What this adds

| Subtask in #58 | Delivered here | Where |
| --- | --- | --- |
| Light/dark themes | `PlannerAppearance` (`system`, `light`, `dark`) with canonical stored values, a safe fallback to `system` for unknown values, and the `ColorScheme` each choice applies. | `Packages/PlannerUI/Sources/PlannerUI/PlannerPresentation.swift` |
| Localization and RTL foundations | `PlannerPresentationLocale` picks the English, German or Arabic table from the view's locale (others fall back to English) and derives the layout direction from the locale's language, so Hebrew or Persian still lay out right to left with English copy. `View.plannerPresentation(locale:appearance:)` applies locale, direction and appearance together. | same file |
| Units | Display labels for every `PriceMeter`, in all three tables. `rate(_:per:)` combines the exact localized amount, the unchanged currency code and the meter label as separate fields, with FSI/PDI isolation for RTL lines and a plain accessibility string. | same file, `Resources/*/PlannerPresentation.strings` |
| Decimal money | Reuses `ExactDecimalFormatter`: no rounding, grouping, currency symbol guessing or minor-unit policy. | `Packages/PlannerCore` (unchanged) |
| Dates | Reuses `EvidenceCaptureDate.presentation(locale:)` (proleptic Gregorian, time-zone independent). | unchanged |
| Pluralization | Plural rules from `.stringsdict` for counted notices, with counts in the locale's digits and grouping. English and German use one/other; Arabic uses zero, one, two, few, many and other. The draft library's two "unreadable … preserved" notices now use them, which fixes "1 unreadable drafts were preserved". | `Resources/*/PlannerPresentation.stringsdict`, `DraftLibraryView.swift` |
| Canonical IDs separate from labels | `LabeledIdentifier<ID>`: equality and hashing use only the ID; labels may repeat or look like IDs. `localizedOrder(_:locale:)` sorts by the locale's collation and keeps ties in their original order. | `Packages/PlannerCore/Sources/PlannerCore/LabeledIdentifier.swift` |

## Synthetic test matrix

| Case | Locales | Test |
| --- | --- | --- |
| Appearance values and fallback | n/a | `PlannerPresentationTests.testAppearanceKeepsCanonicalStoredValuesAndFollowsTheDeviceByDefault` |
| Copy language and layout direction | `en_US`, `de_DE`, `ar_EG`, `ar`, `he_IL`, `fa_IR`, `fr_FR`, `ja_JP` | `testCopyLanguageFallsBackToEnglishWhileDirectionFollowsTheLocale` |
| Every meter labelled, distinct, not a raw key | `en`, `de`, `ar` | `testEveryMeterHasAReviewedLabelInEachSupportedLanguage`, `testTablesMatchTheEnglishSourceCopy` |
| Decimal comma and Arabic digits in a rate; canonical meter, bytes and arithmetic unchanged | `en_US`, `de_DE`, `ar_EG@numbers=arab` | `testRateKeepsExactAmountCurrencyAndCanonicalMeterAcrossLocales` |
| Unsupported numbering system fails, another locale recovers | `en_US@numbers=roman`, `de_DE` | `testUnsupportedNumberingSystemsFailWithoutAGuessedRate` |
| One/other plurals and grouping | `en_US`, `de_DE` | `testEnglishAndGermanChooseSingularAndPluralForms` |
| All six Arabic plural categories (0, 1, 2, 3–10, 11–99, 100+) | `ar_EG` | `testArabicUsesAllSixPluralCategories` |
| Locale digits in counts; English forms for other languages | `ar_EG@numbers=arab`, `fr_FR` | `testCountsUseTheLocaleDigitsAndUnsupportedLanguagesFallBackToEnglishForms` |
| Every counted notice present in every table | `en`, `de`, `ar` | `testEveryCountedNoticeIsPresentInEachTable` |
| ID-only identity, repeated labels, collation order, stable ties, long and RTL labels | `de_DE`, `sv_SE`, `en_US`, `ar_EG`, `ar` | `LabeledIdentifierTests` in `PlannerCore` |

Reproduce with `swift test --package-path Packages/PlannerCore` and
`swift test --package-path Packages/PlannerUI` on macOS, then the repository's
iOS simulator jobs. These are library tests, not screenshots or VoiceOver
evidence.

## Still open under #58

- Where a person changes the appearance choice. The choice and the modifier exist.
  The planner shell from [#53](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/53)
  (merged in [PR #524](https://github.com/Pick-Your-AI/pick-your-ai-apple/pull/524))
  and the brand palette from [PR #476](https://github.com/Pick-Your-AI/pick-your-ai-apple/pull/476)
  are now on main, so a follow-up can place the setting in that shell.
- Localizing the rest of the app's copy (most screens still use English source
  strings) and any extra market or language launch, which stays conditional on
  [#129](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/129).
- The localization/theme/unit screenshot matrix on compact and large layouts with
  VoiceOver, accessibility text sizes, keyboard navigation, light/dark and Reduce
  Motion, and the Apple UX and accessibility receiving review.
- Native-speaker review of the Arabic copy, which is marked as needing it.
