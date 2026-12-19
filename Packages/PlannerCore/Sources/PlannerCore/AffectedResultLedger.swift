import Foundation

/// The per-component result families that a change can invalidate.
public enum RecheckCategory: String, CaseIterable, Sendable {
    case cost
    case resource
    case quality
    case compatibility
    case choice
}

/// One component result: a selection identity and a result family. Selection
/// IDs compare by their exact UTF-8 bytes, never by Swift's canonical text
/// equivalence, so two spellings that render alike stay distinct.
public struct RecheckKey: Hashable, Sendable, CustomStringConvertible {
    public let selectionID: String
    public let category: RecheckCategory

    public init(selectionID: String, category: RecheckCategory) {
        self.selectionID = selectionID
        self.category = category
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.category == rhs.category && lhs.selectionID.utf8.elementsEqual(rhs.selectionID.utf8)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(category)
        hasher.combine(selectionID.utf8.count)
        for byte in selectionID.utf8 { hasher.combine(byte) }
    }

    public var description: String { "\(selectionID)/\(category.rawValue)" }
}

/// Why a component result cannot be shown at all.
public enum RecheckUnavailableReason: Equatable, Sendable {
    /// Never computed for this selection, or the selection was re-enabled.
    case notComputed
    /// The selection is still in the Build but disabled.
    case selectionDisabled
    /// The selection is no longer in the Build.
    case selectionRemoved
    case failed
    case cancelled
}

/// A fresh token for one recheck attempt. Only the issuing ledger creates them;
/// any later change to the ledger makes every earlier token unusable.
public struct RecheckToken: Equatable, Sendable {
    public let key: RecheckKey
    public let identity: AnalysisIdentity
    fileprivate let generation: UInt64
    fileprivate let attempt: UUID

    fileprivate init(key: RecheckKey, identity: AnalysisIdentity, generation: UInt64) {
        self.key = key
        self.identity = identity
        self.generation = generation
        self.attempt = UUID()
    }
}

public enum RecheckStatus<Value: Sendable>: Sendable {
    /// Computed for the ledger's present identity.
    case current(identity: AnalysisIdentity, value: Value)
    /// Computed for an earlier revision of the same Build and version locks, and
    /// no later change reached this component through the dependency graph. It
    /// is labelled with the identity it was computed for and is never current.
    case retained(identity: AnalysisIdentity, value: Value)
    /// A change reached this component. The previous value, if any, is history
    /// only and must be recomputed before it is shown as a result again.
    case stale(previousIdentity: AnalysisIdentity?, previousValue: Value?)
    /// A recheck is running for the present identity. The previous value, if
    /// any, keeps the identity it was computed for.
    case pending(RecheckToken, previousIdentity: AnalysisIdentity?, previousValue: Value?)
    case unavailable(RecheckUnavailableReason)

    /// True only for a result computed for the ledger's present identity.
    public var isCurrent: Bool {
        if case .current = self { return true }
        return false
    }

    /// True when the component must be recomputed and nothing is running for it.
    public var needsRecheck: Bool {
        switch self {
        case .stale: return true
        case .unavailable(let reason):
            return reason == .notComputed || reason == .failed || reason == .cancelled
        case .current, .retained, .pending: return false
        }
    }

    fileprivate var lastValue: Value? {
        switch self {
        case .current(_, let value), .retained(_, let value): return value
        case .stale(_, let value), .pending(_, _, let value): return value
        case .unavailable: return nil
        }
    }

    fileprivate var lastIdentity: AnalysisIdentity? {
        switch self {
        case .current(let identity, _), .retained(let identity, _): return identity
        case .stale(let identity, _), .pending(_, let identity, _): return identity
        case .unavailable: return nil
        }
    }
}

extension RecheckStatus: Equatable where Value: Equatable {}

/// Tracks every component result of one Build across edits, so that each result
/// a change reaches is either recomputed for the new identity or explicitly
/// marked stale or unavailable (Apple #71).
///
/// The ledger is a value type with no clock, transport or evaluator. A caller
/// applies each edit with the complete new context and identity, asks for
/// tokens for the keys that need a recheck, runs the work, and returns each
/// result with the token it was given. Results for any earlier edit are refused,
/// so rapid edits cannot publish a value computed for superseded inputs.
public struct AffectedResultLedger<Kind: DependencyParticipantKind, Value: Sendable>: Sendable {
    public typealias Context = DependencyInvalidation.Context<Kind>
    public typealias Edge = DependencyInvalidation.Edge<Kind>

    public let categories: [RecheckCategory]
    public private(set) var identity: AnalysisIdentity
    public private(set) var context: Context
    /// Ordered keys: first appearance of each selection, then category order.
    public private(set) var keys: [RecheckKey] = []
    private var statuses: [RecheckKey: RecheckStatus<Value>] = [:]
    private var generation: UInt64 = 0

    /// Every enabled selection starts with each category marked not computed.
    /// Disabled selections are recorded as such; no value is assumed.
    public init(identity: AnalysisIdentity, context: Context,
                categories: [RecheckCategory] = RecheckCategory.allCases) {
        var unique: [RecheckCategory] = []
        for category in categories where !unique.contains(category) { unique.append(category) }
        self.categories = unique
        self.identity = identity
        self.context = context
        let enabled = Self.enabledState(in: context)
        for id in Self.orderedIDs(in: context) {
            let reason: RecheckUnavailableReason = enabled[Array(id.utf8)] == true ? .notComputed : .selectionDisabled
            for category in unique { insert(RecheckKey(selectionID: id, category: category), .unavailable(reason)) }
        }
    }

    public func status(of key: RecheckKey) -> RecheckStatus<Value>? {
        statuses[key]
    }

    /// Keys that must be recomputed and have no running attempt, in key order.
    public var keysNeedingRecheck: [RecheckKey] {
        keys.filter { statuses[$0]?.needsRecheck == true }
    }

    /// True when nothing is stale, pending or awaiting a first computation.
    public var isSettled: Bool {
        keys.allSatisfy { key in
            switch statuses[key] {
            case .current?, .retained?: return true
            case .unavailable(let reason)?: return reason == .selectionDisabled || reason == .selectionRemoved
            case .stale?, .pending?, nil: return false
            }
        }
    }

    /// Applies one edit. The ledger's present context is the before context, so
    /// the caller cannot pair a plan with the wrong starting point. Returns the
    /// transitive participant result used.
    ///
    /// - A removed selection's results become unavailable (selection removed).
    /// - A disabled selection's results become unavailable (selection disabled).
    /// - A Build or version-lock change makes every remaining result stale.
    /// - Otherwise every result of an affected selection becomes stale, and so
    ///   does any running attempt, because its inputs no longer match.
    /// - A current result the change did not reach is retained, labelled with
    ///   the identity it was computed for.
    /// - A newly added or re-enabled selection starts as not computed.
    @discardableResult
    public mutating func apply(edges: [Edge], changedKinds: Set<Kind>, after: Context,
                               identity newIdentity: AnalysisIdentity) -> DependencyInvalidation.Result<Kind> {
        let plan = DependencyInvalidation.propagatedParticipants(
            edges: edges, changedKinds: changedKinds, before: context, after: after)
        let affected = Set(plan.affectedSelectionIDs.map { Array($0.utf8) })
        let sameInputs = AnalysisIdentity(buildID: newIdentity.buildID, revision: identity.revision,
                                          versionLocks: newIdentity.versionLocks) == identity
        let enabled = Self.enabledState(in: after)
        generation &+= 1
        for key in keys {
            guard let status = statuses[key] else { continue }
            let id = Array(key.selectionID.utf8)
            switch enabled[id] {
            case nil:
                statuses[key] = .unavailable(.selectionRemoved)
            case false?:
                statuses[key] = .unavailable(.selectionDisabled)
            case true?:
                switch status {
                case .unavailable(.selectionDisabled), .unavailable(.selectionRemoved):
                    statuses[key] = .unavailable(.notComputed)
                case .unavailable:
                    break
                case .current(let old, let value) where sameInputs && !affected.contains(id):
                    statuses[key] = .retained(identity: old, value: value)
                case .retained where sameInputs && !affected.contains(id):
                    break
                case .stale:
                    break
                case .current, .retained, .pending:
                    // A running attempt with nothing computed yet simply returns
                    // to not computed; anything with a value keeps it as history.
                    if let value = status.lastValue {
                        statuses[key] = .stale(previousIdentity: status.lastIdentity, previousValue: value)
                    } else {
                        statuses[key] = .unavailable(.notComputed)
                    }
                }
            }
        }
        for id in Self.orderedIDs(in: after) where enabled[Array(id.utf8)] == true {
            for category in categories {
                let key = RecheckKey(selectionID: id, category: category)
                if statuses[key] == nil { insert(key, .unavailable(.notComputed)) }
            }
        }
        context = after
        identity = newIdentity
        return plan
    }

    /// Starts an attempt for the present identity. Any earlier attempt for the
    /// same key stops counting. Returns nil for an unknown key or a selection
    /// that is disabled or removed.
    public mutating func beginRecheck(_ key: RecheckKey) -> RecheckToken? {
        guard let status = statuses[key] else { return nil }
        if case .unavailable(let reason) = status, reason == .selectionDisabled || reason == .selectionRemoved {
            return nil
        }
        let token = RecheckToken(key: key, identity: identity, generation: generation)
        statuses[key] = .pending(token, previousIdentity: status.lastIdentity, previousValue: status.lastValue)
        return token
    }

    /// Accepts a value only for the latest attempt on that key, issued since the
    /// latest edit, and only when the response's own identity matches. The
    /// response identity must come from the validated response, not be copied
    /// from the token.
    @discardableResult
    public mutating func receive(_ value: Value, identity responseIdentity: AnalysisIdentity,
                                 for token: RecheckToken) -> Bool {
        guard isActive(token), responseIdentity == identity else { return false }
        statuses[token.key] = .current(identity: identity, value: value)
        return true
    }

    @discardableResult
    public mutating func fail(_ token: RecheckToken) -> Bool {
        guard isActive(token) else { return false }
        statuses[token.key] = .unavailable(.failed)
        return true
    }

    @discardableResult
    public mutating func cancel(_ token: RecheckToken) -> Bool {
        guard isActive(token) else { return false }
        statuses[token.key] = .unavailable(.cancelled)
        return true
    }

    private func isActive(_ token: RecheckToken) -> Bool {
        guard token.generation == generation, token.identity == identity,
              case .pending(let running, _, _)? = statuses[token.key] else { return false }
        return running == token
    }

    private mutating func insert(_ key: RecheckKey, _ status: RecheckStatus<Value>) {
        keys.append(key)
        statuses[key] = status
    }

    /// Distinct selection IDs by exact bytes, in first-occurrence order.
    private static func orderedIDs(in context: Context) -> [String] {
        var seen: Set<[UInt8]> = []
        return context.selections.map(\.id).filter { seen.insert(Array($0.utf8)).inserted }
    }

    /// A repeated ID counts as enabled only when every occurrence is enabled.
    private static func enabledState(in context: Context) -> [[UInt8]: Bool] {
        var state: [[UInt8]: Bool] = [:]
        for selection in context.selections {
            let id = Array(selection.id.utf8)
            state[id] = (state[id] ?? true) && selection.enabled
        }
        return state
    }
}
