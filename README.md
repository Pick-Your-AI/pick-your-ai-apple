<!-- showcase:banner:start -->
<p align="center">
  <img src="docs/images/banner.png" alt="pick-your-ai-apple by Pick Your AI" width="100%">
</p>
<!-- showcase:banner:end -->

<!-- showcase:nav:start -->
**Pick Your AI** · [All repositories](https://github.com/Pick-Your-AI) · [Docs](docs/) · [Contributing](CONTRIBUTING.md) · [Security](https://github.com/Pick-Your-AI/.github/blob/main/SECURITY.md)
<!-- showcase:nav:end -->

<div align="center">

# Pick Your AI — Apple/iOS

<!-- showcase:badges:start -->
![Language Swift](https://img.shields.io/badge/language-Swift-115E59)
![Type Mobile app](https://img.shields.io/badge/type-Mobile%20app-0F766E)
![License MIT](https://img.shields.io/badge/license-MIT-115E59)
<!-- showcase:badges:end -->

<!-- showcase:tagline:start -->
**Apple/iOS planning client for Pick Your AI; delivery tracked in Project 5.**
<!-- showcase:tagline:end -->

</div>

---

## About

The Apple/iOS planning client for **Pick Your AI** (a volunteer project that is being set up as a non-profit) for discovering, configuring, checking, costing, comparing, and sharing AI stacks. The mobile device is not automatically the inference target.

> [!NOTE]
> **Unreleased, unsigned local preview status.** This repository contains an **unsigned** SwiftUI iPhone/iPad local draft preview app (`invalid.pickyourai.localpreview`, code signing disabled) and six local Swift 6 packages. The app's current local editing slice has **no live catalog, backend sync, account system, signed archive, or App Store release**. Swift package tests, iOS SDK compilation, simulator execution, and physical-device acceptance remain separate evidence stages. Unknown information is never treated as compatible.

Review the [current foundation disposition](docs/decisions/foundation-disposition.md), [guest journey map](docs/proposals/issue-20-journey-map.md), and [acceptance/ownership intake](docs/proposals/issue-25-acceptance-intake.md) before dependent implementation. The [criterion-by-criterion acceptance map](docs/acceptance/README.md) tracks implemented slices and remaining executable work. Decision-artifact acceptance and downstream application, device, service, and release acceptance retain their own criteria.

- [Delivery Project 5](https://github.com/orgs/Pick-Your-AI/projects/5) and program [Pick-Your-AI/pick-your-ai-apple#1](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/1).
- Repository and framework decision: [the accepted #22 ADR](docs/decisions/issue-22-platform.md) selects SwiftUI/native adapters, Swift 6, iPhone/adaptive iPad on iOS/iPadOS 17, and local SQLite persistence. The [exact independent receiving receipt](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/22#issuecomment-6244062120) closes the architecture decision; downstream implementation and qualification continue under their existing issues.
- Shared-service decision: [Pick-Your-AI/pick-your-ai-apple#23](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/23); reuse canonical services rather than create a competing backend.
- [Repository scope](docs/REPOSITORY_SCOPE.md), [vocabulary glossary](GLOSSARY.md), [AI reader guide](llms.txt), [support](SUPPORT.md), [contributing](CONTRIBUTING.md), [agent instructions](AGENTS.md), [MIT license](LICENSE).

## Install

Prerequisites:

- **macOS with pinned Xcode / Swift 6 toolchain** (see `App/toolchain.json` and [App/README.md](App/README.md)) for native Swift package tests, iOS SDK compilation, and simulator smoke runs
- **Python 3.12+** for offline contract preparation, acceptance-map, glossary, inoculation, and CI scope verification (`tools/conformance/requirements-lock.txt`)

```bash
git clone https://github.com/Pick-Your-AI/pick-your-ai-apple.git
cd pick-your-ai-apple
```

## Features

- **Unsigned SwiftUI local draft preview (`App/`):** iPhone and adaptive iPad local draft editor (`PlannerApp.swift`) backed by `PlannerUI` and `PlannerData`, supporting local draft notes, save/duplicate/delete, paged revision history, restore confirmation, and simulator lifecycle smoke checks (`App/scripts/simulator-smoke.py`).
- **Six local Swift 6 packages (`Packages/`):** Zero external binary targets — modular client core, transactional SQLite draft storage with file data protection, frozen-v1 transfer and build comparison, public preview catalog cache (`PrivacyInfo.xcprivacy`), SwiftUI views, and conformance tests.
- **Offline App Store metadata review package (`#116`):** [docs/validation/issue-116-store-metadata.md](docs/validation/issue-116-store-metadata.md) documents strictly offline draft preparation grounded in observed source boundaries (no screenshots, signed archive, or App Store Connect submission).
- **Vocabulary, AI-reader, and threat-model checks:** [`GLOSSARY.md`](GLOSSARY.md), [`llms.txt`](llms.txt), and [`docs/security/local-draft-threat-model.md`](docs/security/local-draft-threat-model.md) backed by automated offline unit tests.

### Packages and workspace layout

| Path | Responsibility |
| --- | --- |
| `App/` | Unsigned SwiftUI iPhone/iPad preview (`Planner.xcodeproj`, `App/README.md`, toolchain pins, simulator smoke runner) |
| `Packages/PlannerCore` | Swift client domain core, evaluation vectors, and same-slot alternatives ([README](Packages/PlannerCore/README.md)) |
| `Packages/PlannerData` | Transactional local SQLite draft store with revision history and data protection ([README](Packages/PlannerData/README.md)) |
| `Packages/PlannerUI` | SwiftUI `DraftLibraryView`, `AnalysisStore` presentation model, and read-only shared build view |
| `Packages/PlannerTransfer` | Frozen-v1 transfer, configuration comparison, and cross-client Android contract parity ([README](Packages/PlannerTransfer/README.md)) |
| `Packages/PlannerCatalog` | Public preview catalog cache and privacy manifest ([README](Packages/PlannerCatalog/README.md)) |
| `Packages/PlannerConformance` | Contract conformance suite ([README](Packages/PlannerConformance/README.md)) |
| `tools/` | Contract preparation harness (`tools/conformance/`), catalog maintenance package, evidence rendering harness, acceptance/glossary tests, and CI scope guards |
| `docs/` | Decisions, acceptance map, proposals, security threat model, and validation records (including `#116` store metadata preparation) |

## Platforms

- **Target platform:** iPhone and adaptive iPad on iOS / iPadOS 17+ (Swift 6, SwiftUI, local SQLite).
- **Current build boundary:** Unsigned simulator preview only (`invalid.pickyourai.localpreview`); no signed archive, TestFlight build, or App Store submission exists yet.

## Quick Start

Run the offline Python verification suites (works on Linux or macOS):

```bash
python3 -m unittest discover -s tools/acceptance/tests -v
python3 -m unittest discover -s tools/ci/tests -p 'test_native_scope.py' -v
```

On macOS with the pinned Swift 6 / Xcode toolchain, run package tests directly inside each package:

```bash
swift test --package-path Packages/PlannerCore
swift test --package-path Packages/PlannerData
swift test --package-path Packages/PlannerTransfer
swift test --package-path Packages/PlannerCatalog
swift test --package-path Packages/PlannerUI
```

## Build

Unsigned simulator build and iPhone/iPad launch smoke commands are documented in [App/README.md](App/README.md) using the pinned toolchain versions in `App/toolchain.json` and `App/submission-toolchain.json`.

CI workflows in `.github/workflows/`: `swift-core.yml`, `swift-storage.yml`, `swift-transfer.yml`, `catalog-cache.yml`, `catalog-maintenance.yml`, `contract-preparation.yml`, `native-ui.yml`, `submission-sdk.yml`, `dependency-review.yml`, `obsolete-pr-checks.yml`, `brand-check.yml` (`warn` mode), and `pullfrog.yml`.

## Status

- **Active preview development under [Project 5](https://github.com/orgs/Pick-Your-AI/projects/5):** Local draft storage, SwiftUI planner views, frozen-v1 transfer parity, and offline validation suites are under active iteration.
- **Offline App Store metadata preparation only:** [docs/validation/issue-116-store-metadata.md](docs/validation/issue-116-store-metadata.md) records offline review preparation; every live release, signing, TestFlight, and App Store Connect acceptance gate remains open.

## Notes

### Maintainer execution guidance

Use the [platform program prompt](https://github.com/Pick-Your-AI/pick-your-ai-research/blob/d0a1f8b05b90e7e7087fb2f06890265ab5d42606/prompts/mobile/APPLE.md), [shared rules](https://github.com/Pick-Your-AI/pick-your-ai-research/blob/d0a1f8b05b90e7e7087fb2f06890265ab5d42606/prompts/mobile/SHARED.md), [launch instructions](https://github.com/Pick-Your-AI/pick-your-ai-research/blob/d0a1f8b05b90e7e7087fb2f06890265ab5d42606/prompts/mobile/README.md), and [issue/acceptance/handoff index](https://github.com/Pick-Your-AI/pick-your-ai-research/blob/d0a1f8b05b90e7e7087fb2f06890265ab5d42606/prompts/mobile/INDEX.md). The migration guidance was published through [research PR #111](https://github.com/Pick-Your-AI/pick-your-ai-research/pull/111), merged on 2026-10-18 as `da3c6045f84260506bd326bb24ddfa8a7e6a23e8`. The pinned Apple and shared prompt contents are unchanged at that merge; these links preserve their immutable source revision.

Planning issues now live in `Pick-Your-AI/pick-your-ai-apple`. Refresh live assignees, native parents, prerequisites, Project fields, active work and linked PRs before execution. Do not create duplicate tracking or controllers. Repository creation does not launch a campaign or satisfy a delivery acceptance criterion.

The issue migration preserves the original history and native relationships. Android acceptance records follow the scoped placement ADRs in its [repository scope record](https://github.com/Pick-Your-AI/pick-your-ai-android/blob/146413ff168583f4c2b0df87ab41d36e57f8ea85/docs/REPOSITORY_SCOPE.md); each ADR changes only its named records, while all other record locations retain their current authority. Preserve Apple's accepted ADR and issue-linked artifact paths.

### Contributor routing

For a blocked decision, use [the repository routing procedure](CONTRIBUTING.md#routing-decisions).
Start with the existing issue and its accepted owner; preserve its scope and evidence requirements.

## License

Code and documentation are licensed under the MIT License; see [LICENSE](LICENSE).
