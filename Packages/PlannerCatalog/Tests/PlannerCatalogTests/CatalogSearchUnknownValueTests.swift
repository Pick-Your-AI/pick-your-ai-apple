import XCTest
@testable import PlannerCatalog

/// Apple #59: value ordering with unknown-valued rows, combined filters, paging and
/// a failed page request that is retried without losing the caller's position.
final class CatalogSearchUnknownValueTests: XCTestCase {
    private let memory = "memory_gb"

    private func identity(_ revision: Int = 1) -> ArtifactIdentity {
        ArtifactIdentity(schemaVersion: "1.0.0", id: "synthetic.catalog", revision: revision,
                         capturedAt: "2026-12-16T00:00:00Z")
    }

    private func entry(_ id: String, _ title: String, kind: String = "accelerator",
                       _ values: [String: Decimal] = [:]) -> CatalogSearchEntry {
        CatalogSearchEntry(id: id, version: "1", kind: kind, title: "FICTIONAL \(title)", sortValues: values)
    }

    /// Fictional rows: two equal known values, one smaller, two unknown, one other kind.
    private var fixture: [CatalogSearchEntry] {
        [
            entry("zeta", "Zeta", [memory: 24]),
            entry("small", "Small", [memory: 8]),
            entry("alpha", "Alpha", [memory: 24]),
            entry("unknown.b", "Unknown B"),
            entry("unknown.a", "Unknown A", ["other_gb": 99]),
            entry("model", "Model", kind: "model", [memory: 1]),
        ]
    }

    func testUnknownValuesFollowKnownValuesInBothDirectionsWithDeterministicTies() async throws {
        let index = CatalogSearchIndex()
        try await index.install(identity: identity(), entries: fixture)

        let ascending = try await index.search(kinds: ["accelerator"],
                                               sort: .value(key: memory, order: .ascending))
        XCTAssertEqual(ascending.entries.map(\.id), ["small", "alpha", "zeta", "unknown.a", "unknown.b"])
        XCTAssertEqual(ascending.totalCount, 5)
        XCTAssertEqual(ascending.unknownValueCount, 2)

        let descending = try await index.search(kinds: ["accelerator"],
                                                sort: .value(key: memory, order: .descending))
        XCTAssertEqual(descending.entries.map(\.id), ["alpha", "zeta", "small", "unknown.a", "unknown.b"])
        XCTAssertEqual(descending.totalCount, 5)
        XCTAssertEqual(descending.unknownValueCount, 2)

        // Reversed input must produce the same order, so the order never depends on arrival.
        let reversed = CatalogSearchIndex()
        try await reversed.install(identity: identity(), entries: Array(fixture.reversed()))
        let again = try await reversed.search(kinds: ["accelerator"], sort: .value(key: memory, order: .ascending))
        XCTAssertEqual(again.entries, ascending.entries)
    }

    func testCombinedFiltersPageThroughUnknownRowsAndRetryAfterAFailedRequest() async throws {
        let index = CatalogSearchIndex()
        try await index.install(identity: identity(), entries: fixture)
        let sort = CatalogSearchSort.value(key: memory, order: .ascending)

        let first = try await index.search(query: " fictional ", kinds: ["accelerator"], limit: 2, sort: sort)
        XCTAssertEqual(first.entries.map(\.id), ["small", "alpha"])
        XCTAssertEqual(first.totalCount, 5)
        XCTAssertEqual(first.unknownValueCount, 2)
        let token = try XCTUnwrap(first.next)

        // A failed next-page request (here, a request that no longer matches the
        // displayed filters) changes nothing: the same token still continues the list.
        do {
            _ = try await index.search(query: "fictional", kinds: ["accelerator", "model"], limit: 2,
                                       sort: sort, after: token)
            XCTFail("A page from different filters was accepted")
        } catch { XCTAssertEqual(error as? CatalogSearchError, .mismatchedPage) }

        let second = try await index.search(query: "fictional", kinds: ["accelerator"], limit: 2,
                                            sort: sort, after: token)
        let retried = try await index.search(query: "fictional", kinds: ["accelerator"], limit: 2,
                                             sort: sort, after: token)
        XCTAssertEqual(second.entries.map(\.id), ["zeta", "unknown.a"])
        XCTAssertEqual(retried.entries, second.entries, "Retrying one page must return the same rows")
        XCTAssertEqual(retried.totalCount, first.totalCount)
        XCTAssertEqual(retried.unknownValueCount, first.unknownValueCount)
        XCTAssertEqual(retried.identity, first.identity)

        let last = try await index.search(query: "fictional", kinds: ["accelerator"], limit: 2,
                                          sort: sort, after: XCTUnwrap(second.next))
        XCTAssertEqual(last.entries.map(\.id), ["unknown.b"])
        XCTAssertNil(last.next)

        let all = (first.entries + second.entries + last.entries).map(\.id)
        XCTAssertEqual(all.count, Set(all).count, "No row repeats across pages")
        XCTAssertEqual(all.count, first.totalCount, "Unknown rows are counted, never dropped")
    }

    func testTokenBindsValueKeyAndDirection() async throws {
        let index = CatalogSearchIndex()
        try await index.install(identity: identity(), entries: fixture)
        let page = try await index.search(limit: 1, sort: .value(key: memory, order: .ascending))
        let token = try XCTUnwrap(page.next)
        for changed in [CatalogSearchSort.value(key: memory, order: .descending),
                        .value(key: "other_gb", order: .ascending), .title, .kind] {
            do {
                _ = try await index.search(limit: 1, sort: changed, after: token)
                XCTFail("Token accepted for \(changed)")
            } catch { XCTAssertEqual(error as? CatalogSearchError, .mismatchedPage) }
        }
        let restarted = try await index.search(limit: 1, sort: .value(key: memory, order: .descending))
        XCTAssertEqual(restarted.entries.map(\.id), ["alpha"])
    }

    func testKeyNoEntryHasKeepsTitleOrderAndCountsEveryRowAsUnknown() async throws {
        let index = CatalogSearchIndex()
        try await index.install(identity: identity(), entries: fixture)
        let byTitle = try await index.search()
        let byMissing = try await index.search(sort: .value(key: "not_published", order: .descending))
        XCTAssertEqual(byMissing.entries, byTitle.entries)
        XCTAssertEqual(byMissing.unknownValueCount, byTitle.totalCount)
        XCTAssertEqual(byTitle.unknownValueCount, 0)
        let byKind = try await index.search(sort: .kind)
        XCTAssertEqual(byKind.unknownValueCount, 0)

        let empty = try await index.search(query: "absent", sort: .value(key: memory, order: .ascending))
        XCTAssertEqual(empty.totalCount, 0)
        XCTAssertEqual(empty.unknownValueCount, 0)
        XCTAssertNil(empty.next)
    }

    func testChangedValueUnderTheSameReleaseIsRejectedAndIdenticalReinstallKeepsCursor() async throws {
        let index = CatalogSearchIndex()
        try await index.install(identity: identity(), entries: fixture)
        let sort = CatalogSearchSort.value(key: memory, order: .ascending)
        let page = try await index.search(limit: 2, sort: sort)

        var changed = fixture
        changed[1] = entry("small", "Small", [memory: 9])
        do {
            try await index.install(identity: identity(), entries: changed)
            XCTFail("A changed value was accepted under the same release")
        } catch { XCTAssertEqual(error as? CatalogSearchError, .immutableIdentityConflict) }

        var dropped = fixture
        dropped[1] = entry("small", "Small")
        do {
            try await index.install(identity: identity(), entries: dropped)
            XCTFail("A value silently turned unknown under the same release")
        } catch { XCTAssertEqual(error as? CatalogSearchError, .immutableIdentityConflict) }

        try await index.install(identity: identity(), entries: Array(fixture.reversed()))
        XCTAssertEqual(page.entries.map(\.id), ["model", "small"])
        let next = try await index.search(limit: 2, sort: sort, after: XCTUnwrap(page.next))
        XCTAssertEqual(next.entries.map(\.id), ["alpha", "zeta"])
    }

    func testValueAndKeyBounds() async throws {
        let index = CatalogSearchIndex()
        let tooMany = Dictionary(uniqueKeysWithValues: (0...32).map { ("k\($0)", Decimal($0)) })
        for values in [[memory: Decimal.nan], ["": Decimal(1)],
                       [String(repeating: "k", count: 65): Decimal(1)], tooMany] {
            do {
                try await index.install(identity: identity(), entries: [entry("a", "Alpha", values)])
                XCTFail("Invalid sort values accepted")
            } catch { XCTAssertEqual(error as? CatalogSearchError, .invalidSnapshot) }
        }
        let atLimit = Dictionary(uniqueKeysWithValues: (0..<32).map { ("k\($0)", Decimal($0)) })
        try await index.install(identity: identity(), entries: [entry("a", "Alpha", atLimit)])
        for key in ["", String(repeating: "k", count: 65)] {
            do {
                _ = try await index.search(sort: .value(key: key, order: .ascending))
                XCTFail("Invalid sort key accepted")
            } catch { XCTAssertEqual(error as? CatalogSearchError, .invalidQuery) }
        }
    }
}
