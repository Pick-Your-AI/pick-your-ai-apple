import XCTest
@testable import PlannerCore

// Synthetic client kinds, not a second frozen-v1 catalog enumeration.
private enum Kind: String, DependencyParticipantKind {
    case deploymentMode, model, contextPolicy, accelerator, knowledgeBase, tool, unrelated
    case ragPipeline, agentFramework, trainingFramework, trainingCompute, trainingDataset, fineTunedModel
}

private typealias Edge = DependencyInvalidation.Edge<Kind>
private typealias Selection = DependencyInvalidation.Selection<Kind>
private typealias Context = DependencyInvalidation.Context<Kind>
private typealias Ledger = AffectedResultLedger<Kind, String>

private func selection(_ kind: Kind, _ id: String? = nil, enabled: Bool = true) -> Selection {
    Selection(id: id ?? "selection_\(kind.rawValue)", kind: kind, enabled: enabled)
}

private func context(_ mode: DependencyInvalidation.Mode? = .api, _ selections: [Selection] = [],
                     production: Bool? = false) -> Context {
    Context(selections: selections, mode: mode, production: production)
}

private func edge(_ activation: DependencyInvalidation.Activation, _ dependent: Kind, _ dependency: Kind) -> Edge {
    Edge(dependentKind: dependent, dependsOnKind: dependency, activation: activation)
}

private func identity(_ revision: String, build: String = "build_1",
                      locks: [String: String] = ["catalog": "catalog@1", "ruleset": "ruleset@1"]) -> AnalysisIdentity {
    AnalysisIdentity(buildID: build, revision: revision, versionLocks: locks)
}

private func key(_ id: String, _ category: RecheckCategory) -> RecheckKey {
    RecheckKey(selectionID: id, category: category)
}

/// Recomputes every key that needs it and records "label:key" as its value.
private func recheckAll(_ ledger: inout Ledger, label: String) {
    for pending in ledger.keysNeedingRecheck {
        guard let token = ledger.beginRecheck(pending) else { return XCTFail("No token for \(pending)") }
        XCTAssertTrue(ledger.receive("\(label):\(pending)", identity: ledger.identity, for: token))
    }
}

final class DependencyPropagationTests: XCTestCase {
    private let chain = [edge(.always, .contextPolicy, .model), edge(.always, .accelerator, .contextPolicy),
                         edge(.always, .tool, .accelerator)]

    func testPropagationReachesTransitiveParticipantsInBothDirections() {
        let value = context(.api, [selection(.model), selection(.contextPolicy), selection(.accelerator),
                                   selection(.tool), selection(.unrelated)])
        let direct = DependencyInvalidation.affectedParticipants(edges: chain, changedKinds: [.model],
                                                                 before: value, after: value)
        XCTAssertEqual(direct.affectedKinds, [.model, .contextPolicy])
        for changed in [Kind.model, .tool] {
            let result = DependencyInvalidation.propagatedParticipants(edges: chain, changedKinds: [changed],
                                                                       before: value, after: value)
            XCTAssertEqual(result.changedKinds, [changed])
            XCTAssertEqual(result.affectedKinds, [.model, .contextPolicy, .accelerator, .tool])
            XCTAssertEqual(result.participatingEdges.map(\.edgeIndex), [0, 1, 2])
            XCTAssertEqual(result.affectedSelectionIDs,
                           ["selection_model", "selection_contextPolicy", "selection_accelerator", "selection_tool"])
        }
    }

    func testDormantEdgesStopPropagationButUnknownActivityCarriesIt() {
        let edges = [edge(.always, .contextPolicy, .model), edge(.selfHosted, .accelerator, .contextPolicy),
                     edge(.always, .tool, .accelerator)]
        let api = context(.api)
        let known = DependencyInvalidation.propagatedParticipants(edges: edges, changedKinds: [.model],
                                                                  before: api, after: api)
        XCTAssertEqual(known.affectedKinds, [.model, .contextPolicy])
        XCTAssertEqual(known.participatingEdges.map(\.edgeIndex), [0])
        let unknown = context(nil)
        let conservative = DependencyInvalidation.propagatedParticipants(edges: edges, changedKinds: [.model],
                                                                         before: unknown, after: unknown)
        XCTAssertEqual(conservative.affectedKinds, [.model, .contextPolicy, .accelerator, .tool])
        XCTAssertEqual(conservative.participatingEdges.map(\.edgeIndex), [0, 1, 2])
        XCTAssertEqual(conservative.participatingEdges[1].before, .unknown)
    }

    func testActivationChangeSeedsPropagationWithoutADeclaredKind() {
        let edges = [edge(.selfHosted, .accelerator, .model), edge(.always, .tool, .accelerator),
                     edge(.always, .unrelated, .knowledgeBase)]
        let result = DependencyInvalidation.propagatedParticipants(edges: edges, changedKinds: [],
                                                                   before: context(.api), after: context(.selfHosted))
        XCTAssertEqual(result.affectedKinds, [.accelerator, .model, .tool])
        XCTAssertEqual(result.participatingEdges.map(\.edgeIndex), [0, 1])
        XCTAssertEqual(result.participatingEdges.first?.before, .inactive)
        XCTAssertEqual(result.participatingEdges.first?.after, .active)
    }

    func testCyclesSelfEdgesAndDuplicatesTerminateIndependentlyOfOrder() {
        let edges = [edge(.always, .model, .contextPolicy), edge(.always, .contextPolicy, .accelerator),
                     edge(.always, .accelerator, .model), edge(.always, .model, .model),
                     edge(.always, .model, .contextPolicy), edge(.always, .tool, .accelerator),
                     edge(.always, .unrelated, .knowledgeBase)]
        let value = context()
        let forward = DependencyInvalidation.propagatedParticipants(edges: edges, changedKinds: [.contextPolicy],
                                                                    before: value, after: value)
        XCTAssertEqual(forward.affectedKinds, [.model, .contextPolicy, .accelerator, .tool])
        XCTAssertEqual(forward.participatingEdges.map(\.edgeIndex), [0, 1, 2, 3, 4, 5])
        let reversed = DependencyInvalidation.propagatedParticipants(edges: Array(edges.reversed()),
            changedKinds: [.contextPolicy], before: value, after: value)
        XCTAssertEqual(reversed.affectedKinds, forward.affectedKinds)
        XCTAssertEqual(reversed.participatingEdges.map(\.edgeIndex), [1, 2, 3, 4, 5, 6])
    }

    func testPropagationIsASupersetOfDirectParticipation() {
        let edges = [edge(.ragEnabled, .knowledgeBase, .model), edge(.ifSelected, .tool, .knowledgeBase),
                     edge(.always, .contextPolicy, .model), edge(.productionOnly, .accelerator, .tool)]
        let before = context(.api, [selection(.ragPipeline), selection(.knowledgeBase), selection(.tool)], production: nil)
        let after = context(.api, [selection(.knowledgeBase), selection(.tool)], production: nil)
        let direct = DependencyInvalidation.affectedParticipants(edges: edges, changedKinds: [.ragPipeline],
                                                                 before: before, after: after)
        let closed = DependencyInvalidation.propagatedParticipants(edges: edges, changedKinds: [.ragPipeline],
                                                                   before: before, after: after)
        XCTAssertTrue(closed.affectedKinds.isSuperset(of: direct.affectedKinds))
        XCTAssertEqual(closed.affectedKinds, [.ragPipeline, .knowledgeBase, .model, .tool, .contextPolicy, .accelerator])
        XCTAssertEqual(Set(closed.participatingEdges.map(\.edgeIndex)), [0, 1, 2, 3])
        XCTAssertEqual(closed.affectedSelectionIDs,
                       ["selection_ragPipeline", "selection_knowledgeBase", "selection_tool"])
    }
}

final class AffectedResultLedgerTests: XCTestCase {
    // A cyclic compatibility core with an optional RAG tier and one unconnected kind.
    private let cyclicGraph = [
        edge(.always, .model, .contextPolicy), edge(.always, .contextPolicy, .accelerator),
        edge(.always, .accelerator, .model), edge(.always, .model, .model), edge(.always, .model, .contextPolicy),
        edge(.ragEnabled, .knowledgeBase, .model), edge(.ragEnabled, .ragPipeline, .knowledgeBase),
        edge(.ifSelected, .tool, .knowledgeBase)
    ]

    private let tierSelections = [selection(.contextPolicy, "ctx"), selection(.accelerator, "acc"),
                                  selection(.ragPipeline, "rag"), selection(.knowledgeBase, "kb"),
                                  selection(.tool, "tool"), selection(.unrelated, "other")]

    func testInitialLedgerMarksEveryResultUnavailableUntilComputed() {
        let start = context(.api, [selection(.model, "model_a"), selection(.tool, "off", enabled: false)])
        var ledger = Ledger(identity: identity("1"), context: start, categories: [.cost, .quality, .cost])
        XCTAssertEqual(ledger.categories, [.cost, .quality])
        XCTAssertEqual(ledger.keys, [key("model_a", .cost), key("model_a", .quality), key("off", .cost), key("off", .quality)])
        XCTAssertEqual(ledger.status(of: key("model_a", .cost)), .unavailable(.notComputed))
        XCTAssertEqual(ledger.status(of: key("off", .quality)), .unavailable(.selectionDisabled))
        XCTAssertNil(ledger.status(of: key("model_a", .resource)))
        XCTAssertEqual(ledger.keysNeedingRecheck, [key("model_a", .cost), key("model_a", .quality)])
        XCTAssertFalse(ledger.isSettled)
        XCTAssertNil(ledger.beginRecheck(key("off", .cost)))
        recheckAll(&ledger, label: "v1")
        XCTAssertTrue(ledger.isSettled)
        XCTAssertEqual(ledger.status(of: key("model_a", .cost)),
                       .current(identity: identity("1"), value: "v1:model_a/cost"))
    }

    /// The issue's required case: change a model and then the context, and
    /// remove an optional tier, across a cyclic compatibility graph.
    func testModelContextAndOptionalTierChangesInvalidateEveryAffectedResultAcrossACycle() {
        let first = context(.api, [selection(.model, "model_a")] + tierSelections)
        var ledger = Ledger(identity: identity("1"), context: first)
        recheckAll(&ledger, label: "v1")
        XCTAssertTrue(ledger.isSettled)

        // Replace the model. Every result the cycle and the active RAG tier reach
        // becomes stale; the removed model's results become unavailable.
        let second = context(.api, [selection(.model, "model_b")] + tierSelections)
        let modelPlan = ledger.apply(edges: cyclicGraph, changedKinds: [.model], after: second, identity: identity("2"))
        XCTAssertEqual(modelPlan.affectedKinds, [.model, .contextPolicy, .accelerator, .knowledgeBase, .ragPipeline, .tool])
        for category in RecheckCategory.allCases {
            XCTAssertEqual(ledger.status(of: key("model_a", category)), .unavailable(.selectionRemoved))
            XCTAssertEqual(ledger.status(of: key("model_b", category)), .unavailable(.notComputed))
            for id in ["ctx", "acc", "rag", "kb", "tool"] {
                XCTAssertEqual(ledger.status(of: key(id, category)),
                               .stale(previousIdentity: identity("1"), previousValue: "v1:\(id)/\(category.rawValue)"))
            }
            XCTAssertEqual(ledger.status(of: key("other", category)),
                           .retained(identity: identity("1"), value: "v1:other/\(category.rawValue)"))
        }
        XCTAssertEqual(ledger.keysNeedingRecheck.count, 6 * RecheckCategory.allCases.count)
        recheckAll(&ledger, label: "v2")

        // Change the context policy in place: the cycle carries it to every
        // connected component again, but not to the unconnected one.
        let contextPlan = ledger.apply(edges: cyclicGraph, changedKinds: [.contextPolicy], after: second,
                                       identity: identity("3"))
        XCTAssertFalse(contextPlan.affectedKinds.contains(.unrelated))
        XCTAssertEqual(ledger.status(of: key("acc", .resource)),
                       .stale(previousIdentity: identity("2"), previousValue: "v2:acc/resource"))
        recheckAll(&ledger, label: "v3")

        // Remove the optional RAG tier. Its edges turn inactive, which still
        // reaches both ends and, through the cycle, the rest of the core.
        let third = context(.api, [selection(.model, "model_b")] + tierSelections.filter { $0.id != "rag" })
        let tierPlan = ledger.apply(edges: cyclicGraph, changedKinds: [.ragPipeline], after: third, identity: identity("4"))
        XCTAssertEqual(tierPlan.affectedKinds, [.ragPipeline, .knowledgeBase, .model, .contextPolicy, .accelerator, .tool])
        for category in RecheckCategory.allCases {
            XCTAssertEqual(ledger.status(of: key("rag", category)), .unavailable(.selectionRemoved))
            for id in ["model_b", "ctx", "acc", "kb", "tool"] {
                XCTAssertTrue(ledger.status(of: key(id, category))?.needsRecheck == true, "\(id)/\(category)")
            }
            XCTAssertEqual(ledger.status(of: key("other", category)),
                           .retained(identity: identity("1"), value: "v1:other/\(category.rawValue)"))
        }
        recheckAll(&ledger, label: "v4")
        XCTAssertTrue(ledger.isSettled)
        for entry in ledger.keys {
            guard case .current(let computedFor, _)? = ledger.status(of: entry) else { continue }
            XCTAssertEqual(computedFor, identity("4"))
        }

        // Edge order does not change any disposition.
        var reversed = Ledger(identity: identity("1"), context: first)
        recheckAll(&reversed, label: "v1")
        reversed.apply(edges: Array(cyclicGraph.reversed()), changedKinds: [.model], after: second, identity: identity("2"))
        var forward = Ledger(identity: identity("1"), context: first)
        recheckAll(&forward, label: "v1")
        forward.apply(edges: cyclicGraph, changedKinds: [.model], after: second, identity: identity("2"))
        XCTAssertEqual(reversed.keys, forward.keys)
        for entry in forward.keys { XCTAssertEqual(reversed.status(of: entry), forward.status(of: entry)) }
    }

    func testRapidEditsRejectResultsComputedForSupersededInputs() {
        let start = context(.api, [selection(.model, "m"), selection(.contextPolicy, "c"), selection(.unrelated, "u")])
        var ledger = Ledger(identity: identity("1"), context: start, categories: [.cost])
        let graph = [edge(.always, .contextPolicy, .model)]
        let modelCost = key("m", .cost)
        let first = ledger.beginRecheck(modelCost)!
        ledger.apply(edges: graph, changedKinds: [.model], after: start, identity: identity("2"))
        XCTAssertFalse(ledger.receive("late", identity: identity("1"), for: first))
        XCTAssertFalse(ledger.receive("late", identity: identity("2"), for: first))
        XCTAssertEqual(ledger.status(of: modelCost), .unavailable(.notComputed))

        // A running attempt needs a new recheck after any later edit, even one
        // the graph does not route to it, because its token names the earlier identity.
        let second = ledger.beginRecheck(modelCost)!
        ledger.apply(edges: graph, changedKinds: [.unrelated], after: start, identity: identity("3"))
        XCTAssertEqual(ledger.status(of: modelCost), .unavailable(.notComputed))
        XCTAssertFalse(ledger.receive("late", identity: identity("3"), for: second))
        XCTAssertFalse(ledger.fail(second))
        XCTAssertFalse(ledger.cancel(second))

        // A retry supersedes the earlier attempt for the same key.
        let third = ledger.beginRecheck(modelCost)!
        let fourth = ledger.beginRecheck(modelCost)!
        XCTAssertNotEqual(third, fourth)
        XCTAssertFalse(ledger.receive("old", identity: identity("3"), for: third))
        XCTAssertFalse(ledger.receive("mismatch", identity: identity("2"), for: fourth))
        XCTAssertTrue(ledger.receive("fresh", identity: identity("3"), for: fourth))
        XCTAssertFalse(ledger.receive("duplicate", identity: identity("3"), for: fourth))
        XCTAssertEqual(ledger.status(of: modelCost), .current(identity: identity("3"), value: "fresh"))

        // Independent keys accept out-of-order completions.
        let contextCost = ledger.beginRecheck(key("c", .cost))!
        let otherCost = ledger.beginRecheck(key("u", .cost))!
        XCTAssertTrue(ledger.receive("u3", identity: identity("3"), for: otherCost))
        XCTAssertTrue(ledger.receive("c3", identity: identity("3"), for: contextCost))
        XCTAssertTrue(ledger.isSettled)

        // A running retry of a computed value keeps that value as stale history.
        let refresh = ledger.beginRecheck(modelCost)!
        XCTAssertEqual(ledger.status(of: modelCost),
                       .pending(refresh, previousIdentity: identity("3"), previousValue: "fresh"))
        ledger.apply(edges: graph, changedKinds: [.unrelated], after: start, identity: identity("4"))
        XCTAssertEqual(ledger.status(of: modelCost), .stale(previousIdentity: identity("3"), previousValue: "fresh"))
        XCTAssertEqual(ledger.status(of: key("u", .cost)), .stale(previousIdentity: identity("3"), previousValue: "u3"))
        XCTAssertEqual(ledger.status(of: key("c", .cost)), .retained(identity: identity("3"), value: "c3"))
        XCTAssertFalse(ledger.receive("late", identity: identity("4"), for: refresh))
        XCTAssertEqual(ledger.keysNeedingRecheck, [modelCost, key("u", .cost)])
    }

    func testVersionLockOrBuildChangesInvalidateEvenUnaffectedResults() {
        let start = context(.api, [selection(.model, "m"), selection(.unrelated, "u")])
        let changes = [identity("2", locks: ["catalog": "catalog@2", "ruleset": "ruleset@1"]),
                       identity("2", build: "build_2"),
                       identity("2", locks: ["catalog": "catalog@1"])]
        for changed in changes {
            var ledger = Ledger(identity: identity("1"), context: start, categories: [.quality])
            recheckAll(&ledger, label: "v1")
            ledger.apply(edges: [], changedKinds: [.model], after: start, identity: changed)
            XCTAssertEqual(ledger.status(of: key("u", .quality)),
                           .stale(previousIdentity: identity("1"), previousValue: "v1:u/quality"))
            XCTAssertEqual(ledger.identity, changed)
        }
        var sameLocks = Ledger(identity: identity("1"), context: start, categories: [.quality])
        recheckAll(&sameLocks, label: "v1")
        sameLocks.apply(edges: [], changedKinds: [.model], after: start, identity: identity("2"))
        XCTAssertEqual(sameLocks.status(of: key("u", .quality)), .retained(identity: identity("1"), value: "v1:u/quality"))
        XCTAssertFalse(sameLocks.status(of: key("u", .quality))!.isCurrent)
    }

    func testDisableReenableFailAndCancelStayExplicit() {
        let on = context(.api, [selection(.tool, "t"), selection(.model, "m")])
        let off = context(.api, [selection(.tool, "t", enabled: false), selection(.model, "m")])
        var ledger = Ledger(identity: identity("1"), context: on, categories: [.choice, .compatibility])
        recheckAll(&ledger, label: "v1")
        ledger.apply(edges: [], changedKinds: [.tool], after: off, identity: identity("2"))
        XCTAssertEqual(ledger.status(of: key("t", .choice)), .unavailable(.selectionDisabled))
        XCTAssertNil(ledger.beginRecheck(key("t", .choice)))
        XCTAssertTrue(ledger.isSettled)
        ledger.apply(edges: [], changedKinds: [.tool], after: on, identity: identity("3"))
        XCTAssertEqual(ledger.status(of: key("t", .choice)), .unavailable(.notComputed))
        let failing = ledger.beginRecheck(key("t", .choice))!
        XCTAssertTrue(ledger.fail(failing))
        XCTAssertEqual(ledger.status(of: key("t", .choice)), .unavailable(.failed))
        let cancelled = ledger.beginRecheck(key("t", .compatibility))!
        XCTAssertTrue(ledger.cancel(cancelled))
        XCTAssertEqual(ledger.status(of: key("t", .compatibility)), .unavailable(.cancelled))
        XCTAssertEqual(ledger.keysNeedingRecheck, [key("t", .choice), key("t", .compatibility)])
        XCTAssertFalse(ledger.isSettled)
    }

    func testSelectionIdentitiesCompareByExactBytes() {
        let composed = "selection_\u{00e9}", decomposed = "selection_e\u{0301}"
        XCTAssertNotEqual(key(composed, .cost), key(decomposed, .cost))
        XCTAssertEqual(Set([key(composed, .cost), key(decomposed, .cost), key(composed, .cost)]).count, 2)
        let start = context(.api, [selection(.model, composed), selection(.model, decomposed)])
        var ledger = Ledger(identity: identity("1"), context: start, categories: [.cost])
        XCTAssertEqual(ledger.keys.map { Array($0.selectionID.utf8) }, [composed, decomposed].map { Array($0.utf8) })
        let token = ledger.beginRecheck(key(composed, .cost))!
        XCTAssertTrue(ledger.receive("first", identity: identity("1"), for: token))
        XCTAssertEqual(ledger.status(of: key(decomposed, .cost)), .unavailable(.notComputed))
    }
}
