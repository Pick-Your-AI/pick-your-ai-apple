import Foundation

/// The exact catalog record a selection would pin, matching the frozen-v1
/// selection's `kind`, `catalog_item_id` and `catalog_item_version`.
public struct CatalogSelectionReference: Equatable, Sendable {
    public let kind: CatalogKind
    public let itemID: String
    public let itemVersion: String

    public init(kind: CatalogKind, itemID: String, itemVersion: String) throws {
        guard !itemID.isEmpty, !itemVersion.isEmpty else { throw TransferError.schemaViolation }
        self.kind = kind
        self.itemID = itemID
        self.itemVersion = itemVersion
    }

    init(_ item: CatalogItem) {
        kind = item.kind
        itemID = item.id
        itemVersion = item.version
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.kind == rhs.kind && lhs.itemID.utf8.elementsEqual(rhs.itemID.utf8)
            && lhs.itemVersion.utf8.elementsEqual(rhs.itemVersion.utf8)
    }
}

/// The two explicit actions the detail screen offers.
public enum CatalogDetailAction: Equatable, Sendable {
    case add
    case replace(existing: CatalogSelectionReference)
}

public enum CatalogDetailActionRefusal: Error, Equatable, Sendable {
    /// Retired items cannot be added or used as a replacement.
    case retired
    /// A replacement must keep the selection's kind.
    case kindMismatch(expected: CatalogKind, shown: CatalogKind)
    /// The shown record is already the selected record.
    case alreadySelected
    /// The person has not acknowledged every limitation the screen showed.
    case limitationsNotAcknowledged([CatalogEvidenceLimitation])
}

/// A prepared, not yet applied, change. The build editor that owns the draft
/// decides whether and how to apply it; this value mutates nothing.
public struct CatalogDetailSelectionIntent: Equatable, Sendable {
    public let action: CatalogDetailAction
    public let candidate: CatalogSelectionReference
    public let acknowledgedLimitations: [CatalogEvidenceLimitation]
}

public enum CatalogDetailSelectionPolicy {
    /// Prepares an add or replace for the exact record shown in `report`.
    /// Every item-wide limitation must be acknowledged, so the person cannot
    /// pick a component without having been shown its evidence gaps.
    public static func prepare(_ action: CatalogDetailAction, report: CatalogDetailEvidenceReport,
                               acknowledging acknowledged: [CatalogEvidenceLimitation])
        -> Result<CatalogDetailSelectionIntent, CatalogDetailActionRefusal> {
        let item = report.details.item
        let candidate = CatalogSelectionReference(item)
        guard item.status != "retired" else { return .failure(.retired) }
        if case .replace(let existing) = action {
            guard existing.kind == item.kind else {
                return .failure(.kindMismatch(expected: existing.kind, shown: item.kind))
            }
            guard existing != candidate else { return .failure(.alreadySelected) }
        }
        // The always-present field-specificity note is informational, not a choice.
        let required = report.limitations.filter { $0 != .sourceNotFieldSpecific }
        let missing = required.filter { !acknowledged.contains($0) }
        guard missing.isEmpty else { return .failure(.limitationsNotAcknowledged(missing)) }
        return .success(CatalogDetailSelectionIntent(action: action, candidate: candidate,
                                                     acknowledgedLimitations: required))
    }
}
