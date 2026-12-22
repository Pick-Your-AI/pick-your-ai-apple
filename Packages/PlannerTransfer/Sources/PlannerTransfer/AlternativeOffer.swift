import Foundation
import PlannerCore

/// Local offer errors contain no supplied build, catalog or private text.
public enum AlternativeOfferError: Error, Equatable, Sendable {
    case mixedBasis, duplicateCandidate
}

extension SelectionAlternative {
    /// Lists the catalog items that may be compared against one saved slot.
    ///
    /// This applies the same slot admission as `prepare`: the Build's catalog lock
    /// must match, selection and catalog identities must be unambiguous, and the
    /// slot must be an enabled, non-workload selection whose current item exists.
    /// Offered items share the current item's kind, differ in exact UTF-8
    /// id/version, and are not `retired`. `preview` and `deprecated` items stay
    /// listed; their status is a stated tradeoff, not a hidden filter.
    ///
    /// The order is the candidates' exact id/version bytes. It is not a ranking,
    /// recommendation, quality or price order. Listing has no writer.
    public static func candidates(build: BuildSnapshot, catalog: CatalogSnapshot,
                                  selectionID: String) throws -> [CatalogItem] {
        guard build.locks.object?["catalog_snapshot_id"] == .string(catalog.id) else {
            throw SelectionAlternativeError.catalogMismatch
        }
        let selections = build.value.object!["selections"]!.array!
        var selectionIDs = Set<String>()
        for selection in selections {
            guard selectionIDs.insert(selection.object!["id"]!.string!).inserted else {
                throw SelectionAlternativeError.ambiguousSelectionIdentity
            }
        }
        guard let selected = selections.first(where: { $0.object!["id"] == .string(selectionID) })?.object else {
            throw SelectionAlternativeError.missingSelection
        }
        guard selected["enabled"] == .bool(true) else {
            throw SelectionAlternativeError.disabledSelection
        }
        guard selected["kind"] != .string("workload"), selected["kind"] != .string("deployment_mode") else {
            throw SelectionAlternativeError.differentWorkloadBasis
        }
        var itemKeys = Set<OfferKey>()
        for item in catalog.items {
            guard itemKeys.insert(OfferKey(item.id, item.version)).inserted else {
                throw SelectionAlternativeError.ambiguousCatalogIdentity
            }
        }
        let currentKey = OfferKey(selected["catalog_item_id"]!.string!, selected["catalog_item_version"]!.string!)
        guard let current = catalog.items.first(where: { OfferKey($0.id, $0.version) == currentKey }) else {
            throw SelectionAlternativeError.missingCatalogItem
        }
        guard selected["kind"] == .string(current.kind.rawValue) else {
            throw SelectionAlternativeError.differentKind
        }
        return catalog.items
            .filter { $0.kind == current.kind && OfferKey($0.id, $0.version) != currentKey && $0.status != "retired" }
            .sorted { OfferKey($0.id, $0.version) < OfferKey($1.id, $1.version) }
    }
}

/// Exact UTF-8 catalog identity; canonically equivalent text is a different item.
struct OfferKey: Hashable, Comparable {
    let id: [UInt8]
    let version: [UInt8]
    init(_ id: String, _ version: String) {
        self.id = Array(id.utf8); self.version = Array(version.utf8)
    }
    static func < (a: Self, b: Self) -> Bool {
        if a.id != b.id { return a.id.lexicographicallyPrecedes(b.id) }
        return a.version.lexicographicallyPrecedes(b.version)
    }
}

/// A relation between the two supplied evidence display grades. It describes the
/// retained component evidence, never model quality or complete evidence coverage.
public enum AlternativeEvidenceRelation: String, Sendable {
    /// The candidate's grade is in a more-checked tier than the saved item's.
    case stronger
    /// The candidate's grade is in a less-checked tier than the saved item's.
    case weaker
    case sameGrade
    /// Missing or unavailable evidence, or two different unchecked grades
    /// (user supplied, estimated, unverified) that have no stated order.
    case notComparable
}

/// One rule-based tradeoff statement. Each case is derived from the supplied
/// records only; none is a recommendation, quality claim or causal attribution.
public enum AlternativeTradeoffFact: Equatable, Sendable {
    case reportedCost(AlternativeReportedCostRelation)
    case evidence(AlternativeEvidenceRelation)
    /// Failures in the candidate's report that the saved report did not show as
    /// failures (pass, unknown, skipped or absent), without blaming the candidate.
    case reportedNewFailures(Int)
    /// Saved-side failures the candidate's report explicitly passes.
    case reportedResolvedFailures(Int)
    case persistingFailures(Int)
    /// Findings reported on only one side, or changed in text or outcome.
    case otherFindingDifferences(Int)
    /// One or both reports are missing, so no finding counts are stated.
    case findingsNotComparable
    /// The candidate's retained catalog status when it is not `active`.
    case candidateStatus(String)
    /// Unavailable or inconsistent inputs, kept from the comparison.
    case gaps([AlternativeComparisonGap])
}

/// Stated tradeoffs of one alternative against the saved selection. Derived
/// entirely from an admitted `AlternativeComparison`; it holds no writer.
public struct AlternativeTradeoffs: Equatable, Sendable {
    public let reportedCost: AlternativeReportedCostRelation
    public let evidence: AlternativeEvidenceRelation
    public let savedEvidenceGrade: EvidenceDisplayGrade?
    public let candidateEvidenceGrade: EvidenceDisplayGrade?
    /// `nil` when either report is unavailable: missing results are never counted as passes.
    public let reportedNewFailures: Int?
    public let reportedResolvedFailures: Int?
    public let persistingFailures: Int?
    public let otherFindingDifferences: Int?
    public let candidateStatus: String
    public let gaps: [AlternativeComparisonGap]

    public init(_ comparison: AlternativeComparison) {
        reportedCost = comparison.reportedCostRelation
        savedEvidenceGrade = comparison.baselineEvidence?.displayGrade
        candidateEvidenceGrade = comparison.candidateEvidence?.displayGrade
        evidence = Self.relation(saved: savedEvidenceGrade, candidate: candidateEvidenceGrade)
        candidateStatus = comparison.alternative.candidateItem.status
        gaps = comparison.gaps
        if comparison.baselineReport == nil || comparison.candidateReport == nil {
            reportedNewFailures = nil; reportedResolvedFailures = nil
            persistingFailures = nil; otherFindingDifferences = nil
        } else {
            let changes = comparison.findingChanges
            reportedNewFailures = changes.filter(Self.isReportedNewFailure).count
            reportedResolvedFailures = changes.filter { $0.transition == .reportedResolved }.count
            persistingFailures = changes.filter { $0.transition == .persistingFailure }.count
            otherFindingDifferences = changes.filter {
                guard !Self.isReportedNewFailure($0) else { return false }
                switch $0.transition {
                case .changed, .notReportedAfter, .notReportedBefore: return true
                default: return false
                }
            }.count
        }
    }

    /// A failure in the candidate's report that the saved report did not show as a
    /// failure: pass to fail, absent to fail, and unknown or skipped to fail alike.
    /// The comparison's transition labels are unchanged; only this count joins them.
    static func isReportedNewFailure(_ change: AlternativeFindingChange) -> Bool {
        guard change.after?.outcome == .fail else { return false }
        switch change.transition {
        case .reportedNewFailure, .notReportedBefore: return true
        case .changed: return change.before?.outcome != .fail
        default: return false
        }
    }

    /// Lower reported total with a less-checked evidence tier. Both facts stay
    /// visible: this never describes the candidate as better or as a saving.
    public var isLowerReportedCostWithWeakerEvidence: Bool {
        reportedCost == .lower && evidence == .weaker
    }

    /// Deterministic, rule-based statements in a fixed order for display.
    public var facts: [AlternativeTradeoffFact] {
        var result: [AlternativeTradeoffFact] = [.reportedCost(reportedCost), .evidence(evidence)]
        if let reportedNewFailures, let reportedResolvedFailures, let persistingFailures, let otherFindingDifferences {
            result += [.reportedNewFailures(reportedNewFailures), .reportedResolvedFailures(reportedResolvedFailures),
                       .persistingFailures(persistingFailures), .otherFindingDifferences(otherFindingDifferences)]
        } else {
            result.append(.findingsNotComparable)
        }
        // Every non-active status is stated, including `retired`, which `candidates`
        // leaves out but a caller can still prepare and compare directly.
        if candidateStatus != "active" { result.append(.candidateStatus(candidateStatus)) }
        if !gaps.isEmpty { result.append(.gaps(gaps)) }
        return result
    }

    static func relation(saved: EvidenceDisplayGrade?, candidate: EvidenceDisplayGrade?) -> AlternativeEvidenceRelation {
        guard let saved, let candidate else { return .notComparable }
        if saved == candidate { return saved == .unavailable ? .notComparable : .sameGrade }
        guard let savedTier = tier(saved), let candidateTier = tier(candidate), savedTier != candidateTier else {
            return .notComparable
        }
        return candidateTier < savedTier ? .weaker : .stronger
    }

    /// Checking tiers follow the existing display mapping: accepted independent
    /// support, then an inspected source, then every unchecked status alike.
    private static func tier(_ grade: EvidenceDisplayGrade) -> Int? {
        switch grade {
        case .independentlyVerified: return 3
        case .sourceChecked: return 2
        case .userSupplied, .estimated, .unverified: return 1
        case .unavailable: return nil
        }
    }
}

/// One offered alternative: its retained comparison and stated tradeoffs.
public struct AlternativeOption: Sendable {
    public let comparison: AlternativeComparison
    public let tradeoffs: AlternativeTradeoffs
    public var candidate: CatalogItem { comparison.alternative.candidateItem }
}

/// Alternatives for one saved slot, shown side by side before any replacement.
///
/// Building an offer reads only already-admitted comparisons. The saved Build is
/// kept as supplied; no option is selected, ranked or saved. Replacing the slot
/// still requires `AlternativeReplacementSession.confirm` for one presented
/// option, followed by the caller's own expected-revision write.
public struct AlternativeOffer: Sendable {
    public let saved: BuildSnapshot
    public let catalog: CatalogSnapshot
    public let selectionID: String
    /// Ordered by candidate id/version bytes, never by cost, evidence or quality.
    public let options: [AlternativeOption]

    public init(saved: BuildSnapshot, catalog: CatalogSnapshot, selectionID: String,
                comparisons: [AlternativeComparison]) throws {
        var keys = Set<OfferKey>()
        for comparison in comparisons {
            let alternative = comparison.alternative
            guard alternative.original.value == saved.value, alternative.catalog.value == catalog.value,
                  alternative.selectionID.utf8.elementsEqual(selectionID.utf8) else {
                throw AlternativeOfferError.mixedBasis
            }
            guard keys.insert(OfferKey(alternative.candidateItem.id, alternative.candidateItem.version)).inserted else {
                throw AlternativeOfferError.duplicateCandidate
            }
        }
        self.saved = saved; self.catalog = catalog; self.selectionID = selectionID
        options = comparisons
            .map { AlternativeOption(comparison: $0, tradeoffs: AlternativeTradeoffs($0)) }
            .sorted { OfferKey($0.candidate.id, $0.candidate.version) < OfferKey($1.candidate.id, $1.candidate.version) }
    }

    /// Options whose admitted reported total is lower. Each keeps its evidence,
    /// finding and gap tradeoffs; a lower reported total is not a verified saving.
    public var lowerReportedCostOptions: [AlternativeOption] {
        options.filter { $0.tradeoffs.reportedCost == .lower }
    }
}
