# Usage scenario costs

[Apple #77](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/77) asks the planner to calculate costs from explicit usage scenarios. This slice adds the local calculation, shared vectors and a reconciliation check against the canonical cost-estimate record. It does not add service transport, UI or dated rate selection.

## What it does

`UsageScenario` (in `Sources/PlannerCore/UsageScenarioCost.swift`) holds one build revision, one pricebook, an explicit period in days, one currency, an optional region and the instant that rate windows are checked against. Each `UsageScenarioLine` names its selection, its price rate, its frozen-v1 meter and a quantity with an explicit unit and period basis:

| Meter | Accepted units | `per_day` basis |
| --- | --- | --- |
| `input_tokens_1m`, `output_tokens_1m`, `cached_input_tokens_1m`, `embedding_tokens_1m` | `tokens` (divided by 1,000,000), `million_tokens` | Yes |
| `request` | `requests` | Yes |
| `gpu_hour`, `cpu_hour` | `gpu_hours`, `cpu_hours` | Yes |
| `storage_gb_month`, `vector_gb_month` | `gb_months` | No |
| `agent_run` | `agent_runs` | Yes |
| `seat_month`, `license_month`, `one_time` | none | Left uncovered as unsupported |

A `per_day` quantity is multiplied by the scenario's period. Training is priced only through `gpu_hour` and `cpu_hour`, because frozen v1 has no token meter for training.

`ScenarioCostEstimate.calculate(_:pricebook:rounding:)` prices each line with exact decimal arithmetic (no `Double` and no `Foundation.Decimal`). Each line records:

- the exact product,
- the amount rounded under an explicit `ScenarioRounding` (scale 0 to 12, and `half_even`, `half_up`, `up` or `down`),
- the derivation text,
- the caller's assumptions,
- the rate's conditions and verification status.

The subtotal is the sum of rounded line amounts.

A line stays uncovered, and is never folded into a total, when:

- its meter is unsupported,
- the rate is missing or ambiguous,
- the rate's meter, currency or region differs,
- the evaluation instant is before `valid_from` or at or after `valid_until`.

Coverage is `complete` only when every line is priced and the scenario lists no unpriced selections. A `total` exists only then. `costSummary()` projects the result into `CostSummary`, so the existing budget checks stay truthful:

- expired rates give `expiredRates`,
- not-yet-valid rates give `unverifiedRates`,
- partial coverage gives `incompleteCoverage`,
- a period other than 30 days gives `unsupportedPeriod`.

## Reconciliation with the canonical record

`ScenarioCostReconciliation.reconcile(_:against:)` (in PlannerTransfer) compares a worked scenario with a decoded frozen-v1 `CostEstimateRecord` and names every difference. It checks:

- build, revision, pricebook, period and currency,
- each line's selection, rate, meter, quantity, unit price, amount, currency and assumptions,
- lines priced by the record that the scenario left uncovered,
- the record's own line sum and subtotal plus tax,
- subtotal, coverage and unpriced selections.

Equivalent decimal spellings such as `576` and `576.00` are not differences. The frozen research example reconciles with no differences.

## Shared vectors

`tools/conformance/scenario_cost_vectors.py` is an independent reference that uses Python's `decimal` module. It writes `Tests/PlannerCoreTests/Fixtures/scenario-cost-vectors.json`, which holds 29 cases. They cover:

- the canonical example,
- token, request, compute, storage, vector, agent-run and training lines,
- every rounding mode and tie,
- missing, ambiguous, expired, not-yet-valid, mismatched-currency, mismatched-region and unsupported-meter lines,
- partial coverage, budget results and input errors.

The Swift tests read the same file and must match it field by field.

```sh
python3 tools/conformance/scenario_cost_vectors.py --check
python3 -m unittest tools/conformance/tests/test_scenario_cost_vectors.py -v
swift test --package-path Packages/PlannerCore --filter UsageScenarioCostTests
swift test --package-path Packages/PlannerTransfer --filter ScenarioCostReconciliationTests
```

All synthetic vector rates are marked as not live prices.

## Not decided here

- **Rounding policy.** The approved rounding rule is a pricing policy decision. Callers pass the policy explicitly, and the vectors cover each mode.
- **Dated rate selection.** Choosing among dated rates belongs to [Apple #76](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/76). This slice only refuses a named rate outside its window.
- **Remaining work.** Canonical service parity on live estimates, service integration and UI presentation remain open. UI presentation is tracked in [Apple #78](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/78).
