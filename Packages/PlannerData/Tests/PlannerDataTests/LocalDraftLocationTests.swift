import XCTest
import Foundation
@testable import PlannerData

/// Pick-Your-AI/pick-your-ai-apple#99 (partial): every store location and file gets protection explicitly.
final class LocalDraftLocationTests: XCTestCase, @unchecked Sendable {
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var urls: [URL] = []
        func append(_ url: URL) { lock.lock(); urls.append(url.standardizedFileURL); lock.unlock() }
        var names: [String] { lock.lock(); defer { lock.unlock() }; return urls.map(\.lastPathComponent) }
    }
    private struct Refused: Error {}

    private func root() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    func testAMissingDirectoryIsCreatedAndProtectedBeforeAnyStoreExists() throws {
        let recorder = Recorder()
        let directory = try root().appendingPathComponent("LocalDrafts", isDirectory: true)
        let location = try LocalDraftLocation.prepare(directory: directory, protect: { recorder.append($0) })
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)
        XCTAssertEqual(recorder.names, ["LocalDrafts"])
        XCTAssertEqual(location.storeURL.lastPathComponent, "drafts.sqlite")
    }

    func testAnExistingDirectoryAndLeftoverStoreFilesAreProtectedAgain() throws {
        let recorder = Recorder()
        let directory = try root()
        for name in ["drafts.sqlite", "drafts.sqlite-journal", "unrelated.txt"] {
            XCTAssertTrue(FileManager.default.createFile(atPath: directory.appendingPathComponent(name).path,
                                                         contents: Data("x".utf8)))
        }
        _ = try LocalDraftLocation.prepare(directory: directory, protect: { recorder.append($0) })
        XCTAssertEqual(recorder.names, [directory.lastPathComponent, "drafts.sqlite", "drafts.sqlite-journal"])
    }

    func testADatabaseCreatedByTheStoreIsProtectedExplicitlyAfterOpening() async throws {
        let recorder = Recorder()
        let location = try LocalDraftLocation.prepare(directory: try root(), protect: { recorder.append($0) })
        let store = try DraftStore(url: location.storeURL)
        _ = try await store.save(id: UUID(), expectedRevision: nil, title: "Draft", payload: Data("{}".utf8))
        try location.protectExistingStoreFiles()
        XCTAssertEqual(recorder.names.last, "drafts.sqlite")
        XCTAssertEqual(recorder.names.filter { $0 == "drafts.sqlite" }.count, 1)
    }

    func testAProtectionFailureRefusesTheLocationWithoutAPathInTheError() throws {
        let directory = try root()
        XCTAssertTrue(FileManager.default.createFile(atPath: directory.appendingPathComponent("drafts.sqlite").path,
                                                     contents: Data()))
        for failing in [directory.lastPathComponent, "drafts.sqlite"] {
            XCTAssertThrowsError(try LocalDraftLocation.prepare(directory: directory, protect: { url in
                if url.lastPathComponent == failing { throw Refused() }
            })) { error in
                XCTAssertEqual(error as? LocalDraftLocationError, .protectionUnavailable)
                XCTAssertFalse(String(describing: error).contains(directory.path))
            }
        }
    }

    func testASymlinkedDirectoryIsRefusedBeforeAnyProtectionCall() throws {
        let recorder = Recorder()
        let base = try root()
        let real = base.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let link = base.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        XCTAssertThrowsError(try LocalDraftLocation.prepare(directory: link, protect: { recorder.append($0) })) {
            XCTAssertEqual($0 as? LocalDraftLocationError, .unsafeLocation)
        }
        XCTAssertEqual(recorder.names, [])
    }

    func testASymlinkedStoreFileIsRefused() throws {
        let directory = try root()
        let outside = try root().appendingPathComponent("elsewhere.sqlite")
        XCTAssertTrue(FileManager.default.createFile(atPath: outside.path, contents: Data()))
        try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("drafts.sqlite-journal"),
                                                   withDestinationURL: outside)
        XCTAssertThrowsError(try LocalDraftLocation.prepare(directory: directory, protect: { _ in })) {
            XCTAssertEqual($0 as? LocalDraftLocationError, .unsafeLocation)
        }
    }

    func testAFileWhereTheDirectoryShouldBeIsRefused() throws {
        let file = try root().appendingPathComponent("LocalDrafts")
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data()))
        XCTAssertThrowsError(try LocalDraftLocation.prepare(directory: file, protect: { _ in })) {
            XCTAssertEqual($0 as? LocalDraftLocationError, .unsafeLocation)
        }
    }

    /// The real step must succeed and must never leave another class. The iOS Simulator reports no
    /// class at all (observed in CI), so reading the exact class back needs a physical device.
    func testTheRealProtectionStepRunsAndLeavesNoOtherClass() async throws {
        let location = try LocalDraftLocation.prepare(directory: try root().appendingPathComponent("LocalDrafts"))
        let store = try DraftStore(url: location.storeURL)
        _ = try await store.save(id: UUID(), expectedRevision: nil, title: "Draft", payload: Data("{}".utf8))
        try location.protectExistingStoreFiles()
        for url in [location.directory, location.storeURL] {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            XCTAssertEqual(attributes[.type] as? FileAttributeType,
                           url == location.directory ? FileAttributeType.typeDirectory : FileAttributeType.typeRegular)
            if let reported = attributes[.protectionKey] as? FileProtectionType {
                XCTAssertEqual(reported, LocalDraftLocation.protection)
            }
        }
    }
}
