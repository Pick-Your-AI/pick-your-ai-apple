# Native catalog browsing — bounded synthetic slice

Tracks [Apple #59](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/59).

## User behavior

The **Catalog** section in [`PlannerRootView`](../../Packages/PlannerUI/Sources/PlannerUI/PlannerRootView.swift)
hosts [`CatalogBrowserView`](../../Packages/PlannerUI/Sources/PlannerUI/CatalogBrowserView.swift)
("Demo catalog"), browsing the existing fictional frozen-v1 catalog while
preserving the active stack context bar and unsaved draft state across sections.
Search matches name, kind and identifier (debounced via `scheduleQuery` while
typing and flushed immediately on submit, kind-sheet open, or reload); kind
filters open in a dedicated accessible sheet (`toggleStyle(.switch)` with the
44-point minimum hit target) and combine with the search; and the user can choose
deterministic name or kind order (using a segmented picker at standard sizes and
a menu picker at accessibility Dynamic Type sizes). Clear filters resets all
three settings. Counts describe the complete matching set, while Load more
components adds the next page in that exact order.

Each row retains both byte-exact item ID and item version (`CatalogBrowserRow.ID`
compares and hashes UTF-8 bytes so canonically equivalent Unicode pins remain
distinct). Inspecting a row opens its pinned catalog/item identities and
explicitly unknown compatibility and price estimates. The resource's
`billing_class` and `status` do not become current pricing or compatibility
conclusions. Sorting applies only to display names and kinds; there is no
unqualified compatibility, price or unknown-spec ranking.

Local filter preferences survive model recreation and process relaunch. They
contain only query, kind selections and sort in a bounded versioned envelope;
opaque page tokens never persist. Invalid preferences fall back to default
filters without altering unrelated settings. Notices and qualification banners
use [`PlannerNoticeBanner`](../../Packages/PlannerUI/Sources/PlannerUI/PlannerDesignSystem.swift)
so status and errors never rely on color alone. The browser has no draft store,
selection writer, network origin or production-data switch. Explicit build
selection is a later integration criterion.

## State and recovery

Every search has a new request identity. A canceled source operation that still
returns cannot replace newer filters, rows, counts, notices or loading state.
Ordinary next-page failure retains the acknowledged rows, exact catalog pin,
count, active filters and cursor; Retry requests that same page. Empty results
are a successful result with an identity and zero count, distinct from an
unavailable first page.

A stale cursor or changed catalog identity clears the complete displayed page
collection and requests an explicit reload. The model preserves the selected
filters and never concatenates two releases. Successful pages must retain total
count and distinct ID/version identities. Component details capture the selected
row's catalog pin, so a subsequent refresh cannot relabel an already opened
historical detail as a newer release.

## Fixture and packaging

The bundled `CatalogPreview/catalog-preview.json` is copied verbatim via SwiftPM
`.copy("CatalogPreview/catalog-preview.json")` so its bytes remain identical to
[the canonical fixture](https://github.com/Pick-Your-AI/pick-your-ai-research/blob/7acbefbf4e4e700231e88be272bc89e3a73dde15/contracts/v1/examples/catalog.json):
SHA-256 `2e9120db823faef3e1e330a7d2e8067b3ab064328e2faed699d15cf41880fbf8`.
It retains all 29 `FICTIONAL` names and the `2026.10-demo` versions.
[`BundledCatalogPreviewSource`](../../Packages/PlannerUI/Sources/PlannerUI/BundledCatalogPreviewSource.swift)
checks the bundled bytes and full `CatalogSnapshot` boundary before projecting
search fields on its source actor, away from the UI actor. Concurrent initial
requests use `CatalogSearchIndex` on `main` (retaining `textPrecedes` and
UTF-8 byte-exact keys) and idempotent installation, preserving issued cursors.

## Validation and remaining acceptance

Eleven model/source regressions in
[`CatalogBrowserModelTests`](../../Packages/PlannerUI/Tests/PlannerUITests/CatalogBrowserModelTests.swift)
exercise the exact synthetic fixture, concurrent initialization, filter
persistence and distinct versions, failed-page retry, cancellation-ignoring late
reads, refresh between pages, invalid preferences and queries, empty versus
unavailable results, debounced typing and clear-all cancellation, preference
schema/bound rejections (`version`, `kinds.count > 64`, empty/oversized kinds),
and canonically equivalent Unicode versions.

No Swift/Xcode toolchain is available in this Linux workspace; hosted macOS CI
(`native-ui`, `macos-core`, `submission-sdk`) is required to compile and run the
Swift package tests and unsigned simulator builds on this head. Full #59
acceptance (large-catalog qualification, numeric/value sorting integration, UI
journey and device accessibility evidence, and explicit component selection)
remains separate.
