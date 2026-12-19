import Foundation
import XCTest
import PlannerCatalog
import PlannerData
@testable import PlannerTransfer

private enum AirplaneModeError: Error, Equatable { case notConnectedToInternet }

/// Stands in for every transport while the device is offline. Each request fails
/// the way a request in airplane mode does, and the count proves nothing else ran.
private actor AirplaneModeTransport {
    private(set) var attempts = 0
    func fetch() throws -> Data {
        attempts += 1
        throw AirplaneModeError.notConnectedToInternet
    }
}

/// One app launch: fresh actors over the same app-owned directories.
private struct OfflineDraftLaunch: Sendable {
    let root: URL
    let drafts: DraftStore
    let pairs: CatalogCache
    let rules: RulesetCache
    let selection: OfflineReleaseStore
    var pairFile: URL { root.appendingPathComponent("pairs/active-preview-v1.json") }
    var rulesFile: URL { root.appendingPathComponent("rules/rules-preview-v1.json") }
    var selectionFile: URL { root.appendingPathComponent("selection/offline-selection-preview-v1.json") }
}

/// Apple #87 journey at package level: cached catalog, pricebook and rules plus
/// local draft edits across offline relaunches. The full frozen-v1 validators
/// admit the fixtures. These are synthetic fixtures and package tests, not an
/// installed airplane-mode, simulator or physical-device result.
final class OfflineDraftEditingTests: XCTestCase, @unchecked Sendable {
    private let cachedDate = Date(timeIntervalSince1970: 1_792_000_000)
    private let selectedDate = Date(timeIntervalSince1970: 1_792_000_060)
    private let launchDate = Date(timeIntervalSince1970: 1_792_086_400)
    private let reconnectDate = Date(timeIntervalSince1970: 1_792_172_800)

    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json"))
        return try Data(contentsOf: url)
    }

    /// The hash-pinned canonical catalog and pricebook shared by this test target.
    private func artifact(_ kind: CatalogArtifact) throws -> Data {
        try XCTUnwrap(CanonicalFixture(rawValue: kind.rawValue)).data()
    }

    private func requireHashing() throws {
        #if canImport(CryptoKit)
        _ = try CatalogCache.sha256(Data())
        #else
        throw XCTSkip("Retained catalog, pricebook and rules bytes require the Apple CryptoKit lane")
        #endif
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("offline-drafts-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func launch(_ root: URL) throws -> OfflineDraftLaunch {
        let drafts = try DraftStore(url: root.appendingPathComponent("drafts.sqlite"))
        let pairs = try CatalogCache(directory: root.appendingPathComponent("pairs"),
                                     isReplaceableRetainedFailure: FrozenCatalogCacheValidator.isReplaceableRetainedFailure) {
            try FrozenCatalogCacheValidator.validate($0, $1)
        }
        let rules = try RulesetCache(directory: root.appendingPathComponent("rules")) {
            try FrozenRulesetCacheValidator.identity(for: $0)
        }
        let selection = try OfflineReleaseStore(directory: root.appendingPathComponent("selection"),
                                                catalogCache: pairs, rulesetCache: rules)
        return OfflineDraftLaunch(root: root, drafts: drafts, pairs: pairs, rules: rules, selection: selection)
    }

    private func pairManifest() throws -> CacheManifest {
        CacheManifest(pins: try CatalogArtifact.allCases.map { kind in
            let data = try artifact(kind)
            return ArtifactPin(kind: kind, identity: try JSONDecoder().decode(ArtifactIdentity.self, from: data),
                               sha256: try CatalogCache.sha256(data))
        })
    }

    private func rulesPin() throws -> RulesetPin {
        let data = try fixture("ruleset")
        return RulesetPin(identity: try FrozenRulesetCacheValidator.identity(for: data),
                          sha256: try CatalogCache.sha256(data))
    }

    /// While online: retain the exact pair and rules, then explicitly select them.
    private func prepareOnline(_ device: OfflineDraftLaunch, at date: Date) async throws {
        let catalog = try artifact(.catalog), pricebook = try artifact(.pricebook), rules = try fixture("ruleset")
        try await device.pairs.refresh(try pairManifest(), mode: .syntheticPreview, now: date) {
            $0 == .catalog ? catalog : pricebook
        }
        try await device.rules.retain(try rulesPin(), mode: .syntheticPreview, now: date) { rules }
    }

    private func selectOnline(_ device: OfflineDraftLaunch) async throws {
        _ = try await device.selection.activate(OfflineReleaseSelection(catalog: try pairManifest(), ruleset: try rulesPin()),
                                                mode: .syntheticPreview, now: selectedDate)
    }

    /// A newer release that cannot be fetched offline. The digests are never compared
    /// because no byte arrives; only the request bounds are checked first.
    private func unreachableRelease() -> (CacheManifest, RulesetPin) {
        let digest = String(repeating: "0", count: 64)
        let pins = CatalogArtifact.allCases.map { kind in
            ArtifactPin(kind: kind, identity: ArtifactIdentity(schemaVersion: "1.0.0",
                                                               id: kind == .catalog ? "catalog.fixture.1" : "prices.fixture.1",
                                                               revision: 2, capturedAt: "2026-10-17T09:00:00Z"),
                        sha256: digest)
        }
        let rules = RulesetPin(identity: RulesetIdentity(schemaVersion: "1.0.0", id: "rules.fixture.1",
                                                         version: "2.0.0", publishedAt: "2026-10-17T09:00:00Z"),
                               sha256: digest)
        return (CacheManifest(pins: pins), rules)
    }

    private func attemptOfflineRefresh(_ device: OfflineDraftLaunch, _ transport: AirplaneModeTransport) async {
        let (manifest, rules) = unreachableRelease()
        do {
            try await device.pairs.refresh(manifest, mode: .syntheticPreview, now: launchDate) { _ in
                try await transport.fetch()
            }
            XCTFail("An offline catalog refresh reported success")
        } catch { XCTAssertEqual(error as? AirplaneModeError, .notConnectedToInternet) }
        do {
            try await device.rules.retain(rules, mode: .syntheticPreview, now: launchDate) {
                try await transport.fetch()
            }
            XCTFail("An offline rules download reported success")
        } catch { XCTAssertEqual(error as? AirplaneModeError, .notConnectedToInternet) }
    }

    private func editor(_ notes: String) -> Data {
        Data("{\"editorVersion\":1,\"notes\":\"\(notes)\"}".utf8)
    }

    private func contents(_ urls: [URL]) -> [Data?] {
        urls.map { try? Data(contentsOf: $0) }
    }

    private func assertUnavailable(_ availability: OfflineAvailability, _ gap: OfflineResourceGap,
                                   file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(availability.gap, gap, file: file, line: line)
        XCTAssertNil(availability.release, file: file, line: line)
        XCTAssertEqual(availability.checks, .unavailable, file: file, line: line)
        XCTAssertNil(availability.oldestCachedAt, file: file, line: line)
    }

    func testAirplaneModeRelaunchKeepsEditsAndCachedChecksUnknown() async throws {
        try requireHashing()
        let root = try directory(), id = UUID(), online = try launch(root)
        try await prepareOnline(online, at: cachedDate)
        try await selectOnline(online)
        let first = try await online.drafts.save(id: id, expectedRevision: nil, title: "Workstation",
                                                 payload: editor("Online notes"))

        // Relaunch in airplane mode. A refresh attempt fails without touching caches.
        let offline = try launch(root), transport = AirplaneModeTransport()
        let files = [offline.pairFile, offline.rulesFile, offline.selectionFile], before = contents(files)
        await attemptOfflineRefresh(offline, transport)
        let attempts = await transport.attempts
        XCTAssertEqual(attempts, 2)
        let second = try await offline.drafts.save(id: id, expectedRevision: first.revision, title: "Workstation",
                                                   payload: editor("Edited offline"))
        XCTAssertEqual(second.revision, first.revision + 1)
        XCTAssertEqual(contents(files), before)

        let availability = try await offline.selection.availability(mode: .syntheticPreview)
        XCTAssertNil(availability.gap)
        XCTAssertEqual(availability.checks, .unknown)
        XCTAssertEqual(availability.catalogCachedAt, cachedDate)
        XCTAssertEqual(availability.rulesetCachedAt, cachedDate)
        XCTAssertEqual(availability.selectedAt, selectedDate)
        XCTAssertEqual(availability.age(at: launchDate), launchDate.timeIntervalSince(cachedDate))
        let release = try XCTUnwrap(availability.release)
        XCTAssertTrue(release.isSynthetic)
        XCTAssertEqual(release.catalog.artifacts[.catalog], try artifact(.catalog))
        XCTAssertEqual(release.catalog.artifacts[.pricebook], try artifact(.pricebook))
        XCTAssertEqual(release.ruleset.bytes, try fixture("ruleset"))

        // A second offline relaunch keeps the edit, its history and the same disclosure.
        let again = try launch(root)
        let draft = try await again.drafts.read(id: id)
        XCTAssertEqual(draft, second)
        XCTAssertEqual(draft.payload, editor("Edited offline"))
        XCTAssertFalse(draft.analysisIsCurrent)
        let history = try await again.drafts.history(id: id)
        XCTAssertEqual(history.records.map(\.revision), [second.revision, first.revision])
        XCTAssertEqual(history.unreadableCount, 0)
        let relaunched = try await again.selection.availability(mode: .syntheticPreview)
        XCTAssertEqual(relaunched.checks, .unknown)
        XCTAssertEqual(relaunched.catalogCachedAt, cachedDate)
        XCTAssertEqual(relaunched.selectedAt, selectedDate)
        XCTAssertEqual(contents(files), before)
    }

    func testIncompleteAndMissingCachedVersionsKeepEditsAndNeverPassChecks() async throws {
        try requireHashing()
        let root = try directory(), id = UUID(), online = try launch(root)
        try await prepareOnline(online, at: cachedDate)
        try await selectOnline(online)
        var latest = try await online.drafts.save(id: id, expectedRevision: nil, title: "Edge box",
                                                  payload: editor("Revision 1"))
        let selectionBytes = try Data(contentsOf: online.selectionFile)
        let transport = AirplaneModeTransport()

        // The selected historical ruleset is gone; the pair is still retained.
        try FileManager.default.removeItem(at: online.rulesFile)
        var device = try launch(root)
        await attemptOfflineRefresh(device, transport)
        latest = try await device.drafts.save(id: id, expectedRevision: latest.revision, title: "Edge box",
                                              payload: editor("Revision 2"))
        assertUnavailable(try await device.selection.availability(mode: .syntheticPreview), .rulesetMissing)

        // The selected catalog/pricebook pair is gone too.
        try FileManager.default.removeItem(at: device.pairFile)
        device = try launch(root)
        await attemptOfflineRefresh(device, transport)
        latest = try await device.drafts.save(id: id, expectedRevision: latest.revision, title: "Edge box",
                                              payload: editor("Revision 3"))
        assertUnavailable(try await device.selection.availability(mode: .syntheticPreview), .catalogPairMissing)

        // An interrupted selection write leaves a truncated record; it is kept, not repaired.
        let truncated = selectionBytes.prefix(selectionBytes.count / 2)
        try Data(truncated).write(to: device.selectionFile)
        device = try launch(root)
        latest = try await device.drafts.save(id: id, expectedRevision: latest.revision, title: "Edge box",
                                              payload: editor("Revision 4"))
        assertUnavailable(try await device.selection.availability(mode: .syntheticPreview), .selectionUnreadable)
        XCTAssertEqual(try Data(contentsOf: device.selectionFile), Data(truncated))
        let attempts = await transport.attempts
        XCTAssertEqual(attempts, 4)
        XCTAssertFalse(FileManager.default.fileExists(atPath: device.pairFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: device.rulesFile.path))

        // Every offline edit survived each relaunch, and none claims current analysis.
        device = try launch(root)
        let draft = try await device.drafts.read(id: id)
        XCTAssertEqual(draft, latest)
        XCTAssertEqual(draft.payload, editor("Revision 4"))
        XCTAssertFalse(draft.analysisIsCurrent)
        let history = try await device.drafts.history(id: id)
        XCTAssertEqual(history.records.map(\.revision), [4, 3, 2, 1])

        // Reconnect: retaining the same exact versions again and restoring the selection
        // record recovers the cached tuple with new cache dates and the original selection date.
        try Data(selectionBytes).write(to: device.selectionFile)
        try await prepareOnline(device, at: reconnectDate)
        let recovered = try await launch(root).selection.availability(mode: .syntheticPreview)
        XCTAssertNil(recovered.gap)
        XCTAssertEqual(recovered.checks, .unknown)
        XCTAssertEqual(recovered.catalogCachedAt, reconnectDate)
        XCTAssertEqual(recovered.rulesetCachedAt, reconnectDate)
        XCTAssertEqual(recovered.selectedAt, selectedDate)
        let afterReconnect = try await launch(root).drafts.read(id: id)
        XCTAssertEqual(afterReconnect, latest)
    }

    func testFirstOfflineLaunchWithoutAnyCacheStillSavesEdits() async throws {
        let root = try directory(), id = UUID(), device = try launch(root)
        let saved = try await device.drafts.save(id: id, expectedRevision: nil, title: "No catalog yet",
                                                 payload: editor("Planned offline"))
        assertUnavailable(try await device.selection.availability(mode: .syntheticPreview), .noSelection)
        // Real data never becomes available offline without a publication receipt.
        assertUnavailable(try await device.selection.availability(mode: .production), .productionUnavailable)

        let relaunched = try launch(root)
        let draft = try await relaunched.drafts.read(id: id)
        XCTAssertEqual(draft, saved)
        XCTAssertFalse(draft.analysisIsCurrent)
        assertUnavailable(try await relaunched.selection.availability(mode: .syntheticPreview), .noSelection)
        for name in ["pairs", "rules", "selection"] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path))
        }
    }
}
