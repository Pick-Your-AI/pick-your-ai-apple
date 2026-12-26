# Select applicable dated rates

`DatedRateSelector` picks the one rate that applies to a priced line from a supplied
frozen-v1 `Pricebook`. It answers [Apple #76](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/76):
every priced line identifies its rate and source conditions, missing rates stay
absent, and free or included claims need evidence. It reads no clock, performs no
network request and never converts currencies or calculates totals.

```swift
import PlannerCore

let pricebook = try Pricebook.decode(pricebookData)
let selector = DatedRateSelector(pricebook: pricebook)
let request = try RateSelectionRequest(
    selectionID: "sel.gpu",
    catalogItemID: "cat.gpu.synthetic", catalogItemVersion: "v1",
    meter: .gpuHour, region: "us-east", currency: "USD",
    evaluatedAt: "2026-12-16T00:00:00Z",
    evidenceCheckedOnOrAfter: "2026-11-01T00:00:00Z" // optional freshness cutoff
)
let selection = selector.select(request)
if let rate = selection.pricedRate {
    // rate.rate is the complete original PriceRate; selection.pricebookID and
    // selection.pricebookRevision name the exact pricebook it came from.
}
```

## Selection rules

A rate is considered when its `catalog_item_id` equals the request's. Each considered
rate then passes these checks in order; the first failure is recorded as its
`RateExclusionReason`:

| Check | Exclusion reason |
| --- | --- |
| `catalog_item_version` equals the requested version (exact UTF-8 bytes) | `other_item_version` |
| `meter` equals the requested meter | `other_meter` |
| `unit_price.currency` equals the requested currency | `other_currency` |
| A rate with a region needs a request with that exact region | `region_not_requested`, `other_region` |
| `valid_until`, when present, is not earlier than `valid_from` | `inverted_validity_window` |
| `valid_from <= evaluatedAt` | `not_yet_valid` |
| `evaluatedAt < valid_until` (open-ended when absent) | `expired` |

The window is half-open: `valid_from` is inclusive and `valid_until` is exclusive,
so back-to-back dated rates never overlap at the shared boundary. Instants are
compared exactly with integer arithmetic, offsets applied and fractional seconds
compared digit by digit.

Of the rates that pass, a rate recording exactly the requested region takes
precedence over a rate that records no region. Region-independent rates that lose
to a regional rate are listed as `superseded_by_regional_rate`. A request without
a region accepts only region-independent rates; a regional rate is never assumed
to apply everywhere.

| Outcome | Meaning |
| --- | --- |
| `selected` | Exactly one rate applies. `pricedRate` returns it with its position, region match and evidence observations. |
| `unsupportedFreeClaim` | Exactly one rate applies, but its unit price is zero without `verified` provenance and a source URI. The rate stays visible; `pricedRate` is `nil`, so the line is not priced as free or included. |
| `ambiguous` | Two or more rates apply at the same precedence, including identical duplicates. None is chosen. |
| `missing` | Nothing applies. The line stays unpriced and is never treated as zero. `missingBecauseExpired` tells an expired price apart from one that never existed. |

`excluded` lists every other rate for the requested item, in pricebook order, so a
reviewer can see why each one did not apply.

## Evidence observations

A selected rate keeps its reported provenance and adds observations; none of them
upgrades a label:

- `stale_evidence`: `checked_at` is before the request's `evidenceCheckedOnOrAfter`.
  With no cutoff supplied, freshness is not assessed.
- `provenance_not_verified`: the reported status is not `verified`.
- `source_uri_absent`: no source URI is recorded.

A nonzero `estimated` or `unverified` rate can still price a line; the observations
keep that visible. Only zero prices are held back, because a zero price claims that
a cost is free or included.

## Feeding a budget check

`select(_ requests:)` returns a `RateSelectionSet` whose `coverage`,
`rateApplicability` and `unpricedSelectionIDs` feed `CostSummary`. Applicability is
`current` only when every line has a priced rate with no stale evidence, `expired`
when any line is missing because its matching rates expired, and `unknown`
otherwise. `currencies` lists each requested currency; more than one means the lines
cannot be summed. An expired, unsupported, stale or missing rate therefore cannot
produce a satisfied budget.

## Limits

These rules are this client's reading of frozen v1, which does not say whether
`valid_until` is inclusive, how regions take precedence or what evidence a free rate
needs. If the canonical pricing service settles them differently, change this file,
the selector and the shared vectors together. The selector does not evaluate the
free-text `conditions` (it returns them unchanged), does not rank `list`, `contract`
and `estimate` rates against each other, and does not multiply usage by unit price.
Worked decimal line totals belong to [Apple #77](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/77).

## Validation

[DatedRateSelectionTests](Tests/PlannerCoreTests/DatedRateSelectionTests.swift) runs
26 shared cases from [dated-rate-selection-vectors.json](Tests/PlannerCoreTests/Fixtures/dated-rate-selection-vectors.json)
through the real `Pricebook.decode` reader and checks the full outcome, selected rate,
region match, observations and every exclusion. Focused tests cover expired,
future, regional and mixed-currency rates; exact item versions and Unicode spelling;
offset and fractional-second boundaries; duplicate and overlapping rates;
free-claim evidence; request validation; and budget truthfulness.

```sh
swift test --package-path Packages/PlannerCore --filter DatedRateSelectionTests
```
