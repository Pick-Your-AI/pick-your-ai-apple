import XCTest
import PlannerCore
@testable import PlannerUI

/// Synthetic identities only. These tests exercise ordering and cancellation;
/// they contain no catalog, price or evaluation data.
@MainActor
final class AnalysisPresentationModelTests: XCTestCase {
    /// Required #29 case: revision N is delayed while N+1 completes, and N's
    /// request is cancelled. The main actor stays responsive and N cannot
    /// replace the current state, even though its transport ignores cancellation.
    func testDelayedRevisionCannotReplaceNewerResult() async throws {
        let store = AnalysisStore<String>(), probe = Probe(), gate = Gate()
        let model = AnalysisPresentationModel<String>(store: store) { identity in
            await probe.entered(identity.revision, onMain: isMainThread())
            if identity.revision == "1" {
                await gate.wait()
                await probe.recordFinished(identity.revision, cancelled: Task.isCancelled)
            }
            return AnalysisResponse(value: "synthetic result \(identity.revision)", identity: identity)
        }
        model.request(synthetic("1"))
        await gate.untilEntered()
        assertPending(model, revision: "1")

        // Revision 1 is still blocked; the main actor keeps serving other work.
        let heartbeat = Task { @MainActor in true }
        let responsive = await heartbeat.value
        XCTAssertTrue(responsive)

        model.request(synthetic("2"))
        await model.settled()
        await assertCurrent(model, store, revision: "2")

        await gate.open()
        await model.quiesce()
        await assertCurrent(model, store, revision: "2")
        let finished = await probe.finished
        XCTAssertEqual(finished, ["1": true], "The delayed request must observe its cancellation")
        let entries = await probe.entries
        XCTAssertEqual(entries, ["1", "2"])
        let onMain = await probe.onMainCount
        XCTAssertEqual(onMain, 0, "Evaluation must run off the main thread")
    }

    /// The other completion order: N finishes while N+1 is still pending.
    func testOlderCompletionWhileNewerPendingIsRejected() async throws {
        let store = AnalysisStore<String>(), first = Gate(), second = Gate()
        let gates = ["1": first, "2": second]
        let model = AnalysisPresentationModel<String>(store: store) { identity in
            await gates[identity.revision]?.wait()
            return AnalysisResponse(value: "synthetic result \(identity.revision)", identity: identity)
        }
        model.request(synthetic("1"))
        await first.untilEntered()
        model.request(synthetic("2"))
        await second.untilEntered()

        await first.open()
        try await waitUntil { model.outstandingWork == 1 }
        assertPending(model, revision: "2")
        let stored = await store.state
        XCTAssertEqual(stored, model.state)

        await second.open()
        await model.settled()
        await assertCurrent(model, store, revision: "2")
    }

    func testExplicitCancellationThenRetry() async throws {
        let store = AnalysisStore<String>(), probe = Probe()
        let model = AnalysisPresentationModel<String>(store: store) { identity in
            await probe.entered(identity.revision, onMain: isMainThread())
            if identity.revision == "1" {
                try await Task.sleep(nanoseconds: 60_000_000_000)
            }
            return AnalysisResponse(value: "synthetic result \(identity.revision)", identity: identity)
        }
        model.request(synthetic("1"))
        try await waitUntil { await probe.entries == ["1"] }
        model.cancel()
        await model.settled()
        XCTAssertEqual(model.state, .unavailable(identity: synthetic("1"), reason: .cancelled))
        await model.quiesce()
        XCTAssertEqual(model.state, .unavailable(identity: synthetic("1"), reason: .cancelled))
        let stored = await store.state
        XCTAssertEqual(stored, model.state)

        model.request(synthetic("2"))
        await model.settled()
        await assertCurrent(model, store, revision: "2")
    }

    /// Cancellation is immediate even when the transport ignores it.
    func testCancellationIsImmediateForUncooperativeTransport() async throws {
        let store = AnalysisStore<String>(), gate = Gate()
        let model = AnalysisPresentationModel<String>(store: store) { identity in
            await gate.wait()
            return AnalysisResponse(value: "synthetic result \(identity.revision)", identity: identity)
        }
        model.request(synthetic("1"))
        await gate.untilEntered()
        model.cancel()
        await model.settled()
        XCTAssertEqual(model.state, .unavailable(identity: synthetic("1"), reason: .cancelled))
        await gate.open()
        await model.quiesce()
        XCTAssertEqual(model.state, .unavailable(identity: synthetic("1"), reason: .cancelled))
        let stored = await store.state
        XCTAssertEqual(stored, model.state)
    }

    func testFailureAndMismatchedResponseAreFailedNotPending() async throws {
        let store = AnalysisStore<String>()
        let model = AnalysisPresentationModel<String>(store: store) { identity in
            if identity.revision == "fail" { throw SyntheticFailure() }
            // A response that names different inputs must never become current.
            return AnalysisResponse(value: "synthetic result", identity: synthetic("other"))
        }
        model.request(synthetic("fail"))
        await model.settled()
        XCTAssertEqual(model.state, .unavailable(identity: synthetic("fail"), reason: .failed))

        model.request(synthetic("mismatch"))
        await model.settled()
        XCTAssertEqual(model.state, .unavailable(identity: synthetic("mismatch"), reason: .failed))
        let stored = await store.state
        XCTAssertEqual(stored, model.state)
    }

    func testDelayedFailureCannotReplaceNewerResult() async throws {
        let store = AnalysisStore<String>(), gate = Gate()
        let model = AnalysisPresentationModel<String>(store: store) { identity in
            if identity.revision == "1" {
                await gate.wait()
                throw SyntheticFailure()
            }
            return AnalysisResponse(value: "synthetic result \(identity.revision)", identity: identity)
        }
        model.request(synthetic("1"))
        await gate.untilEntered()
        model.request(synthetic("2"))
        await model.settled()
        await gate.open()
        await model.quiesce()
        await assertCurrent(model, store, revision: "2")
    }

    func testClearInvalidatesRunningWork() async throws {
        let store = AnalysisStore<String>(), gate = Gate()
        let model = AnalysisPresentationModel<String>(store: store) { identity in
            await gate.wait()
            return AnalysisResponse(value: "synthetic result \(identity.revision)", identity: identity)
        }
        model.request(synthetic("1"))
        await gate.untilEntered()
        model.clear()
        await model.settled()
        XCTAssertEqual(model.state, .unavailable(identity: nil, reason: .notRequested))
        await gate.open()
        await model.quiesce()
        XCTAssertEqual(model.state, .unavailable(identity: nil, reason: .notRequested))
        let stored = await store.state
        XCTAssertEqual(stored, model.state)
    }

    /// Requests made back to back keep their call order in the store.
    func testRapidRequestsKeepCallOrder() async throws {
        let store = AnalysisStore<String>()
        let model = AnalysisPresentationModel<String>(store: store) { identity in
            AnalysisResponse(value: "synthetic result \(identity.revision)", identity: identity)
        }
        for revision in 1...20 { model.request(synthetic(String(revision))) }
        await model.quiesce()
        await assertCurrent(model, store, revision: "20")
    }

    private func assertPending(
        _ model: AnalysisPresentationModel<String>, revision: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        guard case .pending(let request) = model.state else {
            return XCTFail("Expected a pending request, found \(model.state)", file: file, line: line)
        }
        XCTAssertEqual(request.identity, synthetic(revision), file: file, line: line)
    }

    private func assertCurrent(
        _ model: AnalysisPresentationModel<String>, _ store: AnalysisStore<String>, revision: String,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        guard case .current(let request, let value) = model.state else {
            return XCTFail("Expected a current result, found \(model.state)", file: file, line: line)
        }
        XCTAssertEqual(request.identity, synthetic(revision), file: file, line: line)
        XCTAssertEqual(value, "synthetic result \(revision)", file: file, line: line)
        let stored = await store.state
        XCTAssertEqual(stored, model.state, file: file, line: line)
    }

    /// Bounded polling on the main actor; background tasks keep running.
    private func waitUntil(
        _ condition: @MainActor () async -> Bool,
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        for _ in 0..<5_000 {
            if await condition() { return }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("Condition was not met in time", file: file, line: line)
    }
}

private func synthetic(_ revision: String) -> AnalysisIdentity {
    AnalysisIdentity(buildID: "synthetic-build", revision: revision,
                     versionLocks: ["synthetic-catalog": "synthetic-fixture-1"])
}

/// `Thread.isMainThread` is unavailable from async contexts; this synchronous
/// wrapper reports where the calling evaluation actually runs.
private func isMainThread() -> Bool { Thread.isMainThread }

private struct SyntheticFailure: Error {}

/// Records evaluation calls. Kept separate from the model under test.
private actor Probe {
    private(set) var entries: [String] = []
    private(set) var onMainCount = 0
    private(set) var finished: [String: Bool] = [:]
    func entered(_ revision: String, onMain: Bool) {
        entries.append(revision)
        if onMain { onMainCount += 1 }
    }
    func recordFinished(_ revision: String, cancelled: Bool) { finished[revision] = cancelled }
}

/// Holds an evaluation until the test opens it. Waiting deliberately ignores
/// task cancellation to model a transport that cannot be interrupted.
private actor Gate {
    private var entered = false
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var arrivals: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        entered = true
        arrivals.forEach { $0.resume() }
        arrivals = []
        if opened { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func untilEntered() async {
        if entered { return }
        await withCheckedContinuation { arrivals.append($0) }
    }

    func open() {
        opened = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}
