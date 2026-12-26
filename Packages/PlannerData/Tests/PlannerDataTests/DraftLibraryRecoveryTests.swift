import XCTest
import Foundation
import CSQLite
@testable import PlannerData

/// Apple #80: library operations beside corrupt records in a large library.
/// Every fixture is synthetic and temporary. "Restart" means a new store and
/// connection over the same file; it is not a device or OS process lifecycle.
final class DraftLibraryRecoveryTests: XCTestCase, @unchecked Sendable {
    private struct InjectedFault: Error {}
    private let empty = Data("{}".utf8)
    private let bulkCount = 2_000

    // Fixed identities sort next to each other, so each target sits directly
    // beside a corrupt record in the library's stable ID order.
    private let corruptPayload = UUID(uuidString: "00000000-0000-4000-8000-000000000010")!
    private let renameTarget = UUID(uuidString: "00000000-0000-4000-8000-000000000011")!
    private let corruptTitle = UUID(uuidString: "00000000-0000-4000-8000-000000000020")!
    private let deleteTarget = UUID(uuidString: "00000000-0000-4000-8000-000000000021")!
    private let missingHead = UUID(uuidString: "00000000-0000-4000-8000-000000000030")!
    private let duplicateSource = UUID(uuidString: "00000000-0000-4000-8000-000000000031")!
    private let duplicateID = UUID(uuidString: "00000000-0000-4000-8000-000000000032")!
    private let historied = UUID(uuidString: "00000000-0000-4000-8000-000000000040")!
    private let retired = UUID(uuidString: "00000000-0000-4000-8000-000000000050")!

    private var corruptIDs: [UUID] { [corruptPayload, corruptTitle, missingHead] }
    private var targetIDs: [UUID] { [renameTarget, deleteTarget, duplicateSource, duplicateID] }

    private func location() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("drafts.sqlite")
    }
    private func sql(_ url: URL, _ statement: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, statement, nil, nil, nil), SQLITE_OK)
    }
    /// Rows rendered with quote() and hex BLOB casts, so invalid UTF-8 and type
    /// changes compare exactly without decoding through the store.
    private func rows(_ url: URL, _ query: String) throws -> [String] {
        var db: OpaquePointer?; var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { sqlite3_finalize(stmt); sqlite3_close(db) }
        XCTAssertEqual(sqlite3_prepare_v2(db, query, -1, &stmt, nil), SQLITE_OK)
        var result: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            result.append(sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? "NULL")
        }
        return result
    }
    private func list(_ ids: [UUID]) -> String { ids.map { "'\($0.uuidString)'" }.joined(separator: ",") }
    /// Every head, history row and retired identity except the named drafts.
    private func snapshot(_ url: URL, excluding ids: [UUID] = []) throws -> [String] {
        let excluded = ids.isEmpty ? "''" : list(ids)
        return try rows(url, """
            SELECT 'd|'||quote(id)||'|'||typeof(revision)||'|'||quote(revision) FROM drafts
            WHERE id NOT IN (\(excluded)) ORDER BY id
            """) + rows(url, """
            SELECT 'r|'||quote(draft_id)||'|'||quote(revision)||'|'||typeof(title)||'|'||quote(CAST(title AS BLOB))
                   ||'|'||typeof(payload)||'|'||quote(payload)||'|'||quote(restored_from) FROM revisions
            WHERE draft_id NOT IN (\(excluded)) ORDER BY draft_id, revision
            """) + rows(url, "SELECT 'x|'||quote(id) FROM retired_drafts WHERE id NOT IN (\(excluded)) ORDER BY id")
    }
    private func integrity(_ url: URL) throws -> [String] {
        try rows(url, "PRAGMA integrity_check") + rows(url, "PRAGMA user_version")
    }

    /// Builds a library of bulk drafts, store-made drafts with history,
    /// restoration provenance and a retired identity, then corrupts three heads.
    private func library() async throws -> (URL, Set<UUID>) {
        let url = try location(); let store = try DraftStore(url: url)
        for id in corruptIDs + [renameTarget, deleteTarget, duplicateSource] {
            try await store.save(id: id, expectedRevision: nil, title: "near corrupt", payload: Data("{\"slot\":1}".utf8))
        }
        try await store.save(id: historied, expectedRevision: nil, title: "one", payload: Data("{\"v\":1}".utf8))
        try await store.save(id: historied, expectedRevision: 1, title: "two", payload: Data("{\"v\":2}".utf8))
        try await store.restore(id: historied, revision: 1, expectedRevision: 2)
        try await store.save(id: retired, expectedRevision: nil, title: "gone", payload: empty)
        try await store.delete(id: retired, expectedRevision: 1)
        var bulk = Set<UUID>(); var statement = "BEGIN;"
        while bulk.count < bulkCount {
            let id = UUID()
            guard bulk.insert(id).inserted else { continue }
            statement += """
                INSERT INTO drafts(id,revision) VALUES('\(id.uuidString)',1);
                INSERT INTO revisions(draft_id,revision,title,payload) VALUES('\(id.uuidString)',1,'bulk \(bulk.count)',
                  CAST('{"notes":"synthetic \(bulk.count)","price":"1.10"}' AS BLOB));
                """
        }
        try sql(url, statement + "COMMIT;")
        try sql(url, """
            UPDATE revisions SET payload=X'00' WHERE draft_id='\(corruptPayload.uuidString)';
            UPDATE revisions SET title=CAST(X'ff' AS TEXT) WHERE draft_id='\(corruptTitle.uuidString)';
            DELETE FROM revisions WHERE draft_id='\(missingHead.uuidString)';
            """)
        return (url, bulk.union([renameTarget, deleteTarget, duplicateSource, historied]))
    }
    private func everyPage(_ store: DraftStore, limit: Int) async throws -> (ids: [UUID], unreadable: Int) {
        var ids: [UUID] = []; var unreadable = 0; var offset = 0
        while true {
            let page = try await store.list(limit: limit, offset: offset)
            ids += page.records.map(\.id); unreadable += page.unreadableCount
            let seen = page.records.count + page.unreadableCount
            if seen < limit { break }
            offset += seen
        }
        return (ids, unreadable)
    }

    func testRenameDuplicateAndDeleteBesideCorruptRecordsPreserveUnrelatedRowsAcrossRestart() async throws {
        let (url, readable) = try await library()
        let unrelatedBefore = try snapshot(url, excluding: targetIDs)
        let corruptBefore = try snapshot(url).filter { row in corruptIDs.contains { row.contains($0.uuidString) } }
        XCTAssertEqual(corruptBefore.count, 5) // three heads, two remaining history rows
        do {
            let store = try DraftStore(url: url)
            let renamed = try await store.rename(id: renameTarget, expectedRevision: 1, title: "renamed beside corrupt")
            XCTAssertEqual(renamed.revision, 2)
            let copy = try await store.duplicate(id: duplicateSource, expectedRevision: 1, newID: duplicateID)
            XCTAssertEqual(copy.revision, 1)
            try await store.delete(id: deleteTarget, expectedRevision: 1)
        }
        let restarted = try DraftStore(url: url)
        XCTAssertEqual(try snapshot(url, excluding: targetIDs), unrelatedBefore)
        XCTAssertEqual(try snapshot(url).filter { row in corruptIDs.contains { row.contains($0.uuidString) } }, corruptBefore)
        XCTAssertEqual(try integrity(url), ["ok", "3"])

        let renamed = try await restarted.read(id: renameTarget)
        XCTAssertEqual(renamed.title, "renamed beside corrupt")
        XCTAssertEqual(renamed.payload, Data("{\"slot\":1}".utf8))
        let renameHistory = try await restarted.history(id: renameTarget)
        XCTAssertEqual(renameHistory.records.map(\.title), ["renamed beside corrupt", "near corrupt"])
        XCTAssertFalse(renamed.analysisIsCurrent)
        let copy = try await restarted.read(id: duplicateID)
        let source = try await restarted.read(id: duplicateSource)
        XCTAssertEqual(copy.payload, source.payload)
        XCTAssertEqual(source.revision, 1)
        do { _ = try await restarted.read(id: deleteTarget); XCTFail() }
        catch { XCTAssertEqual(error as? DraftStoreError, .missing) }
        XCTAssertEqual(try rows(url, "SELECT count(*) FROM retired_drafts WHERE id IN (\(list([deleteTarget, retired])))"), ["2"])
        XCTAssertEqual(try rows(url, "SELECT count(*) FROM revisions WHERE draft_id='\(deleteTarget.uuidString)'"), ["0"])
        let provenance = try await restarted.read(id: historied)
        XCTAssertEqual(provenance.revision, 3); XCTAssertEqual(provenance.restoredFrom, 1)

        let pages = try await everyPage(restarted, limit: 500)
        let expected = readable.subtracting([deleteTarget]).union([duplicateID])
        XCTAssertEqual(pages.ids.count, expected.count)
        XCTAssertEqual(Set(pages.ids), expected)
        XCTAssertEqual(pages.unreadable, 3)
    }

    func testOperationsOnCorruptRecordsAreRefusedWithoutChangingStorage() async throws {
        let (url, _) = try await library()
        let before = try snapshot(url)
        let store = try DraftStore(url: url)
        for id in corruptIDs {
            let fresh = UUID()
            let attempts: [() async throws -> Void] = [
                { _ = try await store.read(id: id) },
                { try await store.rename(id: id, expectedRevision: 1, title: "repair") },
                { _ = try await store.duplicate(id: id, expectedRevision: 1, newID: fresh) },
                { try await store.delete(id: id, expectedRevision: 1) },
                { try await store.save(id: id, expectedRevision: 1, title: "overwrite", payload: self.empty) },
                { try await store.save(id: id, expectedRevision: nil, title: "recreate", payload: self.empty) },
            ]
            for (index, attempt) in attempts.enumerated() {
                do { try await attempt(); XCTFail("\(id) attempt \(index) succeeded") }
                catch { XCTAssertEqual(error as? DraftStoreError, .corruptRecord, "\(id) attempt \(index)") }
            }
            do { _ = try await store.read(id: fresh); XCTFail() }
            catch { XCTAssertEqual(error as? DraftStoreError, .missing) }
        }
        XCTAssertEqual(try snapshot(url), before)
        let restarted = try DraftStore(url: url)
        let pages = try await everyPage(restarted, limit: 500)
        XCTAssertEqual(pages.unreadable, 3)
        XCTAssertEqual(try snapshot(url), before)
    }

    func testFailedOperationsBesideCorruptRecordsRollBackThenRetryAfterRestart() async throws {
        let (url, _) = try await library()
        let before = try snapshot(url)
        for point in [StorageFaultPoint.afterHistoryWrite, .beforeCommit] {
            let failing = try DraftStore(url: url, fault: { if $0 == point { throw InjectedFault() } })
            do { try await failing.rename(id: renameTarget, expectedRevision: 1, title: "lost"); XCTFail() }
            catch { XCTAssertTrue(error is InjectedFault) }
            do { _ = try await failing.duplicate(id: duplicateSource, expectedRevision: 1, newID: duplicateID); XCTFail() }
            catch { XCTAssertTrue(error is InjectedFault) }
            if point == .beforeCommit { // delete writes no history, so only the commit boundary applies
                do { try await failing.delete(id: deleteTarget, expectedRevision: 1); XCTFail() }
                catch { XCTAssertTrue(error is InjectedFault) }
            }
            XCTAssertEqual(try snapshot(url), before, "\(point)")
        }
        let restarted = try DraftStore(url: url)
        XCTAssertEqual(try snapshot(url), before)
        try await restarted.rename(id: renameTarget, expectedRevision: 1, title: "retried")
        _ = try await restarted.duplicate(id: duplicateSource, expectedRevision: 1, newID: duplicateID)
        try await restarted.delete(id: deleteTarget, expectedRevision: 1)
        let unrelated = before.filter { row in !targetIDs.contains { row.contains($0.uuidString) } }
        XCTAssertEqual(try snapshot(url, excluding: targetIDs), unrelated)
        let renamed = try await restarted.read(id: renameTarget)
        XCTAssertEqual(renamed.title, "retried")
        XCTAssertEqual(try integrity(url), ["ok", "3"])
    }

    func testPagingAcrossRestartVisitsEveryReadableDraftOnceAndCountsEachCorruptOne() async throws {
        let (url, readable) = try await library()
        let store = try DraftStore(url: url)
        for limit in [1, 37, 500] {
            let pages = try await everyPage(store, limit: limit)
            XCTAssertEqual(pages.ids.count, readable.count, "limit \(limit)")
            XCTAssertEqual(Set(pages.ids), readable, "limit \(limit)")
            XCTAssertEqual(pages.unreadable, 3, "limit \(limit)")
        }
        // A stable order means a later offset never repeats an earlier record.
        let first = try await store.list(limit: 500, offset: 0)
        let second = try await store.list(limit: 500, offset: 500)
        XCTAssertTrue(Set(first.records.map(\.id)).isDisjoint(with: second.records.map(\.id)))
        XCTAssertEqual(first.unreadableCount, 3) // fixed low IDs sort into the first page
        let restarted = try DraftStore(url: url)
        let again = try await everyPage(restarted, limit: 37)
        let original = try await everyPage(store, limit: 37)
        XCTAssertEqual(again.ids, original.ids)
    }

    func testCorruptHistoryRevisionDoesNotBlockRenameDuplicateOrDeleteOfItsDraft() async throws {
        let url = try location(); let store = try DraftStore(url: url)
        let id = UUID(); let neighbor = UUID(); let copyID = UUID()
        try await store.save(id: neighbor, expectedRevision: nil, title: "neighbor", payload: Data("{\"n\":1}".utf8))
        try await store.save(id: id, expectedRevision: nil, title: "first", payload: Data("{\"v\":1}".utf8))
        try await store.save(id: id, expectedRevision: 1, title: "second", payload: Data("{\"v\":2}".utf8))
        try sql(url, "UPDATE revisions SET payload=X'00' WHERE draft_id='\(id.uuidString)' AND revision=1")
        let neighborBefore = try snapshot(url, excluding: [id, copyID])

        let renamed = try await store.rename(id: id, expectedRevision: 2, title: "renamed")
        XCTAssertEqual(renamed.revision, 3); XCTAssertEqual(renamed.payload, Data("{\"v\":2}".utf8))
        let history = try await store.history(id: id)
        XCTAssertEqual(history.records.map(\.revision), [3, 2]); XCTAssertEqual(history.unreadableCount, 1)
        do { try await store.restore(id: id, revision: 1, expectedRevision: 3); XCTFail() }
        catch { XCTAssertEqual(error as? DraftStoreError, .corruptRecord) }

        let copy = try await store.duplicate(id: id, expectedRevision: 3, newID: copyID)
        let copyHistory = try await store.history(id: copyID)
        XCTAssertEqual(copy.payload, renamed.payload)
        XCTAssertEqual(copyHistory.records.count, 1); XCTAssertEqual(copyHistory.unreadableCount, 0)

        try await store.delete(id: id, expectedRevision: 3)
        let restarted = try DraftStore(url: url)
        XCTAssertEqual(try rows(url, "SELECT count(*) FROM revisions WHERE draft_id='\(id.uuidString)'"), ["0"])
        XCTAssertEqual(try snapshot(url, excluding: [id, copyID]), neighborBefore)
        let page = try await restarted.list()
        XCTAssertEqual(Set(page.records.map(\.id)), [neighbor, copyID]); XCTAssertEqual(page.unreadableCount, 0)
        do { try await restarted.save(id: id, expectedRevision: nil, title: "revived", payload: empty); XCTFail() }
        catch { XCTAssertEqual(error as? DraftStoreError, .conflict) }
    }
}
