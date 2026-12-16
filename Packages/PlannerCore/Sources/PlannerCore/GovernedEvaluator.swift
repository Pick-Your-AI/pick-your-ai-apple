import Foundation

// Apple adapter boundary for the canonical governed evaluator (#70).
//
// The Apple client never evaluates compatibility on the device. The canonical
// evaluator runs behind the shared-service boundary selected by #23; a transport
// sends the selected governed input identity and returns the evaluator's raw
// frozen-v1 report bytes. This adapter admits those bytes through
// EvaluationReport.decode and the AnalysisStore generation/identity gate, then
// projects an explicit Apple verdict. Nothing here recomputes a rule, changes a
// reported outcome or severity, or substitutes a local verdict when the evaluator
// cannot be reached.

/// Sends one governed evaluation request to the canonical evaluator and returns
/// the unmodified response body. Implementations own the network, authority and
/// retry policy; they must not synthesize or edit report bytes.
public protocol GovernedEvaluationTransport: Sendable {
    func evaluationReport(for identity: AnalysisIdentity) async throws -> Data
}

/// Transport failures the adapter keeps distinct. Any other thrown error is
/// reported as `GovernedUnavailableReason.transportFailed`.
public enum GovernedEvaluationTransportError: Error, Equatable, Sendable {
    /// No connection. There is no on-device evaluator to fall back to.
    case offline
    /// The canonical evaluator answered that it cannot evaluate right now.
    case serviceUnavailable
}

/// Why no governed verdict is available for a request. Every case is explicit,
/// and none of them is ever presented as pass.
public enum GovernedUnavailableReason: String, CaseIterable, Equatable, Sendable {
    case offline = "offline"
    case serviceUnavailable = "service_unavailable"
    case transportFailed = "transport_failed"
    /// The response failed the frozen-v1 report boundary.
    case rejectedReport = "rejected_report"
    /// The response is a valid report for different governed inputs.
    case identityMismatch = "identity_mismatch"
    /// A newer request for the same store (for example a rapid edit) replaced
    /// this one before its response arrived.
    case superseded = "superseded"
    case cancelled = "cancelled"
}

/// Why an admitted report is shown without its reported result as the verdict.
public enum GovernedHoldReason: String, Equatable, Sendable {
    /// The report's summary counts differ from the outcomes of its own findings.
    /// The report is preserved unchanged; the client does not pick which part is
    /// right and does not present it as pass.
    case summaryDisagreesWithFindings = "summary_disagrees_with_findings"
}

/// Counts of the reported findings by outcome and severity, exactly as reported.
public struct GovernedFindingTally: Equatable, Sendable {
    public let counts: [EvaluationOutcome: [EvaluationSeverity: Int]]

    public init(_ findings: [EvaluationFinding]) {
        var counts: [EvaluationOutcome: [EvaluationSeverity: Int]] = [:]
        for finding in findings {
            counts[finding.outcome, default: [:]][finding.severity, default: 0] += 1
        }
        self.counts = counts
    }

    public func count(_ outcome: EvaluationOutcome, _ severity: EvaluationSeverity) -> Int {
        counts[outcome]?[severity] ?? 0
    }

    public func count(_ outcome: EvaluationOutcome) -> Int {
        counts[outcome]?.values.reduce(0, +) ?? 0
    }

    /// True when every summary field equals the number of findings with that outcome.
    public func agrees(with summary: EvaluationSummary) -> Bool {
        summary.passed == count(.pass)
            && summary.failed == count(.fail)
            && summary.unknown == count(.unknown)
            && summary.skipped == count(.skipped)
    }
}

/// The Apple-facing verdict for one governed evaluation request.
///
/// Compatibility result and deployment readiness stay separate: a `.valid`
/// result with `.needsReview` readiness is a pass on compatibility only.
public enum GovernedVerdict: Equatable, Sendable {
    /// The canonical evaluator's own result for the requested inputs.
    case reported(result: EvaluationResult, readiness: EvaluationReadiness)
    /// An admitted report whose result is not shown as the verdict.
    case held(GovernedHoldReason, reportedResult: EvaluationResult, readiness: EvaluationReadiness)
    /// No governed report for the requested inputs.
    case unavailable(GovernedUnavailableReason)

    /// Projects an admitted report. The report itself is never changed.
    public init(report: EvaluationReport) {
        if GovernedFindingTally(report.findings).agrees(with: report.summary) {
            self = .reported(result: report.result, readiness: report.deploymentReadiness)
        } else {
            self = .held(
                .summaryDisagreesWithFindings,
                reportedResult: report.result,
                readiness: report.deploymentReadiness
            )
        }
    }

    /// The only state that may be labelled pass: the canonical evaluator reported
    /// `valid` and its summary agrees with its findings.
    public var isPass: Bool {
        if case .reported(result: .valid, readiness: _) = self { return true }
        return false
    }
}

/// The outcome of one governed evaluation request.
public struct GovernedEvaluation: Equatable, Sendable {
    /// The governed inputs the request named, independent of any response.
    public let requested: AnalysisIdentity
    public let verdict: GovernedVerdict
    /// The admitted report, preserved byte-for-byte in meaning. Nil whenever the
    /// verdict is unavailable.
    public let report: EvaluationReport?

    /// The reported findings counted by outcome and severity, when admitted.
    public var tally: GovernedFindingTally? { report.map { GovernedFindingTally($0.findings) } }

    /// True only for an admitted report produced for exactly these inputs.
    /// A result is never current for a different build, revision or version pin.
    public func describes(_ identity: AnalysisIdentity) -> Bool {
        report != nil && requested == identity
    }

    static func unavailable(_ reason: GovernedUnavailableReason, for identity: AnalysisIdentity) -> Self {
        GovernedEvaluation(requested: identity, verdict: .unavailable(reason), report: nil)
    }
}

/// Runs governed evaluations through a transport and an `AnalysisStore`.
public struct GovernedEvaluator<Transport: GovernedEvaluationTransport>: Sendable {
    public let transport: Transport

    public init(transport: Transport) {
        self.transport = transport
    }

    /// Starts a fresh attempt for the selected governed inputs and completes it.
    /// Starting the attempt stops any earlier result being presented as current.
    public func evaluate(
        _ identity: AnalysisIdentity, in store: AnalysisStore<EvaluationReport>
    ) async -> GovernedEvaluation {
        let request = await store.begin(for: identity)
        return await complete(request, in: store)
    }

    /// Completes an attempt the caller already began. Only the store's existing
    /// generation and identity gate can make a report current; a request that is
    /// no longer active is reported as superseded and changes nothing.
    public func complete(
        _ request: AnalysisRequest, in store: AnalysisStore<EvaluationReport>
    ) async -> GovernedEvaluation {
        let data: Data
        do {
            try Task.checkCancellation()
            data = try await transport.evaluationReport(for: request.identity)
            try Task.checkCancellation()
        } catch is CancellationError {
            return await finish(request, in: store, .cancelled)
        } catch let error as GovernedEvaluationTransportError {
            switch error {
            case .offline: return await finish(request, in: store, .offline)
            case .serviceUnavailable: return await finish(request, in: store, .serviceUnavailable)
            }
        } catch {
            return await finish(request, in: store, .transportFailed)
        }

        let report: EvaluationReport
        do {
            report = try EvaluationReport.decode(data)
        } catch {
            return await finish(request, in: store, .rejectedReport)
        }
        guard report.analysisIdentity == request.identity else {
            return await finish(request, in: store, .identityMismatch)
        }
        guard await store.receive(report, for: request) else {
            return .unavailable(.superseded, for: request.identity)
        }
        return GovernedEvaluation(
            requested: request.identity, verdict: GovernedVerdict(report: report), report: report
        )
    }

    /// Ends an active attempt as cancelled or failed. When the attempt is no longer
    /// active, a newer request owns the store and this one is superseded.
    private func finish(
        _ request: AnalysisRequest,
        in store: AnalysisStore<EvaluationReport>,
        _ reason: GovernedUnavailableReason
    ) async -> GovernedEvaluation {
        let ended: Bool
        if reason == .cancelled {
            ended = await store.cancel(request)
        } else {
            ended = await store.fail(request)
        }
        return .unavailable(ended ? reason : .superseded, for: request.identity)
    }
}
