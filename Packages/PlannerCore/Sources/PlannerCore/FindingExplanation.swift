import Foundation

/// The settings a caller currently shows for exactly one build revision.
/// Only a selection ID supplied here can become a navigation target; the
/// report's own participant IDs never create a setting or a destination.
public struct FindingSettingsContext: Equatable, Sendable {
    public struct Setting: Equatable, Sendable {
        public let selectionID: String
        public let label: String

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.selectionID.utf8.elementsEqual(rhs.selectionID.utf8) && lhs.label.utf8.elementsEqual(rhs.label.utf8)
        }
    }

    public let buildID: String
    public let buildRevision: Int
    /// Settings in the caller's display order. Selection IDs are unique.
    public let settings: [Setting]

    public init(buildID: String, buildRevision: Int, settings: [(selectionID: String, label: String)]) throws {
        guard !findingBlank(buildID) else { throw FindingSettingsContextError.missingBuildIdentity }
        guard buildRevision >= 1 else { throw FindingSettingsContextError.invalidBuildRevision }
        var accepted: [Setting] = []
        for setting in settings {
            guard !findingBlank(setting.selectionID), !findingBlank(setting.label) else {
                throw FindingSettingsContextError.blankSetting
            }
            guard !accepted.contains(where: { $0.selectionID.utf8.elementsEqual(setting.selectionID.utf8) }) else {
                throw FindingSettingsContextError.duplicateSelection(setting.selectionID)
            }
            accepted.append(Setting(selectionID: setting.selectionID, label: setting.label))
        }
        self.buildID = buildID
        self.buildRevision = buildRevision
        self.settings = accepted
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.buildID.utf8.elementsEqual(rhs.buildID.utf8) && lhs.buildRevision == rhs.buildRevision && lhs.settings == rhs.settings
    }

    /// Byte-exact lookup; canonically equivalent spellings are different IDs.
    func setting(for selectionID: String) -> Setting? {
        settings.first { $0.selectionID.utf8.elementsEqual(selectionID.utf8) }
    }
}

public enum FindingSettingsContextError: Error, Equatable, Sendable {
    case missingBuildIdentity
    case invalidBuildRevision
    case blankSetting
    case duplicateSelection(String)
}

/// Where a participant link leads. It names the exact build revision so a
/// receiver can refuse to open a setting from a different revision.
public struct FindingSettingTarget: Hashable, Sendable {
    public let buildID: String
    public let buildRevision: Int
    public let selectionID: String
    public let settingLabel: String
}

/// Whether participant links can be offered for this report at all.
public enum FindingSettingsAvailability: Equatable, Sendable {
    /// The caller supplied no current settings; no link is offered.
    case notSupplied
    /// The report was produced for the exact build revision being shown.
    case current
    /// The report belongs to another build or revision. Links are withheld so a
    /// stale or out-of-order result never opens a setting it did not evaluate.
    case withheld(reportBuildID: String, reportRevision: Int, currentBuildID: String, currentRevision: Int)
}

public enum FindingParticipantResolution: Equatable, Sendable {
    /// The selection is a setting of the exact current build revision.
    case setting(FindingSettingTarget)
    /// The report is current, but this selection is not one of its settings.
    case notInCurrentBuild
    /// No link is offered because of the report-level availability.
    case unavailable
}

public struct FindingParticipant: Equatable, Sendable {
    /// One-based position in the reported order.
    public let position: Int
    public let selectionID: String
    public let resolution: FindingParticipantResolution
}

/// What the reported outcome asks of the user. This is kept apart from the
/// reported severity and from missing evidence; none of them is recomputed.
public enum FindingAttention: Equatable, Sendable {
    /// Reported fail: a corrective step is needed.
    case correctionNeeded
    /// Reported unknown: input or evidence is missing before a result exists.
    case inputNeeded
    /// Reported pass: nothing is asked of the user.
    case nothingToCorrect
    /// Reported skipped: the rule was not evaluated; no result is established.
    case notEvaluated

    public init(_ outcome: EvaluationOutcome) {
        switch outcome {
        case .fail: self = .correctionNeeded
        case .unknown: self = .inputNeeded
        case .pass: self = .nothingToCorrect
        case .skipped: self = .notEvaluated
        }
    }

    public var isActionable: Bool { self == .correctionNeeded || self == .inputNeeded }
}

public enum FindingNextStep: Equatable, Sendable {
    /// The producer's nonblank remediation, kept verbatim and never interpreted.
    case reported(String)
    /// No usable remediation was supplied. No fix is inferred.
    case notDescribed

    public init(_ remediation: String?) {
        if let remediation, !findingBlank(remediation) { self = .reported(remediation) } else { self = .notDescribed }
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case let (.reported(left), .reported(right)): return left.utf8.elementsEqual(right.utf8)
        case (.notDescribed, .notDescribed): return true
        default: return false
        }
    }
}

/// A read-only explanation of one reported finding: its cause (the reported
/// message), its next step, its missing evidence and which current settings it
/// names. Nothing here approves the ruleset, the remediation or a change.
public struct FindingExplanation: Equatable, Sendable {
    /// One-based position in the reported order.
    public let position: Int
    public let ruleID: String
    public let code: String
    public let cause: String
    public let outcome: EvaluationOutcome
    public let severity: EvaluationSeverity
    public let attention: FindingAttention
    public let rulesetID: String
    public let rulesetVersion: String
    public let nextStep: FindingNextStep
    public let evidence: EvidenceCollectionPresence
    /// Reported evidence source versions in evidence order; nil where omitted.
    public let evidenceSourceVersions: [String?]
    public let participants: [FindingParticipant]

    /// Settings this finding can open, in reported participant order.
    public var settingTargets: [FindingSettingTarget] {
        participants.compactMap {
            if case .setting(let target) = $0.resolution { return target }
            return nil
        }
    }

    /// A short VoiceOver label that keeps outcome, severity and rule apart.
    public var accessibilitySummary: String {
        "Finding \(position): \(attention.summary). Reported outcome \(outcome.rawValue), severity \(severity.rawValue). Rule \(ruleID)."
    }
}

extension FindingAttention {
    var summary: String {
        switch self {
        case .correctionNeeded: return "needs a corrective step"
        case .inputNeeded: return "needs missing input"
        case .nothingToCorrect: return "nothing to correct"
        case .notEvaluated: return "not evaluated"
        }
    }
}

/// Explanations for every finding of one validated report.
public struct FindingExplanationSet: Equatable, Sendable {
    public let availability: FindingSettingsAvailability
    public let explanations: [FindingExplanation]

    /// Reported fail and unknown findings, in reported order.
    public var actionable: [FindingExplanation] { explanations.filter { $0.attention.isActionable } }

    public init(report: EvaluationReport, settings: FindingSettingsContext?) {
        let availability: FindingSettingsAvailability
        if let settings {
            if settings.buildID.utf8.elementsEqual(report.buildID.utf8), settings.buildRevision == report.buildRevision {
                availability = .current
            } else {
                availability = .withheld(reportBuildID: report.buildID, reportRevision: report.buildRevision,
                                         currentBuildID: settings.buildID, currentRevision: settings.buildRevision)
            }
        } else {
            availability = .notSupplied
        }
        self.availability = availability
        explanations = report.findings.enumerated().map { index, finding in
            FindingExplanation(
                position: index + 1,
                ruleID: finding.ruleID,
                code: finding.code,
                cause: finding.message,
                outcome: finding.outcome,
                severity: finding.severity,
                attention: FindingAttention(finding.outcome),
                rulesetID: report.rulesetID,
                rulesetVersion: report.rulesetVersion,
                nextStep: FindingNextStep(finding.remediation),
                evidence: finding.evidencePresence,
                evidenceSourceVersions: finding.evidence?.map(\.sourceVersion) ?? [],
                participants: finding.selectionIDs.enumerated().map { offset, selectionID in
                    FindingParticipant(position: offset + 1, selectionID: selectionID,
                                       resolution: Self.resolve(selectionID, availability: availability, settings: settings))
                })
        }
    }

    private static func resolve(_ selectionID: String, availability: FindingSettingsAvailability,
                                settings: FindingSettingsContext?) -> FindingParticipantResolution {
        guard availability == .current, let settings else { return .unavailable }
        guard let setting = settings.setting(for: selectionID) else { return .notInCurrentBuild }
        return .setting(FindingSettingTarget(buildID: settings.buildID, buildRevision: settings.buildRevision,
                                             selectionID: setting.selectionID, settingLabel: setting.label))
    }
}

private func findingBlank(_ value: String) -> Bool {
    value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
}
