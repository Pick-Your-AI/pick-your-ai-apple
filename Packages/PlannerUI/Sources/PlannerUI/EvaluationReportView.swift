import Foundation
import PlannerCore
import SwiftUI

/// Displays an already validated report without evaluating or approving its claims.
/// Callers remain responsible for selecting the report for the exact current build.
public struct EvaluationReportView: View {
    private let report: EvaluationReport
    private let explanations: FindingExplanationSet
    private let openSetting: (@MainActor (FindingSettingTarget) -> Void)?

    public init(report: EvaluationReport) { self.init(report: report, settings: nil, openSetting: nil) }

    /// Offer participant links only for settings of the report's exact build
    /// revision. `openSetting` moves to a setting; it must not change it.
    public init(report: EvaluationReport, settings: FindingSettingsContext?,
                openSetting: (@MainActor (FindingSettingTarget) -> Void)?) {
        self.report = report
        explanations = FindingExplanationSet(report: report, settings: settings)
        self.openSetting = openSetting
    }

    public var body: some View {
        ScrollView {
            // A plain stack lays out every finding, so VoiceOver, the findings
            // rotor and UI automation reach each one at any width. A lazy stack
            // left the first finding unreachable at a 375-point iPhone width.
            VStack(alignment: .leading, spacing: 20) {
                Text("Evaluation report").font(.title2).accessibilityAddTraits(.isHeader)
                Text(verbatim: "Reported compatibility: \(report.result.rawValue)")
                Text(verbatim: "Reported readiness: \(report.deploymentReadiness.rawValue)")
                Text("Missing or unknown observations do not establish compatibility.")
                    .foregroundStyle(.secondary)
                Text(verbatim: "Build: \(report.buildID), revision \(report.buildRevision)")
                Text(verbatim: "Catalog snapshot: \(report.catalogSnapshotID)")
                Text(verbatim: "Reported ruleset: \(report.rulesetID)")
                Text(verbatim: "Reported ruleset version: \(report.rulesetVersion)")
                Text(verbatim: "Evaluated at: \(report.evaluatedAt)")
                Text(verbatim: "Reported counts — pass: \(report.summary.passed), fail: \(report.summary.failed), unknown: \(report.summary.unknown), skipped: \(report.summary.skipped)")
                if report.findings.isEmpty {
                    Text("No findings were supplied. This does not establish a pass.")
                } else {
                    Text(verbatim: "Findings that need a corrective step or missing input: \(explanations.actionable.count) of \(report.findings.count)")
                        .accessibilityIdentifier("evaluation-actionable-count")
                }
                FindingSettingsAvailabilityView(availability: explanations.availability)
                ForEach(report.findings.indices, id: \.self) { index in
                    EvaluationFindingView(finding: report.findings[index], explanation: explanations.explanations[index],
                                          index: index, openSetting: openSetting)
                        .accessibilityIdentifier("evaluation-finding-\(index)")
                        // Rotor entries find the finding by this scroll identity.
                        .id(index)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .accessibilityIdentifier("evaluation-report")
        // VoiceOver users can move straight between findings that ask for action.
        .accessibilityRotor("Findings needing attention") {
            ForEach(explanations.actionable, id: \.position) { explanation in
                AccessibilityRotorEntry(Text(verbatim: explanation.accessibilitySummary),
                                        id: explanation.position - 1)
            }
        }
    }
}

private struct FindingSettingsAvailabilityView: View {
    let availability: FindingSettingsAvailability

    var body: some View {
        Group {
            switch availability {
            case .notSupplied:
                Text("Setting links are unavailable because no current build settings were supplied.")
            case .current:
                Text("Setting links open the current build's settings. Opening a setting does not change it.")
            case let .withheld(reportBuildID, reportRevision, currentBuildID, currentRevision):
                Text(verbatim: "Setting links are withheld: this report is for build \(reportBuildID) revision \(reportRevision), but the current build is \(currentBuildID) revision \(currentRevision). Run a new check before changing a setting.")
            }
        }
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("evaluation-setting-links")
    }
}

struct EvaluationFindingView: View {
    let finding: EvaluationFinding
    let explanation: FindingExplanation
    let index: Int
    let openSetting: (@MainActor (FindingSettingTarget) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: finding.ruleID).font(.headline).accessibilityAddTraits(.isHeader)
            Text(verbatim: "Reported rule outcome: \(finding.outcome.rawValue)")
            Text(verbatim: "Severity: \(finding.severity.rawValue)")
            FindingAttentionView(attention: explanation.attention)
            Text(verbatim: "Code: \(finding.code)")
            Text(verbatim: finding.message)
            if finding.selectionIDs.isEmpty {
                Text("Reported participant selections: none supplied.")
            } else {
                ForEach(explanation.participants, id: \.position) { participant in
                    Text(verbatim: "Reported participant selection \(participant.position): \(participant.selectionID)")
                    FindingParticipantLinkView(participant: participant, findingIndex: index, openSetting: openSetting)
                }
            }
            if let remediation = finding.remediation,
               !remediation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(verbatim: "Reported remediation: \(remediation)")
            } else {
                Text("No corrective action is described in this finding. Review its evidence before changing a setting.")
            }
            switch finding.evidencePresence {
            case .absent:
                Text("Evidence was not provided. Support is unknown.")
            case .empty:
                Text("The evidence list is empty. Support is unknown.")
            case .supplied:
                Text("Reported evidence values; presence alone is not verification.")
            }
            if let evidence = finding.evidence {
                ForEach(evidence.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: "Evidence path: \(quoted(evidence[index].path))")
                        EvidenceValueView(label: "Observed", value: evidence[index].observed)
                        EvidenceValueView(label: "Expected", value: evidence[index].expected)
                        if let source = evidence[index].sourceVersion {
                            Text(verbatim: "Source version: \(quoted(source))")
                        } else {
                            Text("Source version: not provided")
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("evidence-entry-\(index)")
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
    }
}

private struct FindingAttentionView: View {
    let attention: FindingAttention

    var body: some View {
        switch attention {
        case .correctionNeeded:
            Text("Needs attention: a corrective step is needed before relying on this build.")
        case .inputNeeded:
            Text("Needs attention: missing input or evidence must be supplied before a result exists.")
        case .nothingToCorrect:
            Text("No corrective step is asked by this reported outcome.")
        case .notEvaluated:
            Text("This rule was not evaluated. No result is established.")
        }
    }
}

private struct FindingParticipantLinkView: View {
    let participant: FindingParticipant
    let findingIndex: Int
    let openSetting: (@MainActor (FindingSettingTarget) -> Void)?

    var body: some View {
        switch participant.resolution {
        case .setting(let target):
            if let openSetting {
                Button {
                    openSetting(target)
                } label: {
                    Text(verbatim: "Open setting: \(target.settingLabel)")
                }
                .accessibilityHint(Text(verbatim: "Moves to the \(target.settingLabel) setting of build revision \(target.buildRevision). Nothing is changed."))
                .accessibilityIdentifier("finding-\(findingIndex)-participant-\(participant.position)-open")
            } else {
                Text(verbatim: "Reported participant selection \(participant.position) is the current setting \(target.settingLabel).")
            }
        case .notInCurrentBuild:
            Text(verbatim: "Reported participant selection \(participant.position) is not a setting in the current build. No setting link is offered.")
        case .unavailable:
            EmptyView()
        }
    }
}

private struct EvidenceValueView: View {
    let label: String
    let value: EvaluationJSONValue?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            switch EvidenceValuePresence(value) {
            case .absent:
                Text(verbatim: "\(label): not provided (unanswered)")
            case .explicitNull:
                Text(verbatim: "\(label): explicit null")
            case .literalUnknown:
                Text(verbatim: "\(label): literal string \"unknown\"")
            case .supplied:
                if let value {
                    Text(verbatim: "\(label): \(encoded(value))")
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private func encoded(_ value: EvaluationJSONValue) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    guard let bytes = try? encoder.encode(value), let text = String(data: bytes, encoding: .utf8) else {
        return "value could not be displayed; support is unknown"
    }
    return text
}

private func quoted(_ value: String) -> String { encoded(.string(value)) }
