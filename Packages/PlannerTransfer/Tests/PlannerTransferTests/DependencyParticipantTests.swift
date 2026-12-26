import Foundation
import PlannerCore
import XCTest
@testable import PlannerTransfer

final class DependencyParticipantTests: XCTestCase {
    private typealias Context = DependencyInvalidation.Context<CatalogKind>
    private typealias Selection = DependencyInvalidation.Selection<CatalogKind>

    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json")))
    }

    private func context(_ mode: DependencyInvalidation.Mode? = .api,
                         kinds: [CatalogKind] = [], production: Bool? = false) -> Context {
        Context(selections: kinds.map { Selection(id: "selection_\($0.rawValue)", kind: $0, enabled: true) },
                mode: mode, production: production)
    }

    private func graphWithEdges(_ rows: [[String: Any]]) throws -> DependencyGraph {
        var source = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture("dependency-graph")) as? [String: Any])
        source["edges"] = rows
        return try DependencyGraph.decode(JSONSerialization.data(withJSONObject: source, options: .sortedKeys))
    }

    private func row(_ id: String, _ activation: String, dependent: String = "accelerator",
                     dependency: String = "model", relationship: String = "constrains") -> [String: Any] {
        ["id": id, "dependent_kind": dependent, "depends_on_kind": dependency,
         "relationship": relationship, "activation": activation, "rationale": "Synthetic participant probe"]
    }

    func testActualFrozenModeOnlyEdgeReachesBothEndpointsAndKeepsGraphIdentity() throws {
        let graph = try DependencyGraph.decode(fixture("dependency-graph"))
        let original = try graph.encoded()
        let index = try XCTUnwrap(graph.edges.firstIndex { $0.id == "dep.accelerator.model" })
        XCTAssertEqual(graph.edges[index].dependentKind, .accelerator)
        XCTAssertEqual(graph.edges[index].dependsOnKind, .model)
        XCTAssertEqual(graph.edges[index].activation, .selfHosted)
        let api = context(.api, kinds: [.deploymentMode, .model, .accelerator])
        let local = context(.selfHosted, kinds: [.deploymentMode, .model, .accelerator])
        for (before, after) in [(api, local), (local, api)] {
            let plan = graph.affectedParticipants(changedKinds: [.deploymentMode], before: before, after: after)
            XCTAssertEqual(plan.graphID, graph.id)
            XCTAssertEqual(plan.graphRevision, graph.revision)
            XCTAssertEqual(plan.participants.changedKinds, [.deploymentMode])
            XCTAssertTrue(plan.participants.participatingEdges.contains { $0.edgeIndex == index })
            XCTAssertTrue(plan.participants.affectedKinds.isSuperset(of: [.accelerator, .model]))
            XCTAssertEqual(plan.participants.affectedSelectionIDs,
                           ["selection_deployment_mode", "selection_model", "selection_accelerator"])
        }
        XCTAssertEqual(try graph.encoded(), original)
        XCTAssertEqual(graph.edges.count, 59)
    }

    func testEachFrozenActivationHasItsOwnExplicitAdapterBehavior() throws {
        let labels = DependencyActivation.allCases
        let graph = try graphWithEdges(labels.enumerated().map { row("dep.synthetic.\($0.offset)", $0.element.rawValue) })
        let before = context()
        let cases: [(Context, Set<DependencyActivation>)] = [
            (context(.managed), [.nonAPI]),
            (context(.selfHosted), [.selfHosted, .nonAPI]),
            (context(.hybrid), [.selfHosted, .nonAPI]),
            (context(kinds: [.ragPipeline]), [.ragEnabled]),
            (context(kinds: [.agentFramework]), [.agentsEnabled]),
            (context(kinds: [.trainingFramework]), [.fineTuningEnabled]),
            (context(kinds: [.trainingCompute]), [.fineTuningEnabled]),
            (context(kinds: [.trainingDataset]), [.fineTuningEnabled]),
            (context(kinds: [.fineTunedModel]), [.fineTuningEnabled]),
            (context(kinds: [.model, .accelerator]), [.ifSelected]),
            (context(production: true), [.productionOnly]),
            (context(nil, production: nil), [.selfHosted, .nonAPI, .productionOnly])
        ]
        for (after, expected) in cases {
            let plan = graph.affectedParticipants(changedKinds: [], before: before, after: after)
            let actual = Set(plan.participants.participatingEdges.map { graph.edges[$0.edgeIndex].activation })
            XCTAssertEqual(actual, expected)
        }
        let all = context(.hybrid, kinds: CatalogKind.allCases, production: true)
        let incident = graph.affectedParticipants(changedKinds: [.model], before: all, after: all)
        XCTAssertEqual(incident.participants.participatingEdges.map(\.edgeIndex), Array(labels.indices))
        XCTAssertTrue(incident.participants.participatingEdges.allSatisfy { $0.before == .active && $0.after == .active })
    }

    func testGraphDuplicatesCyclesAndRelationshipLabelsRemainSourceEvidence() throws {
        let rows = [row("dep.same", "always", dependent: "model", dependency: "context_policy", relationship: "requires"),
                    row("dep.reverse", "always", dependent: "context_policy", dependency: "model", relationship: "informs"),
                    row("dep.same", "always", dependent: "model", dependency: "context_policy", relationship: "produces"),
                    row("dep.self", "always", dependent: "model", dependency: "model")]
        let graph = try graphWithEdges(rows)
        let original = try graph.encoded()
        let value = context(kinds: [.model, .contextPolicy])
        let plan = graph.affectedParticipants(changedKinds: [.model], before: value, after: value)
        XCTAssertEqual(plan.participants.participatingEdges.map(\.edgeIndex), [0, 1, 2, 3])
        XCTAssertEqual(plan.participants.affectedKinds, [.model, .contextPolicy])
        XCTAssertEqual(graph.edges.map(\.id), ["dep.same", "dep.reverse", "dep.same", "dep.self"])
        XCTAssertEqual(graph.edges.map(\.relationship), [.requires, .informs, .produces, .constrains])
        XCTAssertEqual(try graph.encoded(), original)
    }

    func testValidatedBuildContextRetainsDisabledAndRemovedSelectionIdentities() throws {
        let data = try fixture("build")
        let original = try BuildTransfer.snapshot(fromDraftJSON: data)
        // Retain exact fixture decimals; Foundation's NSNumber bridge can change
        // fractional digits before the bounded JSON parser sees the new draft.
        var root = try XCTUnwrap(original.value.object)
        var rows = try XCTUnwrap(root["selections"]?.array)
        XCTAssertGreaterThan(rows.count, 2)
        var first = try XCTUnwrap(rows[0].object)
        let removed = try XCTUnwrap(rows[1].object)
        let oldID = try XCTUnwrap(first["id"]?.string)
        let removedID = try XCTUnwrap(removed["id"]?.string)
        let oldKind = try XCTUnwrap(CatalogKind(rawValue: XCTUnwrap(first["kind"]?.string)))
        let removedKind = try XCTUnwrap(CatalogKind(rawValue: XCTUnwrap(removed["kind"]?.string)))
        first["enabled"] = .bool(false)
        rows[0] = .object(first)
        rows.remove(at: 1)
        root["selections"] = .array(rows)
        root["revision"] = .number(2)
        let changed = try BuildTransfer.snapshot(fromDraftJSON: JSONEncoder().encode(JSONValue.object(root)))
        XCTAssertEqual(changed.value, .object(root))
        let before = original.dependencyContext(mode: nil, production: nil)
        let after = changed.dependencyContext(mode: nil, production: nil)
        XCTAssertNil(before.mode)
        XCTAssertNil(before.production)
        XCTAssertEqual(after.selections.first?.id, oldID)
        XCTAssertEqual(after.selections.first?.enabled, false)
        XCTAssertFalse(after.selections.contains { $0.id == removedID })
        let graph = try DependencyGraph.decode(fixture("dependency-graph"))
        let plan = graph.affectedParticipants(changedKinds: [oldKind, removedKind], before: before, after: after)
        XCTAssertTrue(plan.participants.affectedSelectionIDs.contains(oldID))
        XCTAssertTrue(plan.participants.affectedSelectionIDs.contains(removedID))
        XCTAssertEqual(before.selections.count, rows.count + 1)
        XCTAssertEqual(try BuildTransfer.snapshot(fromDraftJSON: original.encoded()), original)
    }

    func testFrozenGraphPropagatesAContextChangeAndAnOptionalTierRemovalToStoredResults() throws {
        let graph = try DependencyGraph.decode(fixture("dependency-graph"))
        XCTAssertEqual(graph.invalidationEdges.count, graph.edges.count)
        for (projected, original) in zip(graph.invalidationEdges, graph.edges) {
            XCTAssertEqual(projected.dependentKind, original.dependentKind)
            XCTAssertEqual(projected.dependsOnKind, original.dependsOnKind)
        }
        let api = context(.api, kinds: [.model, .contextPolicy, .costPolicy, .dataSource])

        // In API mode a context policy edit reaches the cost policy only through
        // the model, so the direct plan misses it and the propagated plan keeps it.
        let direct = graph.affectedParticipants(changedKinds: [.contextPolicy], before: api, after: api)
        XCTAssertEqual(direct.participants.affectedKinds, [.contextPolicy, .model])
        let propagated = graph.propagatedParticipants(changedKinds: [.contextPolicy], before: api, after: api)
        XCTAssertEqual(propagated.graphID, graph.id)
        XCTAssertEqual(propagated.participants.affectedKinds,
                       [.contextPolicy, .model, .deploymentMode, .modelProvider, .guardrail, .evaluationSuite,
                        .deploymentTarget, .monitoringStack, .costPolicy])
        XCTAssertEqual(propagated.participants.affectedSelectionIDs,
                       ["selection_model", "selection_context_policy", "selection_cost_policy"])

        let identity = { (revision: String) in
            AnalysisIdentity(buildID: "build", revision: revision, versionLocks: ["graph": graph.id])
        }
        var ledger = AffectedResultLedger<CatalogKind, String>(identity: identity("1"), context: api,
                                                               categories: [.cost, .resource])
        for key in ledger.keysNeedingRecheck {
            let token = try XCTUnwrap(ledger.beginRecheck(key))
            XCTAssertTrue(ledger.receive("v1", identity: identity("1"), for: token))
        }
        ledger.apply(edges: graph.invalidationEdges, changedKinds: [.contextPolicy], after: api, identity: identity("2"))
        let cost = RecheckKey(selectionID: "selection_cost_policy", category: .cost)
        let data = RecheckKey(selectionID: "selection_data_source", category: .cost)
        XCTAssertEqual(ledger.status(of: cost), .stale(previousIdentity: identity("1"), previousValue: "v1"))
        XCTAssertEqual(ledger.status(of: data), .retained(identity: identity("1"), value: "v1"))

        // Removing the RAG tier turns its edges inactive. The removed pipeline is
        // unavailable and every connected selection, including the data source
        // behind the knowledge base, needs a recheck.
        let rag = context(.api, kinds: [.model, .ragPipeline, .knowledgeBase, .embeddingModel, .vectorDatabase,
                                        .dataSource, .costPolicy])
        let withoutRAG = context(.api, kinds: [.model, .knowledgeBase, .embeddingModel, .vectorDatabase,
                                               .dataSource, .costPolicy])
        var tier = AffectedResultLedger<CatalogKind, String>(identity: identity("1"), context: rag, categories: [.quality])
        for key in tier.keysNeedingRecheck {
            let token = try XCTUnwrap(tier.beginRecheck(key))
            XCTAssertTrue(tier.receive("v1", identity: identity("1"), for: token))
        }
        let plan = tier.apply(edges: graph.invalidationEdges, changedKinds: [.ragPipeline], after: withoutRAG,
                              identity: identity("2"))
        XCTAssertTrue(plan.affectedKinds.isSuperset(of: [.ragPipeline, .knowledgeBase, .embeddingModel,
                                                         .vectorDatabase, .dataSource, .model, .costPolicy]))
        XCTAssertEqual(tier.status(of: RecheckKey(selectionID: "selection_rag_pipeline", category: .quality)),
                       .unavailable(.selectionRemoved))
        XCTAssertEqual(tier.keysNeedingRecheck.map(\.selectionID), withoutRAG.selections.map(\.id))
    }

    func testMalformedBuildAndGraphStillRejectBeforeAnyAdapterProjection() throws {
        let original = try BuildTransfer.snapshot(fromDraftJSON: fixture("build"))
        var build = try XCTUnwrap(original.value.object)
        var selections = try XCTUnwrap(build["selections"]?.array)
        var first = try XCTUnwrap(selections[0].object)
        first["enabled"] = .null
        selections[0] = .object(first)
        build["selections"] = .array(selections)
        // Preserve every exact decimal so this negative control proves the
        // enabled-field schema rejection, rather than an unrelated number error.
        XCTAssertThrowsError(try BuildTransfer.snapshot(fromDraftJSON: JSONEncoder().encode(JSONValue.object(build)))) {
            XCTAssertEqual($0 as? TransferError, .schemaViolation)
        }
        XCTAssertThrowsError(try graphWithEdges([row("dep.bad", "future_activation")]))
        XCTAssertFalse(original.dependencyContext(mode: nil, production: nil).selections.isEmpty)
    }
}
