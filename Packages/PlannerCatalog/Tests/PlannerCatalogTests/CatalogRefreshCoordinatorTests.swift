import Foundation
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import PlannerCatalog

/// Synthetic header-only fixtures exercise refresh mechanics for #88: cancellation after a
/// partial download, resume, bounded retries, deadlines and scheduling requests. They do
/// not exercise schema conformance, a live service or the OS scheduler itself.
final class CatalogRefreshCoordinatorTests: XCTestCase, @unchecked Sendable {
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    private struct Pair: Sendable {
        let manifest: CacheManifest
        let artifacts: [CatalogArtifact: Data]
    }

    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var _requests: [CatalogArtifact] = []
        private var _sleeps: [TimeInterval] = []
        private var _now: Date
        init(now: Date) { _now = now }
        var requests: [CatalogArtifact] { lock.lock(); defer { lock.unlock() }; return _requests }
        var sleeps: [TimeInterval] { lock.lock(); defer { lock.unlock() }; return _sleeps }
        var now: Date { lock.lock(); defer { lock.unlock() }; return _now }
        func request(_ kind: CatalogArtifact) { lock.lock(); _requests.append(kind); lock.unlock() }
        func slept(_ seconds: TimeInterval) {
            lock.lock(); _sleeps.append(seconds); _now = _now.addingTimeInterval(seconds); lock.unlock()
        }
        func countRequests(_ kind: CatalogArtifact) -> Int { requests.filter { $0 == kind }.count }
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func pair(_ revision: Int) throws -> Pair {
        #if !canImport(CryptoKit)
        throw XCTSkip("CryptoKit hashing requires Apple SDK; behavioral tests run on macOS CI")
        #else
        var artifacts: [CatalogArtifact: Data] = [:]
        var pins: [ArtifactPin] = []
        for kind in CatalogArtifact.allCases {
            let identity = ArtifactIdentity(schemaVersion: "1.0.0", id: "synthetic-demo-\(kind.rawValue)",
                                            revision: revision, capturedAt: "2026-12-16T00:00:00Z")
            let data = try JSONEncoder().encode(identity)
            artifacts[kind] = data
            pins.append(ArtifactPin(kind: kind, identity: identity, sha256: try CatalogCache.sha256(data)))
        }
        return Pair(manifest: CacheManifest(pins: pins), artifacts: artifacts)
        #endif
    }

    private struct Fixture {
        let cacheDirectory: URL
        let stagingDirectory: URL
        let old: Pair
        var envelopeURL: URL { cacheDirectory.appendingPathComponent("active-preview-v1.json") }
        var stagingURL: URL { stagingDirectory.appendingPathComponent("refresh-staging-v1.json") }

        func cache() throws -> CatalogCache {
            try CatalogCache(directory: cacheDirectory, validateContract: { _, _ in })
        }
    }

    /// A cache whose active release is the complete revision-1 pair.
    private func fixture() async throws -> Fixture {
        let root = try directory()
        let fixture = Fixture(cacheDirectory: root.appendingPathComponent("cache"),
                              stagingDirectory: root.appendingPathComponent("staging"),
                              old: try pair(1))
        let old = fixture.old
        try await fixture.cache().refresh(old.manifest, mode: .syntheticPreview, now: Self.start) { old.artifacts[$0]! }
        return fixture
    }

    private func coordinator(_ fixture: Fixture, recorder: Recorder,
                             policy: CatalogRefreshPolicy = .standard) throws -> CatalogRefreshCoordinator {
        try CatalogRefreshCoordinator(cache: fixture.cache(), stagingDirectory: fixture.stagingDirectory,
                                      policy: policy, clock: { recorder.now },
                                      sleep: { recorder.slept($0) })
    }

    private func assertActive(_ fixture: Fixture, _ expected: Pair,
                              file: StaticString = #filePath, line: UInt = #line) async throws {
        let loaded = try await fixture.cache().load(mode: .syntheticPreview)
        let active = try XCTUnwrap(loaded, file: file, line: line)
        XCTAssertEqual(active.manifest, expected.manifest, file: file, line: line)
        XCTAssertEqual(active.artifacts, expected.artifacts, file: file, line: line)
        XCTAssertTrue(active.isSynthetic, file: file, line: line)
        if case .unknown = active.currentChecks {} else {
            XCTFail("A refreshed cache must not imply current compatibility or prices", file: file, line: line)
        }
    }

    /// The OS ends background time after the catalog arrived but before the pricebook.
    private func cancelAfterCatalog(_ fixture: Fixture, target: Pair) async throws -> CatalogRefreshReport {
        let recorder = Recorder(now: Self.start)
        let coordinator = try coordinator(fixture, recorder: recorder)
        let report = try await Task {
            try await coordinator.refresh(to: target.manifest, mode: .syntheticPreview) { kind in
                recorder.request(kind)
                if kind == .catalog { withUnsafeCurrentTask { $0?.cancel() } }
                return target.artifacts[kind]!
            }
        }.value
        XCTAssertEqual(recorder.requests, [.catalog])
        return report
    }

    // MARK: - Required case: OS cancellation after a partial download

    func testOSCancellationAfterPartialDownloadKeepsOldReleaseAndResumesOnlyMissingArtifact() async throws {
        let fixture = try await fixture()
        let new = try pair(2)
        let envelopeBefore = try Data(contentsOf: fixture.envelopeURL)

        let cancelled = try await cancelAfterCatalog(fixture, target: new)
        XCTAssertEqual(cancelled.outcome, .cancelled(staged: [.catalog]))
        XCTAssertFalse(cancelled.isCurrent)
        XCTAssertEqual(cancelled.nextEarliestBegin, Self.start.addingTimeInterval(15 * 60))
        // The complete old release is byte-for-byte untouched and still served after
        // a relaunch; the staged catalog is never mixed into it.
        XCTAssertEqual(try Data(contentsOf: fixture.envelopeURL), envelopeBefore)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.stagingURL.path))
        try await assertActive(fixture, fixture.old)
        let historical = try await fixture.cache().load(new.manifest, mode: .syntheticPreview)
        XCTAssertNil(historical, "A partial target must not appear as a retained pair")

        // A later window in a new process resumes: only the missing pricebook is fetched.
        let recorder = Recorder(now: Self.start.addingTimeInterval(3_600))
        let resumed = try await coordinator(fixture, recorder: recorder)
            .refresh(to: new.manifest, mode: .syntheticPreview) { kind in
                recorder.request(kind)
                return new.artifacts[kind]!
            }
        XCTAssertEqual(resumed.outcome, .committed(attempts: 1))
        XCTAssertTrue(resumed.isCurrent)
        XCTAssertEqual(resumed.nextEarliestBegin, recorder.now.addingTimeInterval(6 * 60 * 60))
        XCTAssertEqual(recorder.requests, [.pricebook])
        try await assertActive(fixture, new)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.stagingURL.path))
        // The old pair is still retained as history after the new commit.
        let previous = try await fixture.cache().load(fixture.old.manifest, mode: .syntheticPreview)
        XCTAssertEqual(previous?.artifacts, fixture.old.artifacts)
    }

    func testStagingForAnotherReleaseIsDiscardedBeforeDownloading() async throws {
        let fixture = try await fixture()
        _ = try await cancelAfterCatalog(fixture, target: try pair(2))
        let newer = try pair(3)
        let recorder = Recorder(now: Self.start)
        let report = try await coordinator(fixture, recorder: recorder)
            .refresh(to: newer.manifest, mode: .syntheticPreview) { kind in
                recorder.request(kind)
                return newer.artifacts[kind]!
            }
        XCTAssertEqual(report.outcome, .committed(attempts: 1))
        XCTAssertEqual(recorder.requests, [.catalog, .pricebook])
        try await assertActive(fixture, newer)
    }

    func testTamperedStagedBytesAreDownloadedAgainNotServed() async throws {
        let fixture = try await fixture()
        let new = try pair(2)
        _ = try await cancelAfterCatalog(fixture, target: new)
        // Replace the staged catalog with other bytes while keeping valid JSON.
        var record = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(contentsOf: fixture.stagingURL)) as? [String: Any])
        var artifacts = try XCTUnwrap(record["artifacts"] as? [String: Any])
        artifacts["catalog"] = Data("{\"tampered\":true}".utf8).base64EncodedString()
        record["artifacts"] = artifacts
        try JSONSerialization.data(withJSONObject: record).write(to: fixture.stagingURL)

        let recorder = Recorder(now: Self.start)
        let report = try await coordinator(fixture, recorder: recorder)
            .refresh(to: new.manifest, mode: .syntheticPreview) { kind in
                recorder.request(kind)
                return new.artifacts[kind]!
            }
        XCTAssertEqual(report.outcome, .committed(attempts: 1))
        XCTAssertEqual(recorder.requests, [.catalog, .pricebook])
        try await assertActive(fixture, new)
    }

    func testUnreadableStagingIsIgnored() async throws {
        let fixture = try await fixture()
        let new = try pair(2)
        _ = try await cancelAfterCatalog(fixture, target: new)
        try Data("not json".utf8).write(to: fixture.stagingURL)
        let recorder = Recorder(now: Self.start)
        let report = try await coordinator(fixture, recorder: recorder)
            .refresh(to: new.manifest, mode: .syntheticPreview) { kind in
                recorder.request(kind)
                return new.artifacts[kind]!
            }
        XCTAssertEqual(report.outcome, .committed(attempts: 1))
        XCTAssertEqual(recorder.requests, [.catalog, .pricebook])
    }

    // MARK: - Low connectivity and OS limits

    func testTransientFailuresRetryWithBackoffAndKeepVerifiedArtifacts() async throws {
        let fixture = try await fixture()
        let new = try pair(2)
        let recorder = Recorder(now: Self.start)
        let report = try await coordinator(fixture, recorder: recorder)
            .refresh(to: new.manifest, mode: .syntheticPreview) { kind in
                recorder.request(kind)
                if kind == .pricebook, recorder.countRequests(.pricebook) < 3 {
                    throw URLError(.networkConnectionLost)
                }
                return new.artifacts[kind]!
            }
        XCTAssertEqual(report.outcome, .committed(attempts: 3))
        // The verified catalog is not downloaded again on the retries.
        XCTAssertEqual(recorder.requests, [.catalog, .pricebook, .pricebook, .pricebook])
        XCTAssertEqual(recorder.sleeps, [2, 4])
        try await assertActive(fixture, new)
    }

    func testExhaustedRetriesDeferAndLeaveTheOldReleaseActive() async throws {
        let fixture = try await fixture()
        let new = try pair(2)
        let envelopeBefore = try Data(contentsOf: fixture.envelopeURL)
        let recorder = Recorder(now: Self.start)
        let report = try await coordinator(fixture, recorder: recorder)
            .refresh(to: new.manifest, mode: .syntheticPreview) { kind in
                recorder.request(kind)
                if kind == .pricebook { throw URLError(.notConnectedToInternet) }
                return new.artifacts[kind]!
            }
        XCTAssertEqual(report.outcome, .deferred(staged: [.catalog], attempts: 3))
        XCTAssertEqual(report.nextEarliestBegin, recorder.now.addingTimeInterval(15 * 60))
        XCTAssertEqual(try Data(contentsOf: fixture.envelopeURL), envelopeBefore)
        try await assertActive(fixture, fixture.old)

        // Connectivity returns in a later window; only the pricebook is still needed.
        let later = Recorder(now: Self.start.addingTimeInterval(900))
        let resumed = try await coordinator(fixture, recorder: later)
            .refresh(to: new.manifest, mode: .syntheticPreview) { kind in
                later.request(kind)
                return new.artifacts[kind]!
            }
        XCTAssertEqual(resumed.outcome, .committed(attempts: 1))
        XCTAssertEqual(later.requests, [.pricebook])
        try await assertActive(fixture, new)
    }

    func testDeadlineStopsRetriesThatWouldOutlastTheBackgroundWindow() async throws {
        let fixture = try await fixture()
        let new = try pair(2)
        let recorder = Recorder(now: Self.start)
        let report = try await coordinator(fixture, recorder: recorder)
            .refresh(to: new.manifest, mode: .syntheticPreview,
                     deadline: Self.start.addingTimeInterval(5)) { kind in
                recorder.request(kind)
                throw URLError(.timedOut)
            }
        // Attempt 1 fails at t=0 and waits 2s; attempt 2 fails at t=2 and a 4s wait
        // would pass t=5, so the run stops instead of being killed mid-wait.
        XCTAssertEqual(report.outcome, .deferred(staged: [], attempts: 2))
        XCTAssertEqual(recorder.sleeps, [2])
        try await assertActive(fixture, fixture.old)
    }

    func testCancellationDuringBackoffReportsCancelled() async throws {
        let fixture = try await fixture()
        let new = try pair(2)
        let recorder = Recorder(now: Self.start)
        let coordinator = try CatalogRefreshCoordinator(
            cache: fixture.cache(), stagingDirectory: fixture.stagingDirectory,
            clock: { recorder.now }, sleep: { _ in throw CancellationError() })
        let report = try await coordinator.refresh(to: new.manifest, mode: .syntheticPreview) { kind in
            recorder.request(kind)
            if kind == .pricebook { throw URLError(.timedOut) }
            return new.artifacts[kind]!
        }
        XCTAssertEqual(report.outcome, .cancelled(staged: [.catalog]))
        try await assertActive(fixture, fixture.old)
    }

    func testNonTransientFailureDiscardsStagingAndIsThrown() async throws {
        let fixture = try await fixture()
        let new = try pair(2)
        let recorder = Recorder(now: Self.start)
        do {
            _ = try await coordinator(fixture, recorder: recorder)
                .refresh(to: new.manifest, mode: .syntheticPreview) { kind in
                    recorder.request(kind)
                    return kind == .pricebook ? Data("{\"changed\":true}".utf8) : new.artifacts[kind]!
                }
            XCTFail("Bytes that do not match the pin were accepted")
        } catch { XCTAssertEqual(error as? CatalogCacheError, .digestMismatch) }
        XCTAssertEqual(recorder.requests, [.catalog, .pricebook], "A digest failure must not be retried")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.stagingURL.path))
        try await assertActive(fixture, fixture.old)
    }

    func testAlreadyActiveReleaseMakesNoRequest() async throws {
        let fixture = try await fixture()
        let recorder = Recorder(now: Self.start)
        let old = fixture.old
        let report = try await coordinator(fixture, recorder: recorder)
            .refresh(to: old.manifest, mode: .syntheticPreview) { kind in
                recorder.request(kind)
                return old.artifacts[kind]!
            }
        XCTAssertEqual(report.outcome, .alreadyCurrent)
        XCTAssertEqual(report.nextEarliestBegin, Self.start.addingTimeInterval(6 * 60 * 60))
        XCTAssertEqual(recorder.requests, [])
    }

    func testOverlappingForegroundAndBackgroundRefreshReportsBusy() async throws {
        let fixture = try await fixture()
        let new = try pair(2)
        let recorder = Recorder(now: Self.start)
        let coordinator = try coordinator(fixture, recorder: recorder)
        let entered = AsyncStream<Void>.makeStream()
        let gate = AsyncStream<Void>.makeStream()
        let first = Task {
            try await coordinator.refresh(to: new.manifest, mode: .syntheticPreview) { kind in
                recorder.request(kind)
                if kind == .catalog {
                    entered.continuation.yield()
                    for await _ in gate.stream { break }
                }
                return new.artifacts[kind]!
            }
        }
        var signals = entered.stream.makeAsyncIterator()
        _ = await signals.next()
        let second = try await coordinator.refresh(to: new.manifest, mode: .syntheticPreview) { kind in
            recorder.request(kind)
            return new.artifacts[kind]!
        }
        XCTAssertEqual(second.outcome, .busy)
        gate.continuation.yield()
        let firstReport = try await first.value
        XCTAssertEqual(firstReport.outcome, .committed(attempts: 1))
        XCTAssertEqual(recorder.requests, [.catalog, .pricebook])
        try await assertActive(fixture, new)
    }

    func testProductionModeIsRejectedBeforeAnyRequest() async throws {
        let fixture = try await fixture()
        let recorder = Recorder(now: Self.start)
        let old = fixture.old
        do {
            _ = try await coordinator(fixture, recorder: recorder)
                .refresh(to: old.manifest, mode: .production) { kind in
                    recorder.request(kind)
                    return old.artifacts[kind]!
                }
            XCTFail("Production refresh requires the missing real receipt")
        } catch { XCTAssertEqual(error as? CatalogCacheError, .productionReceiptUnavailable) }
        XCTAssertEqual(recorder.requests, [])
    }

    // MARK: - Policy and classification

    func testPolicyBackoffIsBoundedAndInvalidPoliciesAreRejected() throws {
        let policy = try XCTUnwrap(CatalogRefreshPolicy(maximumAttempts: 5, initialBackoff: 1, maximumBackoff: 5,
                                                         refreshInterval: 3_600, retryInterval: 600))
        XCTAssertEqual((1...5).map(policy.backoff(afterAttempt:)), [1, 2, 4, 5, 5])
        XCTAssertEqual(policy.backoff(afterAttempt: 1_000), 5)
        XCTAssertNil(CatalogRefreshPolicy(maximumAttempts: 0, initialBackoff: 1, maximumBackoff: 5,
                                          refreshInterval: 3_600, retryInterval: 600))
        XCTAssertNil(CatalogRefreshPolicy(maximumAttempts: 3, initialBackoff: 10, maximumBackoff: 5,
                                          refreshInterval: 3_600, retryInterval: 600))
        XCTAssertNil(CatalogRefreshPolicy(maximumAttempts: 3, initialBackoff: 1, maximumBackoff: 5,
                                          refreshInterval: 600, retryInterval: 3_600))
        XCTAssertNil(CatalogRefreshPolicy(maximumAttempts: 3, initialBackoff: .nan, maximumBackoff: 5,
                                          refreshInterval: 3_600, retryInterval: 600))
    }

    func testOnlyConnectivityAndServerFailuresAreTransient() {
        XCTAssertTrue(CatalogRefreshCoordinator.isTransientDownloadFailure(URLError(.timedOut)))
        XCTAssertTrue(CatalogRefreshCoordinator.isTransientDownloadFailure(URLError(.notConnectedToInternet)))
        XCTAssertFalse(CatalogRefreshCoordinator.isTransientDownloadFailure(URLError(.serverCertificateUntrusted)))
        XCTAssertFalse(CatalogRefreshCoordinator.isTransientDownloadFailure(CatalogCacheError.digestMismatch))
        XCTAssertFalse(CatalogRefreshCoordinator.isTransientDownloadFailure(CancellationError()))
        #if canImport(Darwin)
        XCTAssertTrue(CatalogRefreshCoordinator.isTransientDownloadFailure(
            ArtifactDownloadError.transport(URLError.Code.networkConnectionLost.rawValue)))
        XCTAssertTrue(CatalogRefreshCoordinator.isTransientDownloadFailure(ArtifactDownloadError.unexpectedStatus(429)))
        XCTAssertTrue(CatalogRefreshCoordinator.isTransientDownloadFailure(ArtifactDownloadError.unexpectedStatus(503)))
        XCTAssertFalse(CatalogRefreshCoordinator.isTransientDownloadFailure(ArtifactDownloadError.unexpectedStatus(404)))
        XCTAssertFalse(CatalogRefreshCoordinator.isTransientDownloadFailure(ArtifactDownloadError.oversized))
        #endif
    }

    // MARK: - Background window driver

    private final class WindowLog: @unchecked Sendable {
        private let lock = NSLock()
        private var _submitted: [Date] = []
        private var _completed: [Bool] = []
        private var _expire: (@Sendable () -> Void)?
        var submitted: [Date] { lock.lock(); defer { lock.unlock() }; return _submitted }
        var completed: [Bool] { lock.lock(); defer { lock.unlock() }; return _completed }
        func submit(_ date: Date) { lock.lock(); _submitted.append(date); lock.unlock() }
        func complete(_ success: Bool) { lock.lock(); _completed.append(success); lock.unlock() }
        func setExpiration(_ handler: @escaping @Sendable () -> Void) { lock.lock(); _expire = handler; lock.unlock() }
        func expire() { lock.lock(); let handler = _expire; lock.unlock(); handler?() }
    }

    func testBackgroundWindowRequestsNextWindowFirstAndCompletesOnce() async throws {
        let log = WindowLog()
        let done = expectation(description: "completed")
        let fallback = Self.start.addingTimeInterval(900)
        let next = Self.start.addingTimeInterval(6 * 60 * 60)
        CatalogBackgroundRefresh.run(
            fallbackBegin: fallback,
            submit: { log.submit($0) },
            onExpiration: { log.setExpiration($0) },
            complete: { log.complete($0); done.fulfill() },
            work: {
                XCTAssertEqual(log.submitted, [fallback], "A request must exist before work starts")
                return CatalogRefreshReport(outcome: .committed(attempts: 1), nextEarliestBegin: next)
            })
        await fulfillment(of: [done], timeout: 5)
        log.expire()
        XCTAssertEqual(log.submitted, [fallback, next])
        XCTAssertEqual(log.completed, [true])
    }

    func testBackgroundExpirationCancelsWorkAndCompletesUnsuccessfullyOnce() async throws {
        let log = WindowLog()
        let completed = expectation(description: "completed")
        let workEnded = expectation(description: "work observed cancellation")
        let started = AsyncStream<Void>.makeStream()
        CatalogBackgroundRefresh.run(
            fallbackBegin: Self.start,
            submit: { log.submit($0) },
            onExpiration: { log.setExpiration($0) },
            complete: { log.complete($0); completed.fulfill() },
            work: {
                started.continuation.yield()
                do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch {
                    workEnded.fulfill()
                    throw error
                }
                return CatalogRefreshReport(outcome: .committed(attempts: 1), nextEarliestBegin: Self.start)
            })
        var signals = started.stream.makeAsyncIterator()
        _ = await signals.next()
        log.expire()
        await fulfillment(of: [completed, workEnded], timeout: 5)
        XCTAssertEqual(log.completed, [false])
        XCTAssertEqual(log.submitted, [Self.start], "Only the fallback request remains after expiration")
    }

    func testBackgroundWindowReportsFailureWhenRefreshDidNotFinish() async throws {
        let log = WindowLog()
        let done = expectation(description: "completed")
        let retry = Self.start.addingTimeInterval(900)
        CatalogBackgroundRefresh.run(
            fallbackBegin: Self.start,
            submit: { log.submit($0) },
            onExpiration: { log.setExpiration($0) },
            complete: { log.complete($0); done.fulfill() },
            work: { CatalogRefreshReport(outcome: .deferred(staged: [.catalog], attempts: 3), nextEarliestBegin: retry) })
        await fulfillment(of: [done], timeout: 5)
        XCTAssertEqual(log.submitted, [Self.start, retry])
        XCTAssertEqual(log.completed, [false])
    }
}
