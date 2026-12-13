# Apple vocabulary index

Use this index to find the schemas, types, and records that define terms in the
Apple client. The [repository scope](REPOSITORY_SCOPE.md) identifies the
upstream authorities for frozen v1 and the Apple delivery boundaries.

## Wire contracts and Swift types

- The [bundled frozen-v1 schemas](../Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/)
  define fields and allowed values for catalog items and snapshots, builds and
  selections, rulesets and dependency graphs, estimates, quality runs, and
  deployment manifests. The [transfer source manifest](../Packages/PlannerTransfer/source-manifest.json)
  records the upstream revision and file hashes for its listed inputs.
- [CatalogItem.swift](../Packages/PlannerTransfer/Sources/PlannerTransfer/CatalogItem.swift)
  defines the typed catalog kind discriminator. [OfflineReleaseStore.swift](../Packages/PlannerCatalog/Sources/PlannerCatalog/OfflineReleaseStore.swift)
  defines the local selection of a catalog and pricebook pair and a ruleset.
- [BuildTransfer.swift](../Packages/PlannerTransfer/Sources/PlannerTransfer/BuildTransfer.swift)
  defines build snapshots and the draft-to-snapshot transition.
  [Pricebook.swift](../Packages/PlannerCore/Sources/PlannerCore/Pricebook.swift)
  defines rate terms and billing meters, and [CostCoverage.swift](../Packages/PlannerCore/Sources/PlannerCore/CostCoverage.swift)
  defines cost coverage and budget assessments.
- [EvaluationReport.swift](../Packages/PlannerCore/Sources/PlannerCore/EvaluationReport.swift)
  defines compatibility results, readiness, and finding outcomes.
  [EvidencePresentation.swift](../Packages/PlannerCore/Sources/PlannerCore/EvidencePresentation.swift)
  defines evidence grades and freshness. [SourceUsePolicy.swift](../Packages/PlannerCore/Sources/PlannerCore/SourceUsePolicy.swift)
  defines source-use operations, rights dispositions, and promotion receipts.
- The [evidence-rendering guide](../Packages/PlannerUI/EVIDENCE_RENDERING.md)
  describes visible grade labels, source actions, and accessibility wording.

## Local storage and test data

- [DraftStore.swift](../Packages/PlannerData/Sources/PlannerData/DraftStore.swift)
  declares the SQLite `drafts`, `revisions`, and `retired_drafts` tables.
  [PendingBuildWriteStore.swift](../Packages/PlannerData/Sources/PlannerData/PendingBuildWriteStore.swift)
  declares `queue_session` and `queue_writes` and defines pending write states.
- The synthetic [cross-client conformance fixture](../Packages/PlannerConformance/Tests/PlannerConformanceTests/Fixtures/cross-client-v1.json)
  shows wire payloads and their expected validation results. The synthetic
  [migration cases](../Packages/PlannerData/Tests/PlannerDataTests/Fixtures/migration-cases.json)
  show storage migration scenarios and expected outcomes.

## Delivery and correction

- [Contributor instructions](../AGENTS.md) record project readiness vocabulary
  and delivery evidence stages.
- The [Apple evidence correction form](../.github/ISSUE_TEMPLATE/apple-evidence-correction.yml)
  lists public correction categories and the fields used to describe an affected claim.
