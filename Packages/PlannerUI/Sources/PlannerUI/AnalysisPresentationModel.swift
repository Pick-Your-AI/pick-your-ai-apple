import Combine
import Foundation
import PlannerCore

/// One validated adapter response. The adapter builds `identity` from the
/// response's own validated fields; it must never copy the request identity
/// merely because that request started the work.
public struct AnalysisResponse<Value: Sendable>: Sendable {
    public let value: Value
    public let identity: AnalysisIdentity

    public init(value: Value, identity: AnalysisIdentity) {
        self.value = value
        self.identity = identity
    }
}

/// Presentation boundary between SwiftUI and `AnalysisStore`.
///
/// - Evaluation and networking run in detached tasks, never on the main actor.
/// - Store transitions (begin, explicit cancel, clear) start in call order, so a
///   later request can never be superseded by an earlier one that was scheduled
///   late.
/// - Each request cancels the previous task. A transport that ignores
///   cancellation still cannot publish: the store rejects the superseded token
///   and the model drops publications from older generations.
@MainActor
public final class AnalysisPresentationModel<Value: Sendable>: ObservableObject {
    public typealias Evaluate = @Sendable (AnalysisIdentity) async throws -> AnalysisResponse<Value>

    @Published public private(set) var state: AnalysisState<Value> = .unavailable(
        identity: nil, reason: .notRequested
    )

    private let store: AnalysisStore<Value>
    private let evaluate: Evaluate
    private var generation = 0
    private var begun: Task<AnalysisRequest, Never>?
    private var work: Task<Void, Never>?
    private var ordering: Task<Void, Never>?
    private var outstanding: [Int: Task<Void, Never>] = [:]

    public init(store: AnalysisStore<Value> = AnalysisStore<Value>(), evaluate: @escaping Evaluate) {
        self.store = store
        self.evaluate = evaluate
    }

    /// Starts a fresh attempt for the selected inputs and cancels the previous one.
    public func request(_ identity: AnalysisIdentity) {
        work?.cancel()
        generation += 1
        let generation = self.generation, store = self.store, evaluate = self.evaluate
        let begun = enqueue { await $0.begin(for: identity) }
        self.begun = begun
        let task = Task.detached { [weak self] in
            let request = await begun.value
            let pending = await store.state
            await self?.publish(pending, generation)
            if Task.isCancelled {
                _ = await store.cancel(request)
            } else {
                do {
                    let response = try await evaluate(identity)
                    if Task.isCancelled {
                        _ = await store.cancel(request)
                    } else {
                        let accepted = await store.receive(
                            response.value, identity: response.identity, for: request
                        )
                        // A mismatched response must not leave the attempt pending.
                        // Failing a superseded token is a no-op.
                        if !accepted { _ = await store.fail(request) }
                    }
                } catch {
                    if Task.isCancelled || error is CancellationError {
                        _ = await store.cancel(request)
                    } else {
                        _ = await store.fail(request)
                    }
                }
            }
            let finished = await store.state
            await self?.publish(finished, generation)
            await self?.retire(generation)
        }
        work = task
        outstanding[generation] = task
    }

    /// Cancels the pending attempt immediately, even when its transport ignores
    /// cancellation. A result that is already current stays current.
    public func cancel() {
        guard let begun else { return }
        work?.cancel()
        generation += 1
        let generation = self.generation
        let cancelled = enqueue { (store: AnalysisStore<Value>) async -> AnalysisState<Value> in
            _ = await store.cancel(await begun.value)
            return await store.state
        }
        track(cancelled, generation)
    }

    /// Clears the selection and every result, including work still executing.
    public func clear() {
        work?.cancel()
        begun = nil
        generation += 1
        let generation = self.generation
        let cleared = enqueue { (store: AnalysisStore<Value>) async -> AnalysisState<Value> in
            await store.clear()
            return await store.state
        }
        track(cleared, generation)
    }

    /// Waits until the newest operation has published its outcome. Superseded
    /// work may still be running; it can no longer change `state`.
    public func settled() async {
        _ = await outstanding[generation]?.value
    }

    /// Test support: waits for every operation, including superseded work.
    func quiesce() async {
        while let task = outstanding.values.first { await task.value }
    }

    /// Test support: operations that have not finished yet, superseded or not.
    var outstandingWork: Int { outstanding.count }

    private func track(_ transition: Task<AnalysisState<Value>, Never>, _ generation: Int) {
        let task = Task.detached { [weak self] in
            let snapshot = await transition.value
            await self?.publish(snapshot, generation)
            await self?.retire(generation)
        }
        work = task
        outstanding[generation] = task
    }

    /// Store transitions start in the order the main actor requested them.
    private func enqueue<T: Sendable>(
        _ operation: @escaping @Sendable (AnalysisStore<Value>) async -> T
    ) -> Task<T, Never> {
        let prior = ordering, store = self.store
        let next = Task.detached { () async -> T in
            _ = await prior?.value
            return await operation(store)
        }
        ordering = Task.detached { _ = await next.value }
        return next
    }

    private func publish(_ snapshot: AnalysisState<Value>, _ generation: Int) {
        guard generation == self.generation else { return }
        state = snapshot
    }

    private func retire(_ generation: Int) {
        outstanding[generation] = nil
    }
}
