import Foundation
import PlannerCore
import SwiftUI

/// Displays an already validated report without evaluating or approving its claims.
/// Callers remain responsible for selecting the report for the exact current build.
public struct EvaluationReportView: View {
    @ScaledMetric(relativeTo: .body) private var sectionSpacing: CGFloat = 20
    private let report: EvaluationReport

    public init(report: EvaluationReport) { self.report = report }

    public var body: some View {
        let compatibilityTone = PlannerStatusTone.forCompatibility(report.result)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: sectionSpacing) {
                Text("Evaluation report").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: compatibilityTone.symbolName)
                            .foregroundStyle(compatibilityTone.tintColor)
                            .accessibilityHidden(true)
                        Text(verbatim: "Reported compatibility: \(report.result.rawValue)")
                            .font(.headline)
                    }
                    Text(verbatim: "Reported readiness: \(report.deploymentReadiness.rawValue)")
                    Text("Missing or unknown observations do not establish compatibility.")
                        .foregroundStyle(.secondary)
                    Divider()
                    Text(verbatim: "Build: \(report.buildID), revision \(report.buildRevision)")
                        .monospacedDigit()
                    Text(verbatim: "Catalog snapshot: \(report.catalogSnapshotID)")
                    Text(verbatim: "Reported ruleset: \(report.rulesetID)")
                    Text(verbatim: "Reported ruleset version: \(report.rulesetVersion)")
                    Text(verbatim: "Evaluated at: \(report.evaluatedAt)")
                        .monospacedDigit()
                    Text(verbatim: "Reported counts — pass: \(report.summary.passed), fail: \(report.summary.failed), unknown: \(report.summary.unknown), skipped: \(report.summary.skipped)")
                        .monospacedDigit()
                }
                .plannerSurfaceCard(tone: compatibilityTone)
                if report.findings.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: PlannerStatusTone.unknown.symbolName)
                            .foregroundStyle(PlannerStatusTone.unknown.tintColor)
                            .accessibilityHidden(true)
                        Text("No findings were supplied. This does not establish a pass.")
                    }
                    .plannerSurfaceCard(tone: .unknown)
                }
                ForEach(report.findings.indices, id: \.self) { index in
                    EvaluationFindingView(finding: report.findings[index])
                        .accessibilityIdentifier("evaluation-finding-\(index)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .accessibilityIdentifier("evaluation-report")
    }
}

struct EvaluationFindingView: View {
    @ScaledMetric(relativeTo: .body) private var rowSpacing: CGFloat = 8
    let finding: EvaluationFinding

    var body: some View {
        let outcomeTone = PlannerStatusTone.forRuleOutcome(finding.outcome)
        let severityTone = PlannerStatusTone.forSeverity(finding.severity)
        VStack(alignment: .leading, spacing: rowSpacing) {
            Text(verbatim: finding.ruleID).font(.headline).accessibilityAddTraits(.isHeader)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: outcomeTone.symbolName)
                    .foregroundStyle(outcomeTone.tintColor)
                    .accessibilityHidden(true)
                Text(verbatim: "Reported rule outcome: \(finding.outcome.rawValue)")
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: severitySymbol(finding.severity))
                    .foregroundStyle(severityTone.tintColor)
                    .accessibilityHidden(true)
                Text(verbatim: "Severity: \(finding.severity.rawValue)")
            }
            Text(verbatim: "Code: \(finding.code)")
            Text(verbatim: finding.message)
            if finding.selectionIDs.isEmpty {
                Text("Reported participant selections: none supplied.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(finding.selectionIDs.indices, id: \.self) { index in
                    Text(verbatim: "Reported participant selection \(index + 1): \(finding.selectionIDs[index])")
                        .monospacedDigit()
                }
            }
            if let remediation = finding.remediation,
               !remediation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(verbatim: "Reported remediation: \(remediation)")
            } else {
                Text("No corrective action is described in this finding. Review its evidence before changing a setting.")
                    .foregroundStyle(.secondary)
            }
            switch finding.evidencePresence {
            case .absent:
                Text("Evidence was not provided. Support is unknown.")
                    .foregroundStyle(.secondary)
            case .empty:
                Text("The evidence list is empty. Support is unknown.")
                    .foregroundStyle(.secondary)
            case .supplied:
                Text("Reported evidence values; presence alone is not verification.")
                    .foregroundStyle(.secondary)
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
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(.quaternary.opacity(0.35))
                    )
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("evidence-entry-\(index)")
                }
            }
        }
        .plannerSurfaceCard(tone: outcomeTone)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
    }

    /// Uses a distinct badge-family icon set for severity so outcome and severity
    /// never share identical visual iconography on the same finding card.
    private func severitySymbol(_ severity: EvaluationSeverity) -> String {
        switch severity {
        case .error: "exclamationmark.octagon"
        case .warning: "exclamationmark.triangle"
        case .info: "info.circle"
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
