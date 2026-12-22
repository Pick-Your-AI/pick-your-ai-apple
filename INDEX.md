# Apple client vocabulary index

Source inventory for [#471](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/471), grounded in `origin/main` and cross-checked against the [organization dictionary](https://github.com/Pick-Your-AI/Knowledge-Base/tree/main/dictionary). This file points to where terms are defined; it never defines terms itself. The cross-repository hand-back target is `Knowledge-Base/vocab/pick-your-ai-apple.yaml`.

## Governance, scope, and intake

| Path | What is defined here |
| --- | --- |
| [README.md](README.md) | Repository purpose, client overview, and top-level boundaries |
| [AGENTS.md](AGENTS.md) | Contributor workflow, Project status labels (`Needs owner`, `Needs input`, `Awaiting decision`, `Blocked`, `Ready`), and brand rules |
| [CONTRIBUTING.md](CONTRIBUTING.md) | Contribution, review, and routing-decision conventions |
| [SUPPORT.md](SUPPORT.md) | Support scope and intake channels |
| [docs/REPOSITORY_SCOPE.md](docs/REPOSITORY_SCOPE.md) | Frozen v1 scope, optional `T3`–`T5` boundaries, `T6` core quality tier, `synthetic` vs product evidence, and `unknown` tri-state rule |
| [.github/CODEOWNERS](.github/CODEOWNERS) | Repository code ownership rules |
| [.github/ISSUE_TEMPLATE/apple-bug.yml](.github/ISSUE_TEMPLATE/apple-bug.yml) | Structured Apple bug intake fields |
| [.github/ISSUE_TEMPLATE/apple-evidence-correction.yml](.github/ISSUE_TEMPLATE/apple-evidence-correction.yml) | Public form for claim, price, and evidence-presentation corrections |

## Frozen contract locks and vendored schemas

| Path | What is defined here |
| --- | --- |
| [tools/conformance/contract-lock.json](tools/conformance/contract-lock.json) | Pinned Research `1.0.0` contract source revision and `IMPORT_MANIFEST.json` SHA-256 |
| [tools/conformance/cross-client-lock.json](tools/conformance/cross-client-lock.json) | Cross-client wire corpus lock metadata |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/common.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/common.schema.json) | Shared frozen-v1 schema primitives |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/catalog-item.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/catalog-item.schema.json) | Frozen-v1 `CatalogItem` schema (`tier`, `status`, `billing_class`, `spec` units, modality, auth, deployment enums) |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/catalog-snapshot.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/catalog-snapshot.schema.json) | Frozen-v1 `CatalogSnapshot` schema |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/build.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/build.schema.json) | Frozen-v1 user build schema |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/selection.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/selection.schema.json) | Frozen-v1 build selection schema |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/ruleset.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/ruleset.schema.json) | Frozen-v1 compatibility ruleset schema |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/dependency-graph.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/dependency-graph.schema.json) | Frozen-v1 dependency graph schema |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/cost-estimate.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/cost-estimate.schema.json) | Frozen-v1 cost estimate schema (`CostEstimateMeter`, `CostEstimateCoverage`) |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/resource-estimate.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/resource-estimate.schema.json) | Frozen-v1 resource estimate schema (`estimated_required_vram_gb`, `estimated_tokens_per_second`, `estimated_gpu_hours`) |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/quality-evaluation-run.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/quality-evaluation-run.schema.json) | Frozen-v1 quality evaluation run schema |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/deployment-manifest.schema.json](Packages/PlannerTransfer/Sources/PlannerTransfer/Resources/deployment-manifest.schema.json) | Frozen-v1 deployment manifest schema |

## Swift domain types and enumerations

| Path | What is defined here |
| --- | --- |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/CatalogItem.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/CatalogItem.swift) | `CatalogKind` (29 frozen-v1 kinds) and `CatalogItem` decode boundary |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/CatalogSnapshot.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/CatalogSnapshot.swift) | `CatalogSnapshot` versioned catalog set |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/Ruleset.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/Ruleset.swift) | `Ruleset` schema-pinned rule container |
| [Packages/PlannerCore/Sources/PlannerCore/Pricebook.swift](Packages/PlannerCore/Sources/PlannerCore/Pricebook.swift) | `PriceMeter`, `PriceType`, `PriceVerification`, `PriceRate`, `PriceProvenance`, and `Pricebook` |
| [Packages/PlannerCore/Sources/PlannerCore/CostCoverage.swift](Packages/PlannerCore/Sources/PlannerCore/CostCoverage.swift) | `ContractMoney`, `CostCoverage`, `RateApplicability`, `BudgetAssessment`, `BudgetUnknownReason`, and `CostSummary` |
| [Packages/PlannerCore/Sources/PlannerCore/ContractDecimal.swift](Packages/PlannerCore/Sources/PlannerCore/ContractDecimal.swift) | `ContractDecimal` exact decimal representation |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/CostEstimateRecord.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/CostEstimateRecord.swift) | `CostEstimateMeter`, `CostEstimateMethod`, and `CostEstimateConfidence` |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/ResourceEstimate.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/ResourceEstimate.swift) | `ResourceEstimate` throughput, VRAM, and compute metrics |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/BuildTransfer.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/BuildTransfer.swift) | `BuildSnapshot` (`build_id`, `build_revision`) transfer model |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/BuildComparison.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/BuildComparison.swift) | `BuildComparison` diff model |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/BuildConflictPreparation.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/BuildConflictPreparation.swift) | `BuildConflictSession` actor and conflict-resolution types (`BuildConflictReview`, `BuildConflictProposal`, `BuildConflictPair`, `BuildConflictDifference`, `BuildConflictChoice`, `BuildConflictError`) |
| [Packages/PlannerCore/Sources/PlannerCore/DependencyInvalidation.swift](Packages/PlannerCore/Sources/PlannerCore/DependencyInvalidation.swift) | `DependencyInvalidation` staleness propagation types |
| [Packages/PlannerCore/Sources/PlannerCore/AnalysisStore.swift](Packages/PlannerCore/Sources/PlannerCore/AnalysisStore.swift) | `AnalysisStore`, `AnalysisState`, and `AnalysisUnavailableReason` |
| [Packages/PlannerCore/Sources/PlannerCore/EvaluationReport.swift](Packages/PlannerCore/Sources/PlannerCore/EvaluationReport.swift) | `EvaluationResult`, `EvaluationReadiness`, `EvaluationOutcome`, `EvaluationSeverity`, `EvaluationReport`, `EvaluationFinding`, and `EvaluationEvidence` |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/QualityEvaluationRun.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/QualityEvaluationRun.swift) | `QualityEvaluationRun`, `QualityEvaluationStatus`, and `QualityMeasurement` |
| [Packages/PlannerCore/Sources/PlannerCore/EvidencePresentation.swift](Packages/PlannerCore/Sources/PlannerCore/EvidencePresentation.swift) | `EvidenceDisplayGrade`, `RetainedEvidenceIdentity`, `SourceInspectionReceipt`, `AcceptedIndependentSupport`, `EvidenceFreshness`, `EvidenceChangeEvent`, `EvidenceReviewRequirement`, and `EvidencePresentation` |
| [Packages/PlannerCore/Sources/PlannerCore/SourceUsePolicy.swift](Packages/PlannerCore/Sources/PlannerCore/SourceUsePolicy.swift) | `SourceUseOperation`, `SourceMaterialKind`, `SourceRightsDecision`, `SourcePromotionReceipt`, and `SourceUseAssessment` |
| [Packages/PlannerCore/Sources/PlannerCore/RuntimeConfiguration.swift](Packages/PlannerCore/Sources/PlannerCore/RuntimeConfiguration.swift) | `ClientEnvironment` and `ResponseDataEnvironment` |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/DeploymentManifest.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/DeploymentManifest.swift) | `DeploymentManifest` proposed deployment artifact |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/ProposedDeploymentPlan.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/ProposedDeploymentPlan.swift) | `ProposedDeploymentPlan` planning artifact |
| [Packages/PlannerTransfer/Sources/PlannerTransfer/HistoricalCostComparison.swift](Packages/PlannerTransfer/Sources/PlannerTransfer/HistoricalCostComparison.swift) | `HistoricalCostComparison` before/after comparison model |
| [Packages/PlannerCatalog/Sources/PlannerCatalog/OfflineReleaseStore.swift](Packages/PlannerCatalog/Sources/PlannerCatalog/OfflineReleaseStore.swift) | `OfflineReleaseSelection` and `CachedOfflineRelease` |
| [Packages/PlannerCatalog/Sources/PlannerCatalog/RulesetCache.swift](Packages/PlannerCatalog/Sources/PlannerCatalog/RulesetCache.swift) | `RulesetPin` and `RulesetIdentity` |
| [Packages/PlannerData/Sources/PlannerData/DraftStore.swift](Packages/PlannerData/Sources/PlannerData/DraftStore.swift) | Durable SQLite draft storage |
| [Packages/PlannerData/Sources/PlannerData/PendingBuildWriteStore.swift](Packages/PlannerData/Sources/PlannerData/PendingBuildWriteStore.swift) | Pending build write queue (`queue_session` and `queue_writes` SQLite tables; `PendingWriteState`, `PendingWriteOutcome`, `PendingBuildWriteMethod`, `PendingWriteError`) |
| [Packages/PlannerUI/Sources/PlannerUI/DraftLibraryModel.swift](Packages/PlannerUI/Sources/PlannerUI/DraftLibraryModel.swift) | `DraftLibraryStorage` and `DraftLibraryModel` |

## Decisions, acceptance, proposals, and security

| Path | What is defined here |
| --- | --- |
| [docs/decisions/README.md](docs/decisions/README.md) | Architecture decision index (`issue-21-scope.md` through `issue-24-accounts.md`, `foundation-disposition.md`) |
| [docs/acceptance/README.md](docs/acceptance/README.md) | Acceptance criteria index and `issues.json` mapping |
| [docs/acceptance/issue-33-draft-snapshot-boundary.md](docs/acceptance/issue-33-draft-snapshot-boundary.md) | Draft vs snapshot boundary |
| [docs/acceptance/issue-38-source-use-matrix.md](docs/acceptance/issue-38-source-use-matrix.md) | Source-by-use acceptance matrix |
| [docs/acceptance/issue-86-durable-storage.md](docs/acceptance/issue-86-durable-storage.md) | Durable local storage criteria |
| [docs/acceptance/issue-122-support-intake.md](docs/acceptance/issue-122-support-intake.md) | Support intake criteria |
| [docs/proposals/issue-20-journey-map.md](docs/proposals/issue-20-journey-map.md) | User journey proposal |
| [docs/proposals/issue-25-acceptance-intake.md](docs/proposals/issue-25-acceptance-intake.md) | Acceptance intake proposal |
| [docs/proposals/issue-34-api-consumer-intake.md](docs/proposals/issue-34-api-consumer-intake.md) | API consumer intake proposal |
| [docs/security/local-draft-threat-model.md](docs/security/local-draft-threat-model.md) | Local draft threat model |

## Validation and conformance tooling

| Path | What is defined here |
| --- | --- |
| [docs/validation/analysis-identity.md](docs/validation/analysis-identity.md) | Analysis identity rules |
| [docs/validation/cost-budget-identity.md](docs/validation/cost-budget-identity.md) | Cost and budget identity rules |
| [docs/validation/pricebook-boundary.md](docs/validation/pricebook-boundary.md) | Pricebook transport boundary |
| [docs/validation/retained-evidence-identity.md](docs/validation/retained-evidence-identity.md) | Retained evidence identity rules |
| [docs/validation/runtime-configuration.md](docs/validation/runtime-configuration.md) | Runtime environment rules |
| [docs/validation/source-use-policy.md](docs/validation/source-use-policy.md) | Source-use policy validation |
| [docs/validation/native-scope.md](docs/validation/native-scope.md) | Native CI scope rules |
| [docs/validation/toolchain-pin.md](docs/validation/toolchain-pin.md) | Toolchain pin documentation |
| [tools/conformance/README.md](tools/conformance/README.md) | Contract conformance harness guide |
| [tools/catalog-maintenance/README.md](tools/catalog-maintenance/README.md) | Catalog maintenance drill guide |
| [tools/acceptance/check_map.py](tools/acceptance/check_map.py) | Acceptance map validator |
| [tools/ci/native_scope.py](tools/ci/native_scope.py) | Native CI scope classifier |
| [App/toolchain.json](App/toolchain.json) | Pinned Apple build toolchain metadata |
