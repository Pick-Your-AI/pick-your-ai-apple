import XCTest
@testable import PlannerCore

/// Deterministic reconnect, rapid-edit and out-of-order replays for Apple #75.
/// Completion order is set by the test itself, never by timers or sleeps, and
/// every transport in these tests ignores cancellation on purpose.
// XCTest discovery crosses concurrency boundaries. This final test class has no
// mutable stored fields; all stores, tasks and request state are method-local.
final class AnalysisReconnectRaceTests: XCTestCase, @unchecked Sendable {
    private enum Event: String, Sendable {
        case first, second, staleThird, disconnect, reconnect, reconnectedThird
    }

    private func revision(_ number: Int, build: String = "build-a", catalog: String = "catalog-1") -> AnalysisIdentity {
        AnalysisIdentity(buildID: build, revision: String(number), versionLocks: ["catalog": catalog])
    }

    /// At no point may a request for another identity be presented as current.
    private func assertOnlyVisibleIsCurrent(
        _ state: AnalysisState<String>, visible: AnalysisIdentity, _ context: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        if case let .current(request: request, value: _) = state {
            XCTAssertEqual(request.identity, visible, context, file: file, line: line)
        }
    }

    /// The issue's required case, replayed in every order: revisions 1, 2 and 3 are
    /// in flight when the connection drops; the store reconnects on the visible
    /// revision 3; the three original callbacks land in each of their six orders,
    /// interleaved in all twenty ways with disconnect, reconnect and the new result.
    func testReconnectWhileThreeRevisionsFinishOutOfOrderInEveryInterleaving() async {
        let schedules = permutations([Event.first, .second, .staleThird]).flatMap {
            interleavings($0, [Event.disconnect, .reconnect, .reconnectedThird])
        }
        XCTAssertEqual(schedules.count, 120)
        let visible = revision(3)
        for schedule in schedules {
            let label = schedule.map(\.rawValue).joined(separator: " > ")
            let store = AnalysisStore<String>()
            let first = await store.begin(for: revision(1))
            let second = await store.begin(for: revision(2))
            let third = await store.begin(for: visible)
            var reconnected: AnalysisRequest?
            var disconnected = false
            for event in schedule {
                switch event {
                case .first:
                    let accepted = await store.receive("first", identity: first.identity, for: first)
                    XCTAssertFalse(accepted, label)
                case .second:
                    let accepted = await store.receive("second", identity: second.identity, for: second)
                    XCTAssertFalse(accepted, label)
                case .staleThird:
                    // The visible revision's original attempt may complete only
                    // while its connection is still up.
                    let accepted = await store.receive("original third", identity: third.identity, for: third)
                    XCTAssertEqual(accepted, !disconnected, label)
                case .disconnect:
                    await store.disconnect()
                    disconnected = true
                case .reconnect:
                    reconnected = await store.reconnect()
                    XCTAssertNotNil(reconnected, label)
                    XCTAssertEqual(reconnected?.identity, visible, label)
                case .reconnectedThird:
                    guard let request = reconnected else {
                        XCTFail("Reconnect did not start an attempt: \(label)")
                        break
                    }
                    let accepted = await store.receive("reconnected third", identity: request.identity, for: request)
                    XCTAssertTrue(accepted, label)
                }
                let state = await store.state
                assertOnlyVisibleIsCurrent(state, visible: visible, label)
            }
            guard let latest = reconnected else {
                XCTFail("Reconnect did not start an attempt: \(label)")
                continue
            }
            // Cancellation and failure cannot erase the latest matching result.
            for request in [first, second, third, latest] {
                let cancelled = await store.cancel(request)
                let failed = await store.fail(request)
                XCTAssertFalse(cancelled, label)
                XCTAssertFalse(failed, label)
            }
            let lateOriginal = await store.receive("late original third", identity: third.identity, for: third)
            let duplicate = await store.receive("duplicate", identity: latest.identity, for: latest)
            XCTAssertFalse(lateOriginal, label)
            XCTAssertFalse(duplicate, label)
            let state = await store.state
            XCTAssertEqual(state, .current(request: latest, value: "reconnected third"), label)
        }
    }

    /// Edits made while offline move the visible revision. Reconnect analyzes the
    /// revision on screen, never one the user edited away.
    func testEditsWhileDisconnectedReconnectOnlyTheVisibleRevision() async {
        let store = AnalysisStore<String>()
        let first = await store.begin(for: revision(1))
        let second = await store.begin(for: revision(2))
        await store.disconnect()
        await store.select(revision(3))
        await store.select(revision(4))
        let offline = await store.state
        XCTAssertEqual(offline, .unavailable(identity: revision(4), reason: .disconnected))
        let lateFirst = await store.receive("first", identity: first.identity, for: first)
        let lateSecond = await store.receive("second", identity: second.identity, for: second)
        XCTAssertFalse(lateFirst)
        XCTAssertFalse(lateSecond)

        guard let visible = await store.reconnect() else { return XCTFail("Reconnect did not start an attempt") }
        XCTAssertEqual(visible.identity, revision(4))
        let pending = await store.state
        XCTAssertEqual(pending, .pending(visible))
        // The visible result lands first; the edited-away revisions arrive later.
        let accepted = await store.receive("fourth", identity: visible.identity, for: visible)
        let afterSecond = await store.receive("second again", identity: second.identity, for: second)
        let afterFirst = await store.receive("first again", identity: first.identity, for: first)
        let cancelledSecond = await store.cancel(second)
        XCTAssertTrue(accepted)
        XCTAssertFalse(afterSecond)
        XCTAssertFalse(afterFirst)
        XCTAssertFalse(cancelledSecond)
        let state = await store.state
        XCTAssertEqual(state, .current(request: visible, value: "fourth"))
    }

    /// A burst of edits with real concurrent transports. Each transport waits for
    /// its own gate and then completes, ignoring cancellation. The connection
    /// drops mid-burst and comes back on the last edit. For each seed the gates
    /// open in a fixed shuffled order, one completion at a time.
    func testConcurrentRapidEditsAcrossReconnectPublishOnlyTheVisibleRevision() async {
        let edits = 12
        let visible = revision(edits)
        for seed in UInt64(1)...16 {
            let store = AnalysisStore<String>()
            var requests: [AnalysisRequest] = []
            for number in 1...edits {
                requests.append(await store.begin(for: revision(number)))
            }
            await store.disconnect()
            guard let reconnected = await store.reconnect() else {
                XCTFail("Reconnect did not start an attempt for seed \(seed)")
                continue
            }
            requests.append(reconnected)

            var gates: [AsyncStream<Void>.Continuation] = []
            var transports: [Task<Bool, Never>] = []
            for (index, request) in requests.enumerated() {
                let gate = AsyncStream<Void>.makeStream()
                gates.append(gate.continuation)
                let stream = gate.stream
                transports.append(Task {
                    for await _ in stream { break }
                    return await store.receive("result \(index)", identity: request.identity, for: request)
                })
            }

            var generator = SeededGenerator(seed: seed)
            let order = Array(requests.indices).shuffled(using: &generator)
            let label = "seed \(seed), order \(order)"
            var accepted: [Int] = []
            for index in order {
                gates[index].yield(())
                gates[index].finish()
                if await transports[index].value { accepted.append(index) }
                let state = await store.state
                assertOnlyVisibleIsCurrent(state, visible: visible, label)
            }
            let latest = requests.count - 1
            XCTAssertEqual(accepted, [latest], label)
            let state = await store.state
            XCTAssertEqual(state, .current(request: reconnected, value: "result \(latest)"), label)
        }
    }

    /// Reconnect only restarts a disconnected selection. A connection that never
    /// dropped keeps its pending attempt or its current result.
    func testReconnectLeavesAConnectedOrEmptyStoreUnchanged() async {
        let store = AnalysisStore<String>()
        let empty = await store.reconnect()
        XCTAssertNil(empty)

        let request = await store.begin(for: revision(1))
        let whilePending = await store.reconnect()
        XCTAssertNil(whilePending)
        let pending = await store.state
        XCTAssertEqual(pending, .pending(request))

        await store.receive("current", identity: request.identity, for: request)
        let whileCurrent = await store.reconnect()
        XCTAssertNil(whileCurrent)
        let current = await store.state
        XCTAssertEqual(current, .current(request: request, value: "current"))

        await store.disconnect()
        let restarted = await store.reconnect()
        XCTAssertNotNil(restarted)
        let again = await store.reconnect()
        XCTAssertNil(again)

        await store.disconnect()
        await store.clear()
        let cleared = await store.reconnect()
        XCTAssertNil(cleared)
        let state = await store.state
        XCTAssertEqual(state, .unavailable(identity: nil, reason: .notRequested))
    }

    /// After a reconnect, wrong-build, older-revision and stale-service responses
    /// are rejected without consuming the new attempt.
    func testReconnectedAttemptRejectsWrongBuildOldRevisionAndStaleServiceResults() async {
        let store = AnalysisStore<String>()
        await store.begin(for: revision(2))
        await store.disconnect()
        guard let request = await store.reconnect() else { return XCTFail("Reconnect did not start an attempt") }
        let mismatches = [
            revision(2, build: "build-b"),
            revision(1),
            revision(2, catalog: "catalog-0"),
            AnalysisIdentity(buildID: "build-a", revision: "2", versionLocks: [:])
        ]
        for responseIdentity in mismatches {
            let accepted = await store.receive("mismatch", identity: responseIdentity, for: request)
            XCTAssertFalse(accepted)
            let admitted = await store.admits(request)
            XCTAssertTrue(admitted)
            let state = await store.state
            XCTAssertEqual(state, .pending(request))
        }
        let accepted = await store.receive("validated", identity: revision(2), for: request)
        XCTAssertTrue(accepted)
        let state = await store.state
        XCTAssertEqual(state, .current(request: request, value: "validated"))
    }

    /// `admits` tells a transport whether its work is still wanted, so superseded
    /// analysis can stop early. It mirrors the acceptance gate exactly.
    func testAdmitsTracksTheActiveAttemptAcrossEditsDisconnectAndReconnect() async {
        let store = AnalysisStore<String>()
        let first = await store.begin(for: revision(1))
        let firstAdmitted = await store.admits(first)
        XCTAssertTrue(firstAdmitted)

        let second = await store.begin(for: revision(2))
        let supersededAdmitted = await store.admits(first)
        let secondAdmitted = await store.admits(second)
        XCTAssertFalse(supersededAdmitted)
        XCTAssertTrue(secondAdmitted)

        await store.disconnect()
        let disconnectedAdmitted = await store.admits(second)
        XCTAssertFalse(disconnectedAdmitted)

        guard let reconnected = await store.reconnect() else { return XCTFail("Reconnect did not start an attempt") }
        let reconnectedAdmitted = await store.admits(reconnected)
        let oldAdmitted = await store.admits(second)
        XCTAssertTrue(reconnectedAdmitted)
        XCTAssertFalse(oldAdmitted)

        await store.receive("done", identity: reconnected.identity, for: reconnected)
        let finishedAdmitted = await store.admits(reconnected)
        XCTAssertFalse(finishedAdmitted)
    }
}

/// Every ordering of `items`.
private func permutations<Element>(_ items: [Element]) -> [[Element]] {
    guard items.count > 1 else { return [items] }
    return items.indices.flatMap { index -> [[Element]] in
        var rest = items
        let item = rest.remove(at: index)
        return permutations(rest).map { [item] + $0 }
    }
}

/// Every merge of two sequences that keeps each sequence's own order.
private func interleavings<Element>(_ left: [Element], _ right: [Element]) -> [[Element]] {
    guard let leftHead = left.first else { return [right] }
    guard let rightHead = right.first else { return [left] }
    return interleavings(Array(left.dropFirst()), right).map { [leftHead] + $0 }
        + interleavings(left, Array(right.dropFirst())).map { [rightHead] + $0 }
}

/// SplitMix64, so each seed gives the same completion order on every run of the
/// same standard library.
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
