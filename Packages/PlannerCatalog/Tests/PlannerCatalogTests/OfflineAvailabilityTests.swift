import XCTest
@testable import PlannerCatalog

/// Controlled header fixtures for the offline availability disclosure. They test
/// cache/selection mechanics, not canonical catalog, pricebook or rules content.
final class OfflineAvailabilityTests: XCTestCase, @unchecked Sendable {
    private let cachedDate = Date(timeIntervalSince1970: 1_792_000_000)
    private let selectedDate = Date(timeIntervalSince1970: 1_792_000_100)

    private struct Environment: Sendable {
        let root: URL
        let pairs: CatalogCache
        let rules: RulesetCache
        let store: OfflineReleaseStore
        var selectionFile: URL { root.appendingPathComponent("selection/offline-selection-preview-v1.json") }
        var pairFile: URL { root.appendingPathComponent("pairs/active-preview-v1.json") }
        var rulesFile: URL { root.appendingPathComponent("rules/rules-preview-v1.json") }
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("offline-availability-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func makeEnvironment(_ existing: URL? = nil) throws -> Environment {
        let root = try existing ?? directory()
        let pairs = try CatalogCache(directory: root.appendingPathComponent("pairs")) { _, bytes in
            _ = try JSONDecoder().decode(ArtifactIdentity.self, from: bytes)
        }
        let rules = try RulesetCache(directory: root.appendingPathComponent("rules")) { bytes in
            try JSONDecoder().decode(RulesetIdentity.self, from: bytes)
        }
        let store = try OfflineReleaseStore(directory: root.appendingPathComponent("selection"),
                                            catalogCache: pairs, rulesetCache: rules)
        return Environment(root: root, pairs: pairs, rules: rules, store: store)
    }

    private func requireNativeHashing() throws {
        #if !canImport(CryptoKit)
        throw XCTSkip("Retained payload, hash and activation execution requires native CryptoKit")
        #endif
    }

    /// Prepares and explicitly selects one synthetic pair plus ruleset.
    private func activate(_ environment: Environment) async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var pins: [ArtifactPin] = [], bytes: [CatalogArtifact: Data] = [:]
        for kind in CatalogArtifact.allCases {
            let identity = ArtifactIdentity(schemaVersion: "1.0.0", id: "synthetic." + kind.rawValue,
                                            revision: 1, capturedAt: "2026-10-19T00:00:00Z")
            let data = try encoder.encode(identity)
            bytes[kind] = data
            pins.append(ArtifactPin(kind: kind, identity: identity, sha256: try CatalogCache.sha256(data)))
        }
        let rulesIdentity = RulesetIdentity(schemaVersion: "1.0.0", id: "synthetic.rules",
                                            version: "1.0.0", publishedAt: "2026-10-19T00:00:00Z")
        let rulesBytes = try encoder.encode(rulesIdentity)
        let rulesPin = RulesetPin(identity: rulesIdentity, sha256: try CatalogCache.sha256(rulesBytes))
        let manifest = CacheManifest(pins: pins), payloads = bytes
        try await environment.pairs.refresh(manifest, mode: .syntheticPreview, now: cachedDate) {
            try XCTUnwrap(payloads[$0])
        }
        try await environment.rules.retain(rulesPin, mode: .syntheticPreview, now: cachedDate) { rulesBytes }
        _ = try await environment.store.activate(OfflineReleaseSelection(catalog: manifest, ruleset: rulesPin),
                                                 mode: .syntheticPreview, now: selectedDate)
    }

    private func assertGap(_ availability: OfflineAvailability, _ gap: OfflineResourceGap,
                           file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(availability.gap, gap, file: file, line: line)
        XCTAssertNil(availability.release, file: file, line: line)
        XCTAssertEqual(availability.checks, .unavailable, file: file, line: line)
        XCTAssertNil(availability.catalogCachedAt, file: file, line: line)
        XCTAssertNil(availability.rulesetCachedAt, file: file, line: line)
        XCTAssertNil(availability.selectedAt, file: file, line: line)
        XCTAssertNil(availability.age(at: selectedDate), file: file, line: line)
    }

    func testMissingSelectionIsDisclosedWithoutCreatingState() async throws {
        let environment = try makeEnvironment()
        assertGap(try await environment.store.availability(mode: .syntheticPreview), .noSelection)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: environment.root.path), [])
    }

    func testProductionIsUnavailableWithoutReadingOrWriting() async throws {
        let environment = try makeEnvironment()
        assertGap(try await environment.store.availability(mode: .production), .productionUnavailable)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: environment.root.path), [])
    }

    func testUnreadableSelectionIsDisclosedAndRetainedForDiagnosis() async throws {
        let environment = try makeEnvironment()
        try FileManager.default.createDirectory(at: environment.selectionFile.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let malformed = Data("{\"storageVersion\":".utf8)
        try malformed.write(to: environment.selectionFile)
        assertGap(try await environment.store.availability(mode: .syntheticPreview), .selectionUnreadable)
        XCTAssertEqual(try Data(contentsOf: environment.selectionFile), malformed)
    }

    func testCancellationStillPropagates() async throws {
        let environment = try makeEnvironment()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await environment.store.availability(mode: .syntheticPreview)
        }
        do { _ = try await task.value; XCTFail("A cancelled availability read reported a result") }
        catch { XCTAssertTrue(error is CancellationError) }
    }

    func testSelectedInputsExposeOriginalDatesAndOnlyUnknownChecksAfterRestart() async throws {
        try requireNativeHashing()
        let environment = try makeEnvironment()
        try await activate(environment)
        let before = try [environment.pairFile, environment.rulesFile, environment.selectionFile].map { try Data(contentsOf: $0) }
        let restarted = try makeEnvironment(environment.root)
        let availability = try await restarted.store.availability(mode: .syntheticPreview)
        XCTAssertNil(availability.gap)
        XCTAssertEqual(availability.checks, .unknown)
        XCTAssertEqual(availability.catalogCachedAt, cachedDate)
        XCTAssertEqual(availability.rulesetCachedAt, cachedDate)
        XCTAssertEqual(availability.selectedAt, selectedDate)
        XCTAssertEqual(availability.oldestCachedAt, cachedDate)
        XCTAssertEqual(availability.age(at: selectedDate), 100)
        XCTAssertEqual(availability.age(at: Date(timeIntervalSince1970: 0)), 0)
        XCTAssertTrue(try XCTUnwrap(availability.release).isSynthetic)
        let after = try [environment.pairFile, environment.rulesFile, environment.selectionFile].map { try Data(contentsOf: $0) }
        XCTAssertEqual(after, before)
    }

    func testMissingHistoricalResourcesAreNamedAndNeverFallBack() async throws {
        try requireNativeHashing()
        let environment = try makeEnvironment()
        try await activate(environment)
        let selection = try Data(contentsOf: environment.selectionFile)

        try FileManager.default.removeItem(at: environment.rulesFile)
        assertGap(try await makeEnvironment(environment.root).store.availability(mode: .syntheticPreview),
                  .rulesetMissing)
        try FileManager.default.removeItem(at: environment.pairFile)
        assertGap(try await makeEnvironment(environment.root).store.availability(mode: .syntheticPreview),
                  .catalogPairMissing)
        XCTAssertEqual(try Data(contentsOf: environment.selectionFile), selection)
    }

    func testFutureSelectionFormatIsUnreadableNotRewritten() async throws {
        try requireNativeHashing()
        let environment = try makeEnvironment()
        try await activate(environment)
        var record = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: environment.selectionFile))
                                   as? [String: Any])
        record["storageVersion"] = "2"
        let future = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
        try future.write(to: environment.selectionFile)
        assertGap(try await makeEnvironment(environment.root).store.availability(mode: .syntheticPreview),
                  .selectionUnreadable)
        XCTAssertEqual(try Data(contentsOf: environment.selectionFile), future)
    }

    func testCorruptRetainedPairIsUnreadableNotCurrent() async throws {
        try requireNativeHashing()
        let environment = try makeEnvironment()
        try await activate(environment)
        let corrupt = Data("{\"records\":".utf8)
        try corrupt.write(to: environment.pairFile)
        assertGap(try await makeEnvironment(environment.root).store.availability(mode: .syntheticPreview),
                  .resourcesUnreadable)
        XCTAssertEqual(try Data(contentsOf: environment.pairFile), corrupt)
    }
}
