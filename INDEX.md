# Pick Your AI — Apple/iOS Vocabulary Index

Source map for `Pick-Your-AI/pick-your-ai-apple` (`Refs #471`), grounded in the checked-in files on `main` and paired with [GLOSSARY.md](GLOSSARY.md), [llms.txt](llms.txt), and the draft hand-back in `Knowledge-Base` ([PR #47](https://github.com/Pick-Your-AI/Knowledge-Base/pull/47) / [Knowledge-Base#62](https://github.com/Pick-Your-AI/Knowledge-Base/issues/62)). This index locates where vocabulary, schemas, Swift types, cache/storage definitions, and governance rules live; it does not define terms itself or promote draft proposals into accepted policy.

## Verification against `main`

- `pick-your-ai-apple` contains Swift packages (`Packages/PlannerCore`, `Packages/PlannerData`, `Packages/PlannerTransfer`, `Packages/PlannerCatalog`, `Packages/PlannerUI`, `Packages/PlannerConformance`), the iOS/iPadOS SwiftUI app target (`App/`), local SQLite storage schemas (`Packages/PlannerData`), vendored frozen-v1 JSON schemas (`Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/`), and Python CI/security/conformance tooling (`tools/`).
- Canonical frozen-v1 contracts, compatibility rules, component schemas, and pricebook definitions remain owned by [Pick-Your-AI/pick-your-ai-research](https://github.com/Pick-Your-AI/pick-your-ai-research); this repository vendors verified copies pinned by [Packages/PlannerTransfer/source-manifest.json](Packages/PlannerTransfer/source-manifest.json) and [tools/conformance/contract-lock.json](tools/conformance/contract-lock.json).
- Upstream cross-repository consolidation and freeze governance live in [Pick-Your-AI/Knowledge-Base](https://github.com/Pick-Your-AI/Knowledge-Base) (`dictionary/terms.json`, `dictionary/upper.json`).

## Where vocabulary lives on `main`

### Repository scope, contributor vocabulary, and acceptance records

| Path | What lives here |
| --- | --- |
| [README.md](README.md) | Apple/iOS repository purpose, application scope, and delivery references. |
| [AGENTS.md](AGENTS.md) | Apple work-readiness labels, dependency rules, and delivery evidence stages. |
| [docs/REPOSITORY_SCOPE.md](docs/REPOSITORY_SCOPE.md) | Product and platform boundaries, tier scope, and frozen-v1 contract and evidence authorities. |
| [docs/decisions/issue-21-scope.md](docs/decisions/issue-21-scope.md) | Scope decision and core, conditional, and deferred Apple delivery slices. |
| [docs/decisions/issue-22-platform.md](docs/decisions/issue-22-platform.md) | Native platform, minimum OS, module boundaries, and SQLite storage decision. |
| [docs/decisions/issue-23-services.md](docs/decisions/issue-23-services.md) | Canonical shared services, Apple consumer boundaries, and service placement decisions. |
| [docs/acceptance/issues.json](docs/acceptance/issues.json) | Dated delivery issue map with project fields and criterion dispositions. |
| [docs/acceptance/issue-33-draft-snapshot-boundary.md](docs/acceptance/issue-33-draft-snapshot-boundary.md) | Receiving evidence for the transition from an editable draft to a frozen-v1 build snapshot. |
| [docs/acceptance/issue-38-source-use-matrix.md](docs/acceptance/issue-38-source-use-matrix.md) | Operation-specific source rights, production promotion, and authority references. |
| [SUPPORT.md](SUPPORT.md) | Public support and evidence-correction intake boundaries. |
| [.github/ISSUE_TEMPLATE/apple-evidence-correction.yml](.github/ISSUE_TEMPLATE/apple-evidence-correction.yml) | Public correction categories, source versions, claim evidence, and review requests. |
| [.github/ISSUE_TEMPLATE/apple-bug.yml](.github/ISSUE_TEMPLATE/apple-bug.yml) | Apple bug report vocabulary for device, app version, and reproduction. |

### Local copies of the canonical frozen-v1 wire schemas

| Path | What lives here |
| --- | --- |
| [Packages/PlannerTransfer/source-manifest.json](Packages/PlannerTransfer/source-manifest.json) | Upstream research revision, contract version, and SHA-256 pins for schemas and examples. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/common.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/common.schema.json) | Shared wire identifiers, versions, temporal values, exact decimals, and money. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/catalog-item.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/catalog-item.schema.json) | Catalog kinds, tiers, lifecycle and billing classes, per-kind specs, modalities, and hardware units. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/catalog-snapshot.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/catalog-snapshot.schema.json) | Catalog snapshot identity, revision, capture timestamp, and items. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/build.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/build.schema.json) | Build identity, lifecycle, objectives, and revision locks. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/selection.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/selection.schema.json) | Selection identity, catalog kind and version pin, role, enabled state, and settings. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/ruleset.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/ruleset.schema.json) | Ruleset revisions, expressions, operands, and rule metadata. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/dependency-graph.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/dependency-graph.schema.json) | Dependency graph edges, catalog kinds, relationships, and activation values. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/cost-estimate.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/cost-estimate.schema.json) | Estimate coverage, billing meters, methods, confidence, and item costs. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/resource-estimate.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/resource-estimate.schema.json) | Resource metrics, units, estimator identity, confidence, and source URI. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/quality-evaluation-run.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/quality-evaluation-run.schema.json) | Recorded evaluation status, build and suite pins, and measured thresholds. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/deployment-manifest.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/deployment-manifest.schema.json) | Manifest status, pinned build and deployment target, evidence references, and approvals. |

### Swift client domain and presentation types

| Path | What lives here |
| --- | --- |
| [Packages/PlannerCore/README.md](Packages/PlannerCore/README.md) | Client boundary semantics for decimals, pricebooks, compatibility reports, and evidence. |
| [Packages/PlannerCore/Sources/PlannerCore/ContractDecimal.swift](Packages/PlannerCore/Sources/PlannerCore/ContractDecimal.swift) | Exact decimal-string representation, comparison, and addition. |
| [Packages/PlannerCore/Sources/PlannerCore/Pricebook.swift](Packages/PlannerCore/Sources/PlannerCore/Pricebook.swift) | Frozen-v1 pricebook, rate provenance, meter, price type, and verification status. |
| [Packages/PlannerCore/Sources/PlannerCore/CostCoverage.swift](Packages/PlannerCore/Sources/PlannerCore/CostCoverage.swift) | Contract money, cost coverage, rate applicability, budget assessment, and typed unknown reasons. |
| [Packages/PlannerCore/Sources/PlannerCore/EvaluationReport.swift](Packages/PlannerCore/Sources/PlannerCore/EvaluationReport.swift) | Evaluation wire types, compatibility results, readiness, findings, severity, and evidence. |
| [Packages/PlannerCore/Sources/PlannerCore/EvidencePresentation.swift](Packages/PlannerCore/Sources/PlannerCore/EvidencePresentation.swift) | Evidence identity, original verification, inspection receipts, independent support, freshness, and presentation grade. |
| [Packages/PlannerCore/Sources/PlannerCore/SourceUsePolicy.swift](Packages/PlannerCore/Sources/PlannerCore/SourceUsePolicy.swift) | Source-use operations, rights dispositions, conditions, promotion receipts, and assessment. |
| [Packages/PlannerCore/Sources/PlannerCore/RuntimeConfiguration.swift](Packages/PlannerCore/Sources/PlannerCore/RuntimeConfiguration.swift) | Client and response data environments, contract version, and runtime identity. |
| [Packages/PlannerCore/Sources/PlannerCore/AnalysisStore.swift](Packages/PlannerCore/Sources/PlannerCore/AnalysisStore.swift) | Async analysis state, result identity, and unavailable reasons. |
| [Packages/PlannerCore/Sources/PlannerCore/DependencyInvalidation.swift](Packages/PlannerCore/Sources/PlannerCore/DependencyInvalidation.swift) | Dependency participation, activation, and stale-result propagation. |
| [Packages/PlannerTransfer/README.md](Packages/PlannerTransfer/README.md) | Frozen-v1 decoding boundaries, transfer semantics, and local projections. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/CatalogItem.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/CatalogItem.swift) | Catalog item and catalog-kind discriminator used by Apple. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/CatalogSnapshot.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/CatalogSnapshot.swift) | Immutable, versioned catalog envelope and ordered items. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Ruleset.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/Ruleset.swift) | Ruleset decoding and typed expressions and operands. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/DependencyGraph.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/DependencyGraph.swift) | Typed directed dependency graph, relationship labels, and activation. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/BuildTransfer.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/BuildTransfer.swift) | Frozen build snapshot, import preview and fork, and public export. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/BuildComparison.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/BuildComparison.swift) | Comparison of build identities, revisions, and selection or link changes. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/BuildConflictPreparation.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/BuildConflictPreparation.swift) | Private conflict pair, reviewed comparison, and candidate keep proposal. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/SharedBuildView.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/SharedBuildView.swift) | Read-only shared build pin, availability, and revision notices. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/CostEstimateRecord.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/CostEstimateRecord.swift) | Cost estimate record, item meters, coverage, method, and confidence. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/RecordedCostRateProvenance.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/RecordedCostRateProvenance.swift) | Local inspection of recorded cost-item rate references, pricebook identity, and provenance differences. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/ResourceEstimate.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/ResourceEstimate.swift) | External resource-estimate artifact, values, metrics, and source. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/QualityEvaluationRun.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/QualityEvaluationRun.swift) | Quality run status, comparators, measurements, suite selection, and evaluator version. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/HistoricalCostComparison.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/HistoricalCostComparison.swift) | Recorded cost comparison, coverage differences, and cautions. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/HistoricalQualityComparison.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/HistoricalQualityComparison.swift) | Recorded quality comparison, measurement pairing, and cautions. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/HistoricalResourceComparison.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/HistoricalResourceComparison.swift) | Recorded resource comparison, metric pairing, and cautions. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/DeploymentManifest.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/DeploymentManifest.swift) | Frozen deployment manifest, status, and pinned build and evidence identifiers. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/ProposedDeploymentPlan.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/ProposedDeploymentPlan.swift) | Local proposal binding a frozen manifest to the exact build and enabled deployment target. |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/T6QualityGuidance.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/T6QualityGuidance.swift) | Tier 6 guardrail and evaluation selections, reported records, cautions, and next steps. |
| [Packages/PlannerUI/Sources/PlannerUI/DraftLibraryModel.swift](Packages/PlannerUI/Sources/PlannerUI/DraftLibraryModel.swift) | Draft library, editing state, and storage interface used by the app. |
| [Packages/PlannerUI/EVIDENCE_RENDERING.md](Packages/PlannerUI/EVIDENCE_RENDERING.md) | Evidence grades, status and source actions, and accessible presentation wording. |
| [App/README.md](App/README.md) | Native local-preview boundary and terminology for build, simulator launch, and delivery tooling. |

### Local cache, storage schemas, and fixture data

| Path | What lives here |
| --- | --- |
| [Packages/PlannerCatalog/README.md](Packages/PlannerCatalog/README.md) | Synthetic-preview cache model, catalog and pricebook pins, activation, and currentness. |
| [Packages/PlannerCatalog/Sources/PlannerCatalog/CatalogCache.swift](Packages/PlannerCatalog/Sources/PlannerCatalog/CatalogCache.swift) | Retained catalog and pricebook pair, artifact identity, digest pins, and manifest. |
| [Packages/PlannerCatalog/Sources/PlannerCatalog/RulesetCache.swift](Packages/PlannerCatalog/Sources/PlannerCatalog/RulesetCache.swift) | Ruleset identity, digest pin, and cached ruleset state. |
| [Packages/PlannerCatalog/Sources/PlannerCatalog/OfflineReleaseStore.swift](Packages/PlannerCatalog/Sources/PlannerCatalog/OfflineReleaseStore.swift) | Local selection of a retained catalog and pricebook pair with a ruleset. |
| [Packages/PlannerData/README.md](Packages/PlannerData/README.md) | Transactional draft and immutable revision history semantics. |
| [Packages/PlannerData/Sources/PlannerData/DraftStore.swift](Packages/PlannerData/Sources/PlannerData/DraftStore.swift) | Draft API and SQLite schemas for drafts, revisions, and retired draft IDs. |
| [Packages/PlannerData/Sources/PlannerData/PendingBuildWriteStore.swift](Packages/PlannerData/Sources/PlannerData/PendingBuildWriteStore.swift) | Queue identity, generations and pending-write receipts, and SQLite schemas for queue sessions and writes. |
| [Packages/PlannerData/Tests/PlannerDataTests/Fixtures/migration-cases.json](Packages/PlannerData/Tests/PlannerDataTests/Fixtures/migration-cases.json) | Synthetic database migration cases, retired IDs, and draft versus snapshot dispositions. |
| [docs/validation/issue-31-fixture-inventory.md](docs/validation/issue-31-fixture-inventory.md) | Inventory and status of synthetic fixtures for the Apple catalog preview. |
| [tools/conformance/contract-lock.json](tools/conformance/contract-lock.json) | Pinned source and file identities for frozen contract inputs. |
| [Packages/PlannerConformance/Tests/PlannerConformanceTests/Fixtures/cross-client-v1.json](Packages/PlannerConformance/Tests/PlannerConformanceTests/Fixtures/cross-client-v1.json) | Pinned contract examples and synthetic counterexamples with expected cross-client dispositions. |
| [Packages/PlannerTransfer/Tests/PlannerTransferTests/Fixtures/catalog.json](Packages/PlannerTransfer/Tests/PlannerTransferTests/Fixtures/catalog.json) | Synthetic catalog examples with representative kinds and spec fields. |
| [Packages/PlannerTransfer/Tests/PlannerTransferTests/Fixtures/build.json](Packages/PlannerTransfer/Tests/PlannerTransferTests/Fixtures/build.json) | Synthetic build example with selections, links, and revision locks. |
| [Packages/PlannerTransfer/Tests/PlannerTransferTests/Fixtures/quality-evaluation-run.json](Packages/PlannerTransfer/Tests/PlannerTransferTests/Fixtures/quality-evaluation-run.json) | Synthetic quality run with measured metrics, comparators, thresholds, and optional notes. |

## Vocabulary foundation files

| Path | Purpose |
| --- | --- |
| [INDEX.md](INDEX.md) | This repository-local source and vocabulary map (`Refs #471`). |
| [GLOSSARY.md](GLOSSARY.md) | Draft mapping of Apple client and domain concepts and ambiguous labels to `Knowledge-Base` upper classes and `term.*` IDs (`Refs #472`). |
| [llms.txt](llms.txt) | Static AI-reader entry point citing pinned `Knowledge-Base` definitions, frozen-v1 authorities, untrusted-data inoculation (`data-quality#9`), and adversarial fixture candidates (`Refs #475`). |
| [.github/CODEOWNERS](.github/CODEOWNERS) | Existing repository review-routing rules (`#473` vocabulary-file coverage remains tracked separately). |
