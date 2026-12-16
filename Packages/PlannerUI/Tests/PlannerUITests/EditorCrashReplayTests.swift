#if os(macOS)
import Darwin
import Foundation
import XCTest
import PlannerData
@testable import PlannerUI

/// Real process-termination replay for Apple #69. The parent test starts this same
/// test bundle in a separate `xctest` process, lets the production 750 ms debounce
/// begin an autosave after an undo, then sends SIGKILL at a named boundary. A fresh
/// store and model then recover the durable history in the parent process.
///
/// Synthetic text only. The child role is selected by an environment variable that
/// only the parent sets; in an ordinary run the child entry point returns at once.
private enum CrashReplay {
    static let environmentKey = "PLANNER_EDITOR_CRASH_REPLAY"
    static let draftID = UUID(uuidString: "00000000-0000-0000-0000-000000000069")!
    static let originalTitle = "Synthetic crash replay draft"
    static let originalNotes = "Original synthetic notes"
    static let secondNotes = "Second synthetic notes"
    static let newerNotes = "Newer synthetic edit after restoration"
    static let typedButNotDebounced = "Typed text the debounce never saved"
    static let deadline: TimeInterval = 120

    /// Where the child stops before SIGKILL.
    enum KillPoint: String, CaseIterable {
        /// The debounce fired and the autosave entered storage, but no write began.
        case autosaveBeforeWrite = "autosave-before-write"
        /// The autosave transaction committed; the model never received its acknowledgement.
        case autosaveAfterCommit = "autosave-after-commit"
        /// SIGKILL races the real write: either outcome must be a whole revision.
        case autosaveRacingWrite = "autosave-racing-write"
        /// Typing is waiting for the debounce; no write of it can begin before SIGKILL.
        case pendingDebounce = "pending-debounce"
    }

    struct Role: Codable {
        let database: String
        let markers: String
        let killPoint: String
    }

    static func payload(_ notes: String) throws -> Data { try JSONEncoder().encode(EditorPayload(notes: notes)) }
    static func notes(_ record: DraftRecord) throws -> String {
        try JSONDecoder().decode(EditorPayload.self, from: record.payload).notes
    }
}

/// Appends one line per boundary; the parent polls this file instead of the child's console.
private struct MarkerLog: Sendable {
    let url: URL
    func write(_ line: String) {
        let data = Data((line + "\n").utf8)
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
        try? handle.synchronize()
    }
    func lines() -> [String] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init)
    }
}

/// Passes every call through to SQLite. Once armed, the next save marks its boundary
/// and, for the holding kill points, waits there until the parent ends the process.
private actor KillPointStorage: DraftLibraryStorage {
    let store: DraftStore
    let killPoint: CrashReplay.KillPoint
    let log: MarkerLog
    private var armed = false
    init(store: DraftStore, killPoint: CrashReplay.KillPoint, log: MarkerLog) {
        self.store = store; self.killPoint = killPoint; self.log = log
    }
    func arm() { armed = true }
    private func holdUntilKilled() async {
        try? await Task.sleep(for: .seconds(CrashReplay.deadline))
        log.write("child-timeout")
        exit(70) // Never reached when the parent delivers SIGKILL.
    }
    func save(id: UUID, expectedRevision: Int?, title: String, payload: Data) async throws -> DraftRecord {
        guard armed else { return try await store.save(id: id, expectedRevision: expectedRevision, title: title, payload: payload) }
        armed = false
        log.write("autosave-entered expected=\(expectedRevision ?? 0)")
        switch killPoint {
        case .autosaveBeforeWrite, .pendingDebounce:
            await holdUntilKilled()
        case .autosaveAfterCommit:
            let record = try await store.save(id: id, expectedRevision: expectedRevision, title: title, payload: payload)
            log.write("autosave-committed revision=\(record.revision)")
            await holdUntilKilled()
        case .autosaveRacingWrite:
            break
        }
        return try await store.save(id: id, expectedRevision: expectedRevision, title: title, payload: payload)
    }
    func read(id: UUID) async throws -> DraftRecord { try await store.read(id: id) }
    func history(id: UUID, limit: Int, offset: Int) async throws -> DraftPage {
        try await store.history(id: id, limit: limit, offset: offset)
    }
    func restore(id: UUID, revision: Int, expectedRevision: Int) async throws -> DraftRecord {
        try await store.restore(id: id, revision: revision, expectedRevision: expectedRevision)
    }
    func list(limit: Int, offset: Int) async throws -> DraftPage { try await store.list(limit: limit, offset: offset) }
    func duplicate(id: UUID, expectedRevision: Int, newID: UUID) async throws -> DraftRecord {
        try await store.duplicate(id: id, expectedRevision: expectedRevision, newID: newID)
    }
    func delete(id: UUID, expectedRevision: Int) async throws { try await store.delete(id: id, expectedRevision: expectedRevision) }
}

@MainActor
final class EditorCrashReplayTests: XCTestCase {
    // MARK: Child process role

    /// Runs only inside the child process started by the replay tests below.
    func testCrashReplayChildEntryPoint() async throws {
        guard let encoded = ProcessInfo.processInfo.environment[CrashReplay.environmentKey] else { return }
        let role = try JSONDecoder().decode(CrashReplay.Role.self, from: Data(encoded.utf8))
        let log = MarkerLog(url: URL(fileURLWithPath: role.markers))
        let killPoint = try XCTUnwrap(CrashReplay.KillPoint(rawValue: role.killPoint))
        let storage = KillPointStorage(store: try DraftStore(url: URL(fileURLWithPath: role.database)),
                                       killPoint: killPoint, log: log)
        // The public initializer uses the production 750 ms debounce.
        let model = DraftLibraryModel(store: storage)
        await model.open(id: CrashReplay.draftID)
        XCTAssertEqual(model.selected?.revision, 2)
        await model.loadHistory()
        let original = try XCTUnwrap(model.revisions.first { $0.revision == 1 })
        await model.restore(original)
        XCTAssertEqual(model.selected?.restoredFrom, 1)
        log.write("restored revision=\(model.selected?.revision ?? 0)")

        // A newer edit after restoration is saved only by the production debounce.
        model.notes = CrashReplay.newerNotes
        try await waitUntil { !model.dirty && !model.busy && model.selected?.revision == 4 }
        log.write("newer-edit-acknowledged revision=4")

        if killPoint == .pendingDebounce {
            // If a slow host lets the debounce fire before SIGKILL, the armed save
            // still stops before any write: the typing never reaches storage.
            await storage.arm()
            model.notes = CrashReplay.typedButNotDebounced
            log.write("typing-pending-debounce")
            try await Task.sleep(for: .seconds(CrashReplay.deadline))
            log.write("child-timeout"); exit(70)
        }
        // Undo the newer edit, returning the editor to the restored text. The
        // debounce then autosaves that undo through the armed storage boundary.
        await storage.arm()
        XCTAssertTrue(model.canUndo)
        model.undo()
        XCTAssertEqual(model.notes, CrashReplay.originalNotes)
        log.write("undo-applied")
        try await waitUntil { !model.dirty && !model.busy && model.selected?.revision == 5 }
        log.write("undo-acknowledged revision=5")
        try await Task.sleep(for: .seconds(CrashReplay.deadline))
        log.write("child-timeout"); exit(70)
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        let limit = Date().addingTimeInterval(CrashReplay.deadline)
        while !condition() {
            guard Date() < limit else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    // MARK: Parent replay

    private struct Replay {
        let folder: URL
        let database: URL
        let log: MarkerLog
        let markers: [String]
    }

    private func runChild(until killPoint: CrashReplay.KillPoint, marker: String) async throws -> Replay {
        try XCTSkipIf(ProcessInfo.processInfo.environment[CrashReplay.environmentKey] != nil)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let database = folder.appendingPathComponent("drafts.sqlite")
        let markerURL = folder.appendingPathComponent("markers.log")
        XCTAssertTrue(FileManager.default.createFile(atPath: markerURL.path, contents: Data()))
        do { // Seed two acknowledged revisions, then release this connection before the child opens.
            let store = try DraftStore(url: database)
            let first = try await store.save(id: CrashReplay.draftID, expectedRevision: nil,
                                             title: CrashReplay.originalTitle, payload: CrashReplay.payload(CrashReplay.originalNotes))
            _ = try await store.save(id: first.id, expectedRevision: first.revision,
                                     title: CrashReplay.originalTitle, payload: CrashReplay.payload(CrashReplay.secondNotes))
        }
        let role = CrashReplay.Role(database: database.path, markers: markerURL.path, killPoint: killPoint.rawValue)
        var environment = ProcessInfo.processInfo.environment
        environment[CrashReplay.environmentKey] = String(decoding: try JSONEncoder().encode(role), as: UTF8.self)
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        child.arguments = ["xctest", "-XCTest", "PlannerUITests.EditorCrashReplayTests/testCrashReplayChildEntryPoint",
                           Bundle(for: EditorCrashReplayTests.self).bundlePath]
        child.environment = environment
        let output = folder.appendingPathComponent("child-output.log")
        FileManager.default.createFile(atPath: output.path, contents: Data())
        let outputHandle = try FileHandle(forWritingTo: output)
        child.standardOutput = outputHandle; child.standardError = outputHandle
        try child.run()
        let log = MarkerLog(url: markerURL)
        let limit = Date().addingTimeInterval(CrashReplay.deadline)
        while !log.lines().contains(where: { $0.hasPrefix(marker) }) {
            guard child.isRunning, Date() < limit else {
                if child.isRunning { kill(child.processIdentifier, SIGKILL) }
                child.waitUntilExit(); try? outputHandle.close()
                let console = (try? String(contentsOf: output, encoding: .utf8)) ?? ""
                XCTFail("Child did not reach \(marker). Markers: \(log.lines()). Exit: \(child.terminationStatus). Output tail: \(console.suffix(4000))")
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        // SIGKILL cannot be caught: no deinit, flush, scene-phase save or cleanup runs.
        XCTAssertEqual(kill(child.processIdentifier, SIGKILL), 0)
        child.waitUntilExit(); try? outputHandle.close()
        XCTAssertEqual(child.terminationReason, .uncaughtSignal)
        XCTAssertEqual(child.terminationStatus, SIGKILL)
        return Replay(folder: folder, database: database, log: log, markers: log.lines())
    }

    /// The system SQLite shell is an independent reader of the file the child left behind.
    private func assertIntegrity(_ database: URL) throws {
        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        check.arguments = [database.path, "PRAGMA integrity_check;"]
        let pipe = Pipe(); check.standardOutput = pipe
        try check.run(); check.waitUntilExit()
        let result = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertEqual(result.trimmingCharacters(in: .whitespacesAndNewlines), "ok")
    }

    /// Reopen with a fresh connection and model. Returns the durable current record.
    private func recover(_ replay: Replay, expectedRevisions: [Int]) async throws -> DraftRecord {
        try assertIntegrity(replay.database)
        let store = try DraftStore(url: replay.database)
        let current = try await store.read(id: CrashReplay.draftID)
        let history = try await store.history(id: CrashReplay.draftID)
        XCTAssertEqual(history.unreadableCount, 0)
        XCTAssertEqual(history.records.map(\.revision), expectedRevisions)
        XCTAssertEqual(history.records.first, current)
        // The newer edit acknowledged before the kill is never lost or rewritten.
        let newer = try XCTUnwrap(history.records.first { $0.revision == 4 })
        XCTAssertEqual(try CrashReplay.notes(newer), CrashReplay.newerNotes)
        XCTAssertNil(newer.restoredFrom)
        // The restoration stays distinguishable from ordinary edits, and no stored
        // revision is presented as current compatibility or pricing evidence.
        let restored = try XCTUnwrap(history.records.first { $0.revision == 3 })
        XCTAssertEqual(restored.restoredFrom, 1)
        XCTAssertEqual(try CrashReplay.notes(restored), CrashReplay.originalNotes)
        XCTAssertEqual(history.records.filter { $0.restoredFrom != nil }.map(\.revision), [3])
        XCTAssertTrue(history.records.allSatisfy { !$0.analysisIsCurrent })

        // Relaunch: the editor opens only committed content and resurrects no undo stack.
        let model = DraftLibraryModel(store: store, autosaveWait: nil)
        await model.refresh()
        XCTAssertEqual(model.records, [current])
        await model.open(id: CrashReplay.draftID)
        XCTAssertEqual(model.selected, current)
        XCTAssertEqual(model.notes, try CrashReplay.notes(current))
        XCTAssertFalse(model.dirty)
        XCTAssertFalse(model.canUndo)
        XCTAssertFalse(model.canRedo)
        XCTAssertEqual(model.status, "Saved locally")
        XCTAssertNil(model.notice)
        XCTAssertNil(model.restorationNotice)
        await model.loadHistory()
        XCTAssertEqual(model.revisions.map(\.revision), expectedRevisions)
        XCTAssertEqual(model.revisions.first { $0.revision == 3 }?.restoredFrom, 1)

        // Work continues on the recovered revision without a stale compare-and-swap conflict.
        model.notes = "Edit after recovery"
        await model.save()
        XCTAssertFalse(model.dirty)
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.selected?.revision, current.revision + 1)
        let continued = try await store.read(id: CrashReplay.draftID)
        XCTAssertEqual(try CrashReplay.notes(continued), "Edit after recovery")
        return current
    }

    func testKillDuringUndoAutosaveBeforeWriteKeepsNewerEdit() async throws {
        let replay = try await runChild(until: .autosaveBeforeWrite, marker: "autosave-entered")
        defer { try? FileManager.default.removeItem(at: replay.folder) }
        XCTAssertTrue(replay.markers.contains("newer-edit-acknowledged revision=4"))
        XCTAssertTrue(replay.markers.contains("undo-applied"))
        XCTAssertTrue(replay.markers.contains("autosave-entered expected=4"))
        let current = try await recover(replay, expectedRevisions: [4, 3, 2, 1])
        // The unacknowledged undo is lost; the newer saved work is current.
        XCTAssertEqual(try CrashReplay.notes(current), CrashReplay.newerNotes)
    }

    func testKillAfterUndoAutosaveCommitsBeforeAcknowledgementKeepsBothRevisions() async throws {
        let replay = try await runChild(until: .autosaveAfterCommit, marker: "autosave-committed")
        defer { try? FileManager.default.removeItem(at: replay.folder) }
        XCTAssertTrue(replay.markers.contains("autosave-committed revision=5"))
        XCTAssertFalse(replay.markers.contains("undo-acknowledged revision=5"))
        let current = try await recover(replay, expectedRevisions: [5, 4, 3, 2, 1])
        // The undo is an ordinary new revision with restored text, not a restoration.
        XCTAssertEqual(try CrashReplay.notes(current), CrashReplay.originalNotes)
        XCTAssertNil(current.restoredFrom)
    }

    func testKillRacingUndoAutosaveLeavesOneWholeRevision() async throws {
        let replay = try await runChild(until: .autosaveRacingWrite, marker: "autosave-entered")
        defer { try? FileManager.default.removeItem(at: replay.folder) }
        try assertIntegrity(replay.database)
        let probe = try await DraftStore(url: replay.database).read(id: CrashReplay.draftID)
        // SIGKILL lands before, during or after the transaction; SQLite's journal
        // must leave exactly one of the two whole states.
        switch probe.revision {
        case 4:
            let current = try await recover(replay, expectedRevisions: [4, 3, 2, 1])
            XCTAssertEqual(try CrashReplay.notes(current), CrashReplay.newerNotes)
        case 5:
            let current = try await recover(replay, expectedRevisions: [5, 4, 3, 2, 1])
            XCTAssertEqual(try CrashReplay.notes(current), CrashReplay.originalNotes)
        default:
            XCTFail("Unexpected durable revision \(probe.revision) after racing SIGKILL")
        }
    }

    func testKillWhileDebounceIsPendingLosesOnlyUnhandedTyping() async throws {
        let replay = try await runChild(until: .pendingDebounce, marker: "typing-pending-debounce")
        defer { try? FileManager.default.removeItem(at: replay.folder) }
        XCTAssertTrue(replay.markers.contains("newer-edit-acknowledged revision=4"))
        XCTAssertFalse(replay.markers.contains { $0.hasPrefix("autosave-committed") })
        let current = try await recover(replay, expectedRevisions: [4, 3, 2, 1])
        // Documented limitation: text that never reached storage is not recovered.
        XCTAssertEqual(try CrashReplay.notes(current), CrashReplay.newerNotes)
        XCTAssertNotEqual(try CrashReplay.notes(current), CrashReplay.typedButNotDebounced)
    }
}
#endif
