import Foundation
import XCTest
@testable import PlannerCore

// #70: the Apple governed-evaluator adapter against the pinned canonical report
// vectors. Expected verdicts come from governed-evaluator-golden.json, which
// tools/conformance/governed_golden.py derives from the same vector bytes without
// any Swift code. All payloads are synthetic frozen-v1 fixtures.
final class GovernedEvaluatorTests: XCTestCase, @unchecked Sendable {
    // MARK: Fixtures

    private struct VectorBundle: Decodable {
        let lock: [String: String]
        let schema: String
        let cases: [Vector]
    }

    private struct Vector: Decodable {
        let id: String
        let valid: Bool
        let payloadJSON: String
    }

    private struct Golden: Decodable {
        struct Vectors: Decodable {
            let file: String
            let sha256: String
            let lock: [String: String]
        }
        struct Identity: Decodable {
            let buildID: String
            let buildRevision: Int
            let catalogSnapshotID: String
            let rulesetID: String
            let rulesetVersion: String
            let dependencyGraphID: String
            let dependencyGraphRevision: Int
            private enum CodingKeys: String, CodingKey {
                case buildID = "build_id"
                case buildRevision = "build_revision"
                case catalogSnapshotID = "catalog_snapshot_id"
                case rulesetID = "ruleset_id"
                case rulesetVersion = "ruleset_version"
                case dependencyGraphID = "dependency_graph_id"
                case dependencyGraphRevision = "dependency_graph_revision"
            }
        }
        struct FindingRef: Decodable {
            let outcome: String
            let severity: String
        }
        struct ReportCase: Decodable {
            let id: String
            let verdict: String
            let pass: Bool
            let reason: String?
            let result: String?
            let readiness: String?
            let summaryAgrees: Bool?
            let firstFinding: FindingRef?
            let tally: [String: [String: Int]]?
            private enum CodingKeys: String, CodingKey {
                case id, verdict, pass, reason, result, readiness, tally
                case summaryAgrees = "summary_agrees"
                case firstFinding = "first_finding"
            }
        }
        struct TransportCase: Decodable {
            let id: String
            let transport: String
            let reason: String
        }
        let schemaVersion: String
        let issue: String
        let vectors: Vectors
        let requestedIdentity: Identity
        let reportCases: [ReportCase]
        let transportCases: [TransportCase]
        private enum CodingKeys: String, CodingKey {
            case issue, vectors
            case schemaVersion = "schema_version"
            case requestedIdentity = "requested_identity"
            case reportCases = "report_cases"
            case transportCases = "transport_cases"
        }
    }

    private func resource(_ name: String) throws -> Data {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")
                ?? Bundle.module.url(forResource: name, withExtension: "json"),
            name
        )
        return try Data(contentsOf: url)
    }

    private func vectors() throws -> VectorBundle {
        try JSONDecoder().decode(VectorBundle.self, from: resource("evaluation-vectors"))
    }

    private func golden() throws -> Golden {
        try JSONDecoder().decode(Golden.self, from: resource("governed-evaluator-golden"))
    }

    private func payload(_ id: String) throws -> Data {
        let vector = try XCTUnwrap(vectors().cases.first { $0.id == id }, id)
        return Data(vector.payloadJSON.utf8)
    }

    private func payload(_ id: String, changing fields: [String: Any]) throws -> Data {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: payload(id)) as? [String: Any])
        for (key, value) in fields { object[key] = value }
        return try JSONSerialization.data(withJSONObject: object)
    }

    private func requested(revision: Int? = nil) throws -> AnalysisIdentity {
        let pins = try golden().requestedIdentity
        return .frozenV1Evaluation(
            buildID: pins.buildID,
            buildRevision: revision ?? pins.buildRevision,
            catalogSnapshotID: pins.catalogSnapshotID,
            rulesetID: pins.rulesetID,
            rulesetVersion: pins.rulesetVersion,
            dependencyGraphID: pins.dependencyGraphID,
            dependencyGraphRevision: pins.dependencyGraphRevision
        )
    }

    // MARK: Transports

    private struct StubFailure: Error {}

    private enum Reply: Sendable {
        case data(Data)
        case offline
        case serviceUnavailable
        case otherError
        case cancelled

        init(golden transport: String) throws {
            switch transport {
            case "offline": self = .offline
            case "service_unavailable": self = .serviceUnavailable
            case "other_error": self = .otherError
            case "cancelled": self = .cancelled
            case let bytes where bytes.hasPrefix("bytes:"):
                let hex = Array(bytes.dropFirst("bytes:".count))
                var data = Data()
                var index = 0
                while index + 1 < hex.count {
                    data.append(try XCTUnwrap(UInt8(String(hex[index...index + 1]), radix: 16)))
                    index += 2
                }
                self = .data(data)
            default:
                throw StubFailure()
            }
        }
    }

    private struct StubTransport: GovernedEvaluationTransport {
        let reply: Reply
        func evaluationReport(for identity: AnalysisIdentity) async throws -> Data {
            switch reply {
            case .data(let data): return data
            case .offline: throw GovernedEvaluationTransportError.offline
            case .serviceUnavailable: throw GovernedEvaluationTransportError.serviceUnavailable
            case .otherError: throw StubFailure()
            case .cancelled: throw CancellationError()
            }
        }
    }

    private actor Recorder {
        private(set) var identities: [AnalysisIdentity] = []
        func record(_ identity: AnalysisIdentity) { identities.append(identity) }
    }

    private struct RecordingTransport: GovernedEvaluationTransport {
        let recorder: Recorder
        let body: Data
        func evaluationReport(for identity: AnalysisIdentity) async throws -> Data {
            await recorder.record(identity)
            return body
        }
    }

    private func evaluator(_ reply: Reply) -> GovernedEvaluator<StubTransport> {
        GovernedEvaluator(transport: StubTransport(reply: reply))
    }

    private func parts(_ verdict: GovernedVerdict) -> (kind: String, result: String?, readiness: String?, reason: String?) {
        switch verdict {
        case let .reported(result, readiness):
            return ("reported", result.rawValue, readiness.rawValue, nil)
        case let .held(reason, result, readiness):
            return ("held", result.rawValue, readiness.rawValue, reason.rawValue)
        case let .unavailable(reason):
            return ("unavailable", nil, nil, reason.rawValue)
        }
    }

    private func table(_ tally: GovernedFindingTally) -> [String: [String: Int]] {
        Dictionary(uniqueKeysWithValues: tally.counts.map { outcome, severities in
            (outcome.rawValue, Dictionary(uniqueKeysWithValues: severities.map { ($0.key.rawValue, $0.value) }))
        })
    }

    // MARK: Golden vectors

    func testGoldenExpectationsCoverEveryPinnedCanonicalVector() throws {
        let golden = try golden()
        let bundle = try vectors()
        XCTAssertEqual(golden.schemaVersion, "apple-governed-evaluator-golden-1")
        XCTAssertEqual(golden.vectors.file, "evaluation-vectors.json")
        XCTAssertEqual(golden.vectors.lock, bundle.lock)
        XCTAssertEqual(bundle.lock["contract_version"], "1.0.0")
        XCTAssertEqual(golden.vectors.sha256.count, 64)
        XCTAssertEqual(golden.reportCases.map(\.id), bundle.cases.map(\.id))
        let kinds = Set(golden.reportCases.map(\.verdict))
        XCTAssertEqual(kinds, ["reported", "held", "unavailable"])
        XCTAssertTrue(golden.reportCases.contains { $0.pass })
        XCTAssertTrue(golden.reportCases.contains { !$0.pass && $0.verdict != "unavailable" })
    }

    func testAppleVerdictsMatchGoldenOutcomesAndSeverities() async throws {
        let golden = try golden()
        let identity = try requested()
        var covered = Set<String>()
        for expected in golden.reportCases {
            let store = AnalysisStore<EvaluationReport>()
            let outcome = await evaluator(.data(try payload(expected.id))).evaluate(identity, in: store)
            let actual = parts(outcome.verdict)
            XCTAssertEqual(actual.kind, expected.verdict, expected.id)
            XCTAssertEqual(outcome.verdict.isPass, expected.pass, expected.id)
            XCTAssertEqual(outcome.requested, identity, expected.id)
            let state = await store.state
            if expected.verdict == "unavailable" {
                XCTAssertEqual(actual.reason, expected.reason, expected.id)
                XCTAssertNil(outcome.report, expected.id)
                XCTAssertNil(outcome.tally, expected.id)
                XCTAssertFalse(outcome.describes(identity), expected.id)
                XCTAssertEqual(state, .unavailable(identity: identity, reason: .failed), expected.id)
                continue
            }
            let report = try XCTUnwrap(outcome.report, expected.id)
            let tally = try XCTUnwrap(outcome.tally, expected.id)
            XCTAssertEqual(actual.result, expected.result, expected.id)
            XCTAssertEqual(actual.readiness, expected.readiness, expected.id)
            XCTAssertEqual(table(tally), expected.tally, expected.id)
            XCTAssertEqual(tally.agrees(with: report.summary), expected.summaryAgrees, expected.id)
            XCTAssertEqual(report.findings.first?.outcome.rawValue, expected.firstFinding?.outcome, expected.id)
            XCTAssertEqual(report.findings.first?.severity.rawValue, expected.firstFinding?.severity, expected.id)
            if expected.verdict == "held" {
                XCTAssertEqual(actual.reason, GovernedHoldReason.summaryDisagreesWithFindings.rawValue, expected.id)
            }
            // The report is the canonical evaluator's, unchanged, and current only
            // for the inputs it names.
            XCTAssertEqual(report, try EvaluationReport.decode(payload(expected.id)), expected.id)
            XCTAssertTrue(outcome.describes(identity), expected.id)
            XCTAssertFalse(outcome.describes(try requested(revision: 2)), expected.id)
            guard case let .current(_, value) = state else {
                XCTFail("\(expected.id): expected a current report, got \(state)")
                continue
            }
            XCTAssertEqual(value, report, expected.id)
            for (outcomeName, severities) in expected.tally ?? [:] {
                for (severityName, count) in severities {
                    let o = try XCTUnwrap(EvaluationOutcome(rawValue: outcomeName))
                    let s = try XCTUnwrap(EvaluationSeverity(rawValue: severityName))
                    XCTAssertEqual(tally.count(o, s), count, expected.id)
                    covered.insert("\(outcomeName)/\(severityName)")
                }
            }
        }
        // Positive, negative, unknown and skipped outcomes at every severity.
        for outcomeName in ["pass", "fail", "unknown", "skipped"] {
            for severityName in ["error", "warning", "info"] {
                XCTAssertTrue(covered.contains("\(outcomeName)/\(severityName)"), "\(outcomeName)/\(severityName)")
            }
        }
    }

    // MARK: Offline and transport boundary

    func testUnavailableEvaluationStaysExplicitAndNeverBecomesPass() async throws {
        let golden = try golden()
        let identity = try requested()
        XCTAssertFalse(golden.transportCases.isEmpty)
        for expected in golden.transportCases {
            let store = AnalysisStore<EvaluationReport>()
            // An earlier pass for the very same inputs must not survive as current.
            let earlier = await evaluator(.data(try payload("evaluation-report/valid"))).evaluate(identity, in: store)
            XCTAssertTrue(earlier.verdict.isPass, expected.id)

            let outcome = await evaluator(try Reply(golden: expected.transport)).evaluate(identity, in: store)
            XCTAssertEqual(outcome.verdict, .unavailable(try XCTUnwrap(GovernedUnavailableReason(rawValue: expected.reason))), expected.id)
            XCTAssertFalse(outcome.verdict.isPass, expected.id)
            XCTAssertNil(outcome.report, expected.id)
            XCTAssertFalse(outcome.describes(identity), expected.id)
            let state = await store.state
            let storeReason: AnalysisUnavailableReason = expected.reason == "cancelled" ? .cancelled : .failed
            XCTAssertEqual(state, .unavailable(identity: identity, reason: storeReason), expected.id)
        }
    }

    func testNoUnavailableOrHeldVerdictIsPass() {
        for reason in GovernedUnavailableReason.allCases {
            XCTAssertFalse(GovernedVerdict.unavailable(reason).isPass, reason.rawValue)
        }
        for result in [EvaluationResult.valid, .invalid, .indeterminate] {
            for readiness in [EvaluationReadiness.ready, .blocked, .needsReview] {
                let held = GovernedVerdict.held(.summaryDisagreesWithFindings, reportedResult: result, readiness: readiness)
                XCTAssertFalse(held.isPass)
                // Compatibility result and deployment readiness stay separate.
                XCTAssertEqual(GovernedVerdict.reported(result: result, readiness: readiness).isPass, result == .valid)
            }
        }
    }

    func testReportForOtherGovernedInputsIsRefusedAndNotCurrent() async throws {
        let identity = try requested(revision: 2)
        let store = AnalysisStore<EvaluationReport>()
        let outcome = await evaluator(.data(try payload("evaluation-report/valid"))).evaluate(identity, in: store)
        XCTAssertEqual(outcome.verdict, .unavailable(.identityMismatch))
        XCTAssertFalse(outcome.verdict.isPass)
        let state = await store.state
        XCTAssertEqual(state, .unavailable(identity: identity, reason: .failed))
    }

    func testTransportReceivesOnlyTheRequestedGovernedInputs() async throws {
        let identity = try requested()
        let recorder = Recorder()
        let evaluator = GovernedEvaluator(
            transport: RecordingTransport(recorder: recorder, body: try payload("evaluation-report/valid"))
        )
        let outcome = await evaluator.evaluate(identity, in: AnalysisStore<EvaluationReport>())
        XCTAssertTrue(outcome.verdict.isPass)
        let seen = await recorder.identities
        XCTAssertEqual(seen, [identity])
    }

    // MARK: Rapid edits

    func testLateResponseAfterRapidEditIsSupersededAndCannotOverwrite() async throws {
        let first = try requested(revision: 1)
        let second = try requested(revision: 2)
        let store = AnalysisStore<EvaluationReport>()
        let firstRequest = await store.begin(for: first)
        let secondRequest = await store.begin(for: second)

        // The revision 1 report arrives after the edit to revision 2.
        let late = await evaluator(.data(try payload("evaluation-report/valid"))).complete(firstRequest, in: store)
        XCTAssertEqual(late.verdict, .unavailable(.superseded))
        XCTAssertFalse(late.verdict.isPass)
        var state = await store.state
        XCTAssertEqual(state, .pending(secondRequest))

        // A late failure for revision 1 cannot fail revision 2's attempt either.
        let lateFailure = await evaluator(.offline).complete(firstRequest, in: store)
        XCTAssertEqual(lateFailure.verdict, .unavailable(.superseded))
        state = await store.state
        XCTAssertEqual(state, .pending(secondRequest))

        let currentBody = try payload("evaluation-report/valid", changing: ["build_revision": 2])
        let current = await evaluator(.data(currentBody)).complete(secondRequest, in: store)
        XCTAssertTrue(current.verdict.isPass)
        XCTAssertTrue(current.describes(second))
        XCTAssertFalse(current.describes(first))
        state = await store.state
        XCTAssertEqual(state, .current(request: secondRequest, value: try XCTUnwrap(current.report)))

        // A duplicate completion of the same attempt changes nothing.
        let duplicate = await evaluator(.data(currentBody)).complete(secondRequest, in: store)
        XCTAssertEqual(duplicate.verdict, .unavailable(.superseded))
        let after = await store.state
        XCTAssertEqual(after, state)
    }

    func testHeldReportIsPreservedAsCurrentButNotPass() async throws {
        let identity = try requested()
        let store = AnalysisStore<EvaluationReport>()
        let id = "evaluation-report/outcome/fail/error"
        let outcome = await evaluator(.data(try payload(id))).evaluate(identity, in: store)
        XCTAssertEqual(
            outcome.verdict,
            .held(.summaryDisagreesWithFindings, reportedResult: .valid, readiness: .needsReview)
        )
        XCTAssertFalse(outcome.verdict.isPass)
        let report = try XCTUnwrap(outcome.report)
        XCTAssertEqual(report.summary.failed, 0)
        XCTAssertEqual(outcome.tally?.count(.fail), 1)
        XCTAssertEqual(outcome.tally?.count(.fail, .error), 1)
        let state = await store.state
        guard case let .current(_, value) = state else { return XCTFail("expected current, got \(state)") }
        XCTAssertEqual(value, report)
    }
}
