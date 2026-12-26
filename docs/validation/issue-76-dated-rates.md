# #76: Dated rate selection vectors and pricebook provenance

This is the acceptance record for [Apple #76](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/76).
It links the produced output, the dated rate selection vectors, to each acceptance
criterion. The rules and API are in the
[PlannerCore selection guide](../../Packages/PlannerCore/DATED_RATE_SELECTION.md).

## Produced output

| Output | Location |
| --- | --- |
| Selector | [DatedRateSelection.swift](../../Packages/PlannerCore/Sources/PlannerCore/DatedRateSelection.swift) |
| Dated rate selection vectors (synthetic pricebook plus 26 cases) | [dated-rate-selection-vectors.json](../../Packages/PlannerCore/Tests/PlannerCoreTests/Fixtures/dated-rate-selection-vectors.json) |
| Tests | [DatedRateSelectionTests.swift](../../Packages/PlannerCore/Tests/PlannerCoreTests/DatedRateSelectionTests.swift) |

The vectors use fictional items, regions, prices and `example.com` source URIs. They
check selection rules only; they are not researched rates or live quotes.

## Criteria

| Criterion | Evidence |
| --- | --- |
| Every priced line identifies the applicable rate and source conditions | A selected line returns the complete original `PriceRate` (ID, item/version, meter, region, unit price, validity window, price type, ordered conditions, provenance), its pricebook position, the pricebook ID, revision and capture time, its region match and its evidence observations. Covered by `testPricedLineCarriesRateSourceConditionsAndPricebookIdentity` and every `selected` vector. |
| Resolve expired, regional and mixed-currency rates for an exact item version | Vectors `regional-current-rate`, `regional-rate-earlier-quarter`, `future-regional-rate-takes-over`, `only-expired-rates`, `region-independent-fallback`, `no-region-requested`, `regional-rate-in-other-currency`, `mixed-currency-not-converted`, `exact-item-version-v2` and the Unicode version pair. Boundary vectors cover inclusive `valid_from`, exclusive `valid_until`, time-zone offsets and fractional seconds. |
| Missing rates remain absent | `missing` and `ambiguous` outcomes have no priced rate; `testMissingRatesStayAbsentAndAreNeverZero` and the budget test show an expired or missing rate leaves coverage partial or applicability expired, never a zero line. |
| Free/included claims require evidence | `unevidenced-included-claim` and `testFreeOrIncludedClaimsRequireVerifiedSourcedEvidence`: a zero price prices the line only with `verified` provenance and a source URI. |
| Budget checks remain truthful | `testSelectionSetKeepsCoverageApplicabilityAndBudgetTruthful` feeds the set's coverage, applicability and unpriced IDs into `CostSummary.assessMonthlyBudget`; expired, stale and unsupported rates return typed unknowns. |
| Pricebook provenance linked with exact versions | Each selection carries the pricebook ID and revision. Frozen CostEstimate v1 still records no pricebook revision, as [COST_RATE_PROVENANCE.md](../../Packages/PlannerTransfer/COST_RATE_PROVENANCE.md) explains; this selector does not change that contract. |

## Decisions this record makes, for reviewers

Frozen v1 does not state these, so the selector chooses them explicitly and the
vectors pin them. Reviewers of pricing semantics should confirm or change them:

1. Validity windows are half-open: `valid_from` inclusive, `valid_until` exclusive.
2. An exact regional rate wins over a region-independent rate; a request without a
   region accepts only region-independent rates.
3. Two applicable rates at the same precedence are ambiguous, with no tie-break by
   price type or price.
4. A zero price needs `verified` provenance and a source URI to count as free.
5. Staleness is judged only against a cutoff the caller supplies.

## Remaining limits

Worked decimal line totals (usage times unit price) are [Apple #77](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/77)
and are not computed here. Free-text conditions are returned, not evaluated. No
App screen consumes the selector yet. Portable Swift package tests do not qualify
simulator, device or canonical-service parity. Execution results are in the
pull request's CI checks.
