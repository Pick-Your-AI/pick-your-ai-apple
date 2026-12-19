import Foundation
import XCTest
import PlannerData
@testable import PlannerTransfer

/// Pick-Your-AI/pick-your-ai-apple#83 (partial): viewing a share never mutates it or a local draft.
final class SharedBuildViewTests: XCTestCase, @unchecked Sendable {
    private let pin = SharedBuildPin(buildID: "build.fixture.1", revision: 1)
    private let timestamp = "2026-12-11T00:00:00Z"
    private let unavailableStates: [SharedBuildAvailability] = [.revoked, .expired, .inaccessible, .unavailableVersion]

    /// The canonical fixture as the public export projection a share would carry.
    private func sharedBytes(_ change: ((inout [String: JSONValue]) -> Void)? = nil) throws -> Data {
        var parser = try JSONParser(Data(contentsOf: Bundle.module.url(forResource: "build", withExtension: "json")!))
        var source = try XCTUnwrap(parser.parse().object)
        source["selections"] = .array(source["selections"]!.array!.map { selection in
            var item = selection.object!
            var settings = item["settings"]!.object!
            settings.removeValue(forKey: "index_name")
            item["settings"] = .object(settings)
            return .object(item)
        })
        change?(&source)
        let draft = try BuildTransfer.snapshot(fromDraftJSON: JSONEncoder().encode(JSONValue.object(source)))
        return try BuildTransfer.export(draft, publicOwnerAlias: "public.alias")
    }

    func testAnAvailableShareShowsExactlyThePinnedRevisionWithNoticesKeptSeparate() throws {
        let bytes = try sharedBytes()
        let notices = [SharedBuildNotice(kind: .newerRevision(2), summary: "A newer revision exists"),
                       SharedBuildNotice(kind: .correction, summary: "A cost source was corrected")]
        let view = try SharedBuildView.open(bytes, pin: pin, availability: .available, notices: notices)
        let snapshot = try XCTUnwrap(view.pinnedSnapshot)
        XCTAssertEqual(snapshot, try BuildTransfer.preview(bytes).snapshot)
        XCTAssertEqual(snapshot.id, "build.fixture.1")
        XCTAssertEqual(view.notices, notices)
        XCTAssertNil(snapshot.value.object?["notices"])
    }

    func testABuildOtherThanThePinIsRefused() throws {
        let bytes = try sharedBytes()
        for other in [SharedBuildPin(buildID: "build.fixture.1", revision: 2),
                      SharedBuildPin(buildID: "build.other", revision: 1)] {
            XCTAssertThrowsError(try SharedBuildView.open(bytes, pin: other, availability: .available)) {
                XCTAssertEqual($0 as? SharedBuildError, .pinMismatch)
            }
        }
    }

    func testAnUnavailableShareKeepsOnlyItsPinAndStateAndDoesNotReadTheBytes() throws {
        for state in unavailableStates {
            for data in [try sharedBytes(), Data("not json".utf8), nil] {
                let view = try SharedBuildView.open(data, pin: pin, availability: state)
                XCTAssertEqual(view.availability, state)
                XCTAssertEqual(view.pin, pin)
                XCTAssertNil(view.pinnedSnapshot)
                XCTAssertThrowsError(try view.fork(localOwner: "local.owner", timestamp: timestamp)) {
                    XCTAssertEqual($0 as? TransferError, .invalidFork)
                }
            }
        }
    }

    func testAnAvailableShareUsesTheImportPreviewRules() throws {
        XCTAssertThrowsError(try SharedBuildView.open(nil, pin: pin, availability: .available)) {
            XCTAssertEqual($0 as? TransferError, .malformed)
        }
        var parser = try JSONParser(sharedBytes())
        var object = try XCTUnwrap(parser.parse().object)
        object["notes"] = .string("private text")
        XCTAssertThrowsError(try SharedBuildView.open(JSONEncoder().encode(JSONValue.object(object)),
                                                      pin: pin, availability: .available)) {
            XCTAssertEqual($0 as? TransferError, .sensitiveContent)
        }
    }

    func testANoticeMustNameANewerRevision() throws {
        for revision in [0, 1] {
            XCTAssertThrowsError(try SharedBuildView.open(sharedBytes(), pin: pin, availability: .available,
                                                          notices: [SharedBuildNotice(kind: .newerRevision(revision),
                                                                                      summary: "Stale")])) {
                XCTAssertEqual($0 as? SharedBuildError, .invalidNotice)
            }
        }
    }

    func testAForkIsANewDraftAndLeavesThePinnedSnapshotUnchanged() throws {
        let view = try SharedBuildView.open(sharedBytes(), pin: pin, availability: .available)
        let before = try XCTUnwrap(view.pinnedSnapshot)
        let fork = try view.fork(localOwner: "local.owner", timestamp: timestamp)
        XCTAssertNotEqual(fork.id, pin.buildID)
        XCTAssertEqual(fork.value.object?["revision"], .number(1))
        XCTAssertEqual(fork.value.object?["owner_ref"], .string("local.owner"))
        XCTAssertEqual(view.pinnedSnapshot, before)
        XCTAssertEqual(before.value.object?["owner_ref"], .string("public.alias"))
    }

    func testViewingRevokedAndAvailableSharesLeavesAHeldLocalDraftUnchanged() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try DraftStore(url: directory.appendingPathComponent("drafts.sqlite"))
        let draftID = UUID()
        let held = try await store.save(id: draftID, expectedRevision: nil, title: "My draft", payload: Data("{}".utf8))
        let bytes = try sharedBytes()
        _ = try SharedBuildView.open(bytes, pin: pin, availability: .revoked)
        let view = try SharedBuildView.open(bytes, pin: pin, availability: .available)
        _ = try view.fork(localOwner: "local.owner", timestamp: timestamp)
        let after = try await store.read(id: draftID)
        XCTAssertEqual(after, held)
        XCTAssertEqual(try BuildTransfer.preview(bytes).snapshot, view.pinnedSnapshot)
    }
}
