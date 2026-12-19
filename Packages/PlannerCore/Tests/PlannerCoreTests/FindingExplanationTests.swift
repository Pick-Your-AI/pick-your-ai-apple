import Foundation
import XCTest
@testable import PlannerCore

final class FindingExplanationTests: XCTestCase {
    private struct VectorBundle: Decodable {
        let cases: [Vector]
    }

    private struct Vector: Decodable {
        let id: String
        let valid: Bool
        let payloadJSON: String
    }

    private func reports() throws -> [String: EvaluationReport] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "evidence-vectors", withExtension: "json", subdirectory: "Fixtures")
            ?? Bundle.module.url(forResource: "evidence-vectors", withExtension: "json"))
        let bundle = try JSONDecoder().decode(VectorBundle.self, from: Data(contentsOf: url))
        var reports: [String: EvaluationReport] = [:]
        for vector in bundle.cases where vector.valid {
            reports[vector.id] = try EvaluationReport.decode(Data(vector.payloadJSON.utf8))
        }
        XCTAssertEqual(reports.count, 32)
        return reports
    }

    private func report(_ id: String) throws -> EvaluationReport {
        try XCTUnwrap(try reports()[id], id)
    }

    private func context(_ report: EvaluationReport, revision: Int? = nil, buildID: String? = nil,
                         settings: [(selectionID: String, label: String)]) throws -> FindingSettingsContext {
        try FindingSettingsContext(buildID: buildID ?? report.buildID, buildRevision: revision ?? report.buildRevision,
                                   settings: settings)
    }

    func testAttentionStaysSeparateFromReportedSeverityAndMissingEvidence() throws {
        var outcomes = Set<String>()
        for (id, report) in try reports() {
            let set = FindingExplanationSet(report: report, settings: nil)
            XCTAssertEqual(set.explanations.count, report.findings.count, id)
            for (index, finding) in report.findings.enumerated() {
                let explanation = set.explanations[index]
                XCTAssertEqual(explanation.position, index + 1, id)
                XCTAssertEqual(explanation.outcome, finding.outcome, id)
                XCTAssertEqual(explanation.severity, finding.severity, id)
                XCTAssertEqual(explanation.evidence, finding.evidencePresence, id)
                XCTAssertEqual(explanation.cause, finding.message, id)
                XCTAssertEqual(explanation.ruleID, finding.ruleID, id)
                XCTAssertEqual(explanation.code, finding.code, id)
                XCTAssertEqual(explanation.rulesetID, report.rulesetID, id)
                XCTAssertEqual(explanation.rulesetVersion, report.rulesetVersion, id)
                XCTAssertEqual(explanation.evidenceSourceVersions, finding.evidence?.map(\.sourceVersion) ?? [], id)
                let expected: FindingAttention = switch finding.outcome {
                case .fail: .correctionNeeded
                case .unknown: .inputNeeded
                case .pass: .nothingToCorrect
                case .skipped: .notEvaluated
                }
                XCTAssertEqual(explanation.attention, expected, id)
                XCTAssertEqual(explanation.attention.isActionable, [.fail, .unknown].contains(finding.outcome), id)
                outcomes.insert(finding.outcome.rawValue)
            }
            XCTAssertEqual(set.actionable.map(\.position),
                           set.explanations.filter { [.fail, .unknown].contains($0.outcome) }.map(\.position), id)
        }
        XCTAssertEqual(outcomes, ["pass", "fail", "unknown", "skipped"])
    }

    func testNextStepKeepsReportedTextVerbatimAndNeverInventsAFix() throws {
        let reported = try report("evidence/explanation/reported-action")
        let explanation = try XCTUnwrap(FindingExplanationSet(report: reported, settings: nil).explanations.first)
        let remediation = try XCTUnwrap(reported.findings.first?.remediation)
        XCTAssertEqual(explanation.nextStep, .reported(remediation))
        XCTAssertTrue(remediation.contains("**reported**"))
        XCTAssertEqual(explanation.attention, .correctionNeeded)
        for id in ["absent-action", "empty-action", "whitespace-action"] {
            let report = try report("evidence/explanation/\(id)")
            let explanation = try XCTUnwrap(FindingExplanationSet(report: report, settings: nil).explanations.first)
            XCTAssertEqual(explanation.nextStep, .notDescribed, id)
        }
        XCTAssertEqual(FindingNextStep(" \t\n\r\u{00A0}"), .notDescribed)
        XCTAssertEqual(FindingNextStep(" keep "), .reported(" keep "))
        XCTAssertNotEqual(FindingNextStep("caf\u{E9}"), FindingNextStep("cafe\u{301}"))
    }

    func testParticipantsOpenOnlySettingsOfTheExactCurrentRevision() throws {
        let report = try report("evidence/explanation/reported-action")
        let settings = try context(report, settings: [("sel_other", "Other setting"), ("sel_z_limit", "Context limit")])
        let set = FindingExplanationSet(report: report, settings: settings)
        XCTAssertEqual(set.availability, .current)
        let explanation = try XCTUnwrap(set.explanations.first)
        XCTAssertEqual(explanation.participants.map(\.selectionID), ["sel_z_limit", "sel_a_model"])
        XCTAssertEqual(explanation.participants.map(\.position), [1, 2])
        let target = FindingSettingTarget(buildID: "build.explanation.fixture", buildRevision: 7,
                                          selectionID: "sel_z_limit", settingLabel: "Context limit")
        XCTAssertEqual(explanation.participants[0].resolution, .setting(target))
        XCTAssertEqual(explanation.participants[1].resolution, .notInCurrentBuild)
        XCTAssertEqual(explanation.settingTargets, [target])
        XCTAssertEqual(explanation.rulesetVersion, "2.3.4-draft.1")
        XCTAssertEqual(set.actionable.map(\.position), [1])
    }

    func testStaleOrOtherBuildResultsWithholdEveryLink() throws {
        let report = try report("evidence/explanation/reported-action")
        let all: [(selectionID: String, label: String)] = [("sel_z_limit", "Context limit"), ("sel_a_model", "Model")]
        // A rapid edit moves the build to revision 8 before this revision-7 result arrives.
        let newer = FindingExplanationSet(report: report, settings: try context(report, revision: 8, settings: all))
        XCTAssertEqual(newer.availability, .withheld(reportBuildID: "build.explanation.fixture", reportRevision: 7,
                                                     currentBuildID: "build.explanation.fixture", currentRevision: 8))
        // An out-of-order older result is withheld the same way.
        let older = FindingExplanationSet(report: report, settings: try context(report, revision: 6, settings: all))
        let otherBuild = FindingExplanationSet(report: report,
            settings: try context(report, buildID: "build.explanation.other", settings: all))
        let missing = FindingExplanationSet(report: report, settings: nil)
        XCTAssertEqual(missing.availability, .notSupplied)
        for set in [newer, older, otherBuild, missing] {
            XCTAssertTrue(set.explanations.allSatisfy { $0.settingTargets.isEmpty })
            XCTAssertTrue(set.explanations.flatMap(\.participants).allSatisfy { $0.resolution == .unavailable })
            // Withholding links never hides the finding or its cause.
            XCTAssertEqual(set.actionable.count, 1)
            XCTAssertEqual(set.explanations.first?.cause, report.findings.first?.message)
        }
        if case .withheld = older.availability {} else { XCTFail("An older revision must withhold links") }
        if case .withheld = otherBuild.availability {} else { XCTFail("Another build must withhold links") }
    }

    func testEmptyParticipantsOfferNoDestination() throws {
        let report = try report("evidence/explanation/empty-action")
        let set = FindingExplanationSet(report: report,
            settings: try context(report, settings: [("sel_z_limit", "Context limit")]))
        XCTAssertEqual(set.availability, .current)
        XCTAssertEqual(set.explanations.first?.participants, [])
        XCTAssertEqual(set.explanations.first?.settingTargets, [])
    }

    func testSettingsContextRejectsAmbiguousInputAndMatchesExactBytes() throws {
        XCTAssertThrowsError(try FindingSettingsContext(buildID: " ", buildRevision: 1, settings: [])) {
            XCTAssertEqual($0 as? FindingSettingsContextError, .missingBuildIdentity)
        }
        XCTAssertThrowsError(try FindingSettingsContext(buildID: "build.a", buildRevision: 0, settings: [])) {
            XCTAssertEqual($0 as? FindingSettingsContextError, .invalidBuildRevision)
        }
        XCTAssertThrowsError(try FindingSettingsContext(buildID: "build.a", buildRevision: 1, settings: [("sel_a", "\n")])) {
            XCTAssertEqual($0 as? FindingSettingsContextError, .blankSetting)
        }
        XCTAssertThrowsError(try FindingSettingsContext(buildID: "build.a", buildRevision: 1,
                                                        settings: [("sel_a", "One"), ("sel_a", "Two")])) {
            XCTAssertEqual($0 as? FindingSettingsContextError, .duplicateSelection("sel_a"))
        }
        // Canonically equivalent spellings are distinct identifiers, never merged.
        let context = try FindingSettingsContext(buildID: "build.a", buildRevision: 1,
                                                 settings: [("caf\u{E9}", "Composed"), ("cafe\u{301}", "Decomposed")])
        XCTAssertEqual(context.setting(for: "cafe\u{301}")?.label, "Decomposed")
        XCTAssertEqual(context.setting(for: "caf\u{E9}")?.label, "Composed")
        XCTAssertNil(context.setting(for: "cafe"))
    }

    func testAccessibilitySummaryNamesAttentionOutcomeSeverityAndRule() throws {
        let report = try report("evidence/explanation/whitespace-action")
        let explanation = try XCTUnwrap(FindingExplanationSet(report: report, settings: nil).explanations.first)
        XCTAssertEqual(explanation.accessibilitySummary,
            "Finding 1: needs missing input. Reported outcome unknown, severity \(explanation.severity.rawValue). Rule \(explanation.ruleID).")
    }
}
