import Foundation
import XCTest
import PlannerCore
import PlannerData
@testable import PlannerTransfer

/// Synthetic frozen-v1 inputs and a temporary local store. These cover the
/// package path from an edit to its durable save and analysis retirement; they
/// are not a native editor journey or a live evaluator result.
final class BuildSettingsAnalysisRetirementTests: XCTestCase, @unchecked Sendable {
    private let later = "2026-12-16T05:30:00Z"
    private let unknown = BuildEditEnvironment(mode: nil, production: nil)

    private func encoded(_ value: JSONValue) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }
    private func fixture(_ name: String) throws -> JSONValue {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json"))
        var parser = try JSONParser(Data(contentsOf: url))
        return try parser.parse()
    }
    private func build(_ changes: [String: JSONValue] = [:]) throws -> BuildSnapshot {
        var object = try fixture("build").object!
        for (key, value) in changes { object[key] = value }
        return try BuildTransfer.snapshot(fromDraftJSON: encoded(.object(object)))
    }
    private func graph() throws -> DependencyGraph { try DependencyGraph.decode(encoded(fixture("dependency-graph"))) }
    private func set(_ name: String, _ json: String, _ kind: CatalogKind? = .model) throws -> BuildFieldChange {
        let fields = try kind.map(BuildEditableField.settings(for:)) ?? BuildEditableField.objectives()
        return .set(try XCTUnwrap(fields.first { $0.name == name }), try BuildEditValue(json: Data(json.utf8)))
    }
    private func edit(_ changes: [BuildFieldChange], kind: CatalogKind? = .model,
                      original: BuildSnapshot) throws -> BuildSettingsEdit {
        try .prepare(build: original, graph: graph(),
            target: kind.map { .selectionSettings(selectionID: "sel_" + $0.rawValue) } ?? .objectives,
            changes: changes, before: unknown, after: unknown, updatedAt: later)
    }
    private func temporaryStore() throws -> (DraftStore, URL, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("retirement.sqlite")
        return (try DraftStore(url: url), url, directory)
    }
    /// Present and confirm through the session, as an ordinary caller must.
    private func confirmed(_ e: BuildSettingsEdit, draftID: UUID, revision: Int) async throws -> BuildSnapshot {
        let owner = try AlternativeSelectionOwner(storeID: UUID(), draftID: draftID,
                                                  draftRevision: revision, selectionSessionID: UUID())
        let session = BuildSettingsEditSession()
        let review = await session.present(e, owner: owner)
        return try await session.confirm(review, currentOwner: owner, currentEdit: e,
            currentBuild: e.original, currentGraph: e.graph, currentTarget: e.target,
            currentBefore: e.beforeEnvironment, currentAfter: e.afterEnvironment)
    }
    private func currentStore(for build: BuildSnapshot, value: String) async -> (AnalysisStore<String>, AnalysisRequest) {
        let store = AnalysisStore<String>()
        let identity = BuildSettingsAnalysisRetirement.identity(of: build)
        let request = await store.begin(for: identity)
        let received = await store.receive(value, identity: identity, for: request)
        XCTAssertTrue(received)
        return (store, request)
    }
    private func assertUnacknowledged(_ store: AnalysisStore<String>, original: BuildSnapshot,
                                      confirmed: BuildSnapshot, payload: Data,
                                      file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await BuildSettingsAnalysisRetirement.retire(store, original: original,
                                                             confirmed: confirmed, savedPayload: payload)
            XCTFail("Retired analysis without an acknowledged save", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? BuildSettingsEditError, .unacknowledgedSave, file: file, line: line)
        }
    }

    func testIdentityBindsBuildRevisionAndEveryPinnedLock() throws {
        let original = try build()
        let identity = BuildSettingsAnalysisRetirement.identity(of: original)
        XCTAssertEqual(identity.buildID, original.id)
        XCTAssertEqual(identity.revision, "1")
        XCTAssertEqual(Set(identity.versionLocks.keys), Set(original.locks.object!.keys))
        XCTAssertEqual(identity.versionLocks["dependency_graph_revision"], "1")
        XCTAssertEqual(identity.versionLocks["catalog_snapshot_id"], "catalog.fixture.1")
        let next = try edit([set("temperature", "1")], original: original).proposed
        XCTAssertNotEqual(BuildSettingsAnalysisRetirement.identity(of: next), identity)
        XCTAssertEqual(BuildSettingsAnalysisRetirement.identity(of: next).revision, "2")
    }

    func testAcknowledgedSettingsSaveRetiresCurrentPendingAndLateOldAnalysis() async throws {
        let (drafts, url, directory) = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = try build(), id = UUID()
        let first = try await drafts.save(id: id, expectedRevision: nil, title: original.name, payload: original.encoded())
        let (current, oldRequest) = await currentStore(for: original, value: "synthetic old result")
        let pending = AnalysisStore<String>()
        let pendingRequest = await pending.begin(for: BuildSettingsAnalysisRetirement.identity(of: original))

        let e = try edit([set("temperature", "1")], original: original)
        let snapshot = try await confirmed(e, draftID: id, revision: first.revision)
        // Confirmation alone performs no write and retires nothing.
        let untouched = await current.state
        XCTAssertEqual(untouched, .current(request: oldRequest, value: "synthetic old result"))

        let saved = try await drafts.save(id: id, expectedRevision: first.revision,
                                          title: snapshot.name, payload: snapshot.encoded())
        for store in [current, pending] {
            try await BuildSettingsAnalysisRetirement.retire(store, original: original,
                                                             confirmed: snapshot, savedPayload: saved.payload)
        }
        let next = BuildSettingsAnalysisRetirement.identity(of: snapshot)
        let currentState = await current.state, pendingState = await pending.state
        XCTAssertEqual(currentState, .unavailable(identity: next, reason: .notRequested))
        XCTAssertEqual(pendingState, .unavailable(identity: next, reason: .notRequested))
        let lateCurrent = await current.receive("late old", identity: oldRequest.identity, for: oldRequest)
        let latePending = await pending.receive("late old", identity: pendingRequest.identity, for: pendingRequest)
        XCTAssertFalse(lateCurrent); XCTAssertFalse(latePending)

        let reopened = try await DraftStore(url: url).read(id: id)
        XCTAssertEqual(reopened.revision, 2); XCTAssertFalse(reopened.analysisIsCurrent)
        XCTAssertEqual(try BuildTransfer.snapshot(fromDraftJSON: reopened.payload), snapshot)
    }

    func testAcknowledgedObjectiveSaveRetiresOldAnalysis() async throws {
        let (drafts, _, directory) = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = try build(), id = UUID()
        let first = try await drafts.save(id: id, expectedRevision: nil, title: original.name, payload: original.encoded())
        let (store, _) = await currentStore(for: original, value: "synthetic old result")
        let e = try edit([set("max_latency_ms", "4000", nil)], kind: nil, original: original)
        guard case .objectivesRequireFullRecheck = e.impact else { return XCTFail("Objective edit needs full recheck") }
        let snapshot = try await confirmed(e, draftID: id, revision: first.revision)
        let saved = try await drafts.save(id: id, expectedRevision: first.revision,
                                          title: snapshot.name, payload: snapshot.encoded())
        try await BuildSettingsAnalysisRetirement.retire(store, original: original,
                                                         confirmed: snapshot, savedPayload: saved.payload)
        let state = await store.state
        XCTAssertEqual(state, .unavailable(identity: BuildSettingsAnalysisRetirement.identity(of: snapshot),
                                           reason: .notRequested))
    }

    func testRejectedEditsAndUnsavedConfirmationKeepLastValidRevisionAndItsAnalysis() async throws {
        let (drafts, url, directory) = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = try build(), id = UUID()
        let first = try await drafts.save(id: id, expectedRevision: nil, title: original.name, payload: original.encoded())
        let (store, request) = await currentStore(for: original, value: "synthetic old result")
        // Out-of-range and raw-credential values never produce a proposal.
        for change in [try set("temperature", "3"), try set("credential_ref", "\"RAW_FIXTURE_SECRET\"")] {
            XCTAssertThrowsError(try edit([change], original: original))
        }
        // A confirmed but unsaved proposal cannot retire analysis with the old payload.
        let snapshot = try await confirmed(try edit([set("temperature", "1")], original: original),
                                           draftID: id, revision: first.revision)
        await assertUnacknowledged(store, original: original, confirmed: snapshot, payload: first.payload)
        let state = await store.state
        XCTAssertEqual(state, .current(request: request, value: "synthetic old result"))
        let reopened = try await DraftStore(url: url).read(id: id), history = try await drafts.history(id: id)
        XCTAssertEqual(reopened, first); XCTAssertEqual(history.records, [first])
    }

    func testLostCompareAndSaveCannotRetireAnalysisForTheLosingProposal() async throws {
        let (drafts, url, directory) = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = try build(), id = UUID()
        let first = try await drafts.save(id: id, expectedRevision: nil, title: original.name, payload: original.encoded())
        let (store, request) = await currentStore(for: original, value: "synthetic old result")
        let losing = try await confirmed(try edit([set("temperature", "1")], original: original),
                                         draftID: id, revision: first.revision)
        let winning = try await confirmed(try edit([set("precision", "\"int4\"")], original: original),
                                          draftID: id, revision: first.revision)
        let winner = try await DraftStore(url: url).save(id: id, expectedRevision: first.revision,
                                                        title: winning.name, payload: winning.encoded())
        do {
            _ = try await drafts.save(id: id, expectedRevision: first.revision,
                                      title: losing.name, payload: losing.encoded())
            XCTFail("Stale proposal replaced newer save")
        } catch { XCTAssertEqual(error as? DraftStoreError, .conflict) }
        await assertUnacknowledged(store, original: original, confirmed: losing, payload: winner.payload)
        let unchanged = await store.state
        XCTAssertEqual(unchanged, .current(request: request, value: "synthetic old result"))
        // The winner's own acknowledged save does retire the old analysis.
        try await BuildSettingsAnalysisRetirement.retire(store, original: original,
                                                         confirmed: winning, savedPayload: winner.payload)
        let state = await store.state
        XCTAssertEqual(state, .unavailable(identity: BuildSettingsAnalysisRetirement.identity(of: winning),
                                           reason: .notRequested))
    }

    func testRetirementRefusesSameRevisionOtherBuildAndUnreadablePayload() async throws {
        let original = try build()
        let (store, request) = await currentStore(for: original, value: "synthetic old result")
        await assertUnacknowledged(store, original: original, confirmed: original, payload: try original.encoded())
        let other = try build(["id": .string("build.other.fixture"), "revision": .number(2)])
        await assertUnacknowledged(store, original: original, confirmed: other, payload: try other.encoded())
        let next = try edit([set("temperature", "1")], original: original).proposed
        await assertUnacknowledged(store, original: original, confirmed: next, payload: Data("{}".utf8))
        await assertUnacknowledged(store, original: original, confirmed: next, payload: Data())
        let state = await store.state
        XCTAssertEqual(state, .current(request: request, value: "synthetic old result"))
    }
}
