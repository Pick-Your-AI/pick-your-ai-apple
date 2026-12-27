import Foundation

/// A declared grade copied from one frozen-v1 provenance record. "Declared
/// verified" is what the record says about itself; this library never promotes
/// it to an inspected or independently verified grade.
public enum CatalogDeclaredEvidenceGrade: String, CaseIterable, Comparable, Sendable {
    case unverified
    case estimated
    case userSupplied = "user_supplied"
    case declaredVerified = "verified"

    /// Lower ranks are weaker. A claim backed by several records takes the
    /// weakest grade, so an added record can never raise the displayed grade.
    private var rank: Int {
        switch self {
        case .unverified: 0
        case .estimated: 1
        case .userSupplied: 2
        case .declaredVerified: 3
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }
}

/// Where a claim appears on the detail screen. Identity fields (id, name,
/// version) are the subject of the claims, not claims themselves.
public enum CatalogClaimSection: String, Equatable, Sendable {
    case specification, license, billing, lifecycle
}

/// Why a material claim has no usable declared value. A gap is shown as a gap;
/// it never receives a default, an inferred value or an evidence grade.
public enum CatalogEvidenceGap: Equatable, Sendable {
    case notDeclared
    case declaredUnknown
    case emptyText
    case emptyCollection
    case partlyUnknown
}

/// A limitation that applies to the evidence behind a claim. Limitations are
/// reported, never resolved: the newest record is not silently preferred.
public enum CatalogEvidenceLimitation: Equatable, Hashable, Sendable {
    /// Frozen-v1 provenance describes the whole item, not one field.
    case sourceNotFieldSpecific
    /// No provenance record carries a source address to inspect.
    case noSourceAddress
    /// The newest source check is older than the item's own last update.
    case evidencePredatesRecord(newestCheckedAt: String, updatedAt: String)
    /// The newest source check is older than the caller's stated maximum age.
    case evidenceOlderThanPolicy(newestCheckedAt: String, maximumAgeDays: Int)
    /// A recorded timestamp could not be compared, so freshness is unknown.
    case uncomparableTimestamp(String)
    /// Provenance records for the item declare different verification statuses.
    case conflictingDeclarations
    /// Another admitted record with the same id and version disagrees.
    case contradictoryRecord(otherUpdatedAt: String)
    /// The catalog lists the item as preview, deprecated or retired.
    case lifecycle(String)
}

public enum CatalogClaimEvidence: Equatable, Sendable {
    case gap(CatalogEvidenceGap)
    /// `sourceIndices` index `CatalogItemDetails.provenance`; never empty.
    case declared(grade: CatalogDeclaredEvidenceGrade, sourceIndices: [Int])
}

/// One material claim on the detail screen with its evidence or explicit gap.
public struct CatalogMaterialClaim: Equatable, Sendable {
    public let section: CatalogClaimSection
    public let name: String
    public let value: JSONValue?
    public let evidence: CatalogClaimEvidence
    public let limitations: [CatalogEvidenceLimitation]

    /// True for every claim this library constructs; exposed so a presenter
    /// and its tests can assert the #61 criterion directly.
    public var hasInspectableEvidenceOrExplicitGap: Bool {
        switch evidence {
        case .gap: true
        case .declared(_, let indices): !indices.isEmpty
        }
    }
}

/// An optional caller policy for flagging old evidence. The caller supplies the
/// reference instant, so results are reproducible and no clock is read here.
public struct CatalogEvidenceAgePolicy: Equatable, Sendable {
    public let asOf: Date
    public let maximumAgeDays: Int

    public init(asOf: Date, maximumAgeDays: Int) throws {
        guard maximumAgeDays > 0 else { throw TransferError.schemaViolation }
        self.asOf = asOf
        self.maximumAgeDays = maximumAgeDays
    }
}

/// Another version of the same catalog item, for the variants list.
public struct CatalogItemVariant: Equatable, Sendable {
    public let version: String
    public let status: String
    public let updatedAt: String
}

/// Binds every material claim on a component detail screen to its declared
/// evidence or an explicit gap, and reports stale, conflicting and
/// contradictory evidence. It reads only admitted items and changes nothing.
public struct CatalogDetailEvidenceReport: Equatable, Sendable {
    public let details: CatalogItemDetails
    public let claims: [CatalogMaterialClaim]
    /// Item-wide limitations, in a fixed order.
    public let limitations: [CatalogEvidenceLimitation]
    /// Other versions of the same item id and kind, newest record first.
    public let variants: [CatalogItemVariant]
    /// Field paths (for example `spec.vendor`) that a same-version record contradicts.
    public let contradictedFields: [String]

    /// - Parameters:
    ///   - related: other admitted items, such as the rest of a snapshot or an
    ///     earlier snapshot. Only items with the same id and kind are used.
    ///   - agePolicy: optional maximum evidence age; nil means age is not assessed.
    public init(details: CatalogItemDetails, related: [CatalogItem] = [],
                agePolicy: CatalogEvidenceAgePolicy? = nil) {
        self.details = details
        let item = details.item

        // Variants and contradictions use exact identity, never display names.
        let siblings = related.filter {
            $0.kind == item.kind && $0.id.utf8.elementsEqual(item.id.utf8) && $0 != item
        }
        var contradictions: [String] = []
        var contradictingUpdates: [String] = []
        var variants: [CatalogItemVariant] = []
        for sibling in siblings {
            if sibling.version.utf8.elementsEqual(item.version.utf8) {
                let fields = Self.differingFields(item, sibling)
                if !fields.isEmpty {
                    contradictions.append(contentsOf: fields)
                    contradictingUpdates.append(Self.updatedAt(sibling))
                }
            } else if !variants.contains(where: { $0.version.utf8.elementsEqual(sibling.version.utf8) }) {
                variants.append(CatalogItemVariant(version: sibling.version, status: sibling.status,
                                                   updatedAt: Self.updatedAt(sibling)))
            }
        }
        // Newest update first; equal or uncomparable dates fall back to exact version bytes.
        self.variants = variants.sorted { lhs, rhs in
            if let left = Self.parseTimestamp(lhs.updatedAt), let right = Self.parseTimestamp(rhs.updatedAt),
               left != right {
                return left > right
            }
            return Array(lhs.version.utf8).lexicographicallyPrecedes(rhs.version.utf8)
        }
        var uniqueFields: [String] = []
        for field in contradictions where !uniqueFields.contains(field) { uniqueFields.append(field) }
        contradictedFields = uniqueFields.sorted()

        // Item-wide limitations.
        var limitations: [CatalogEvidenceLimitation] = [.sourceNotFieldSpecific]
        if !details.provenance.contains(where: { $0.sourceURI != nil }) { limitations.append(.noSourceAddress) }
        let parsed = details.provenance.map { Self.parseTimestamp($0.checkedAt) }
        for (index, date) in parsed.enumerated() where date == nil {
            limitations.append(.uncomparableTimestamp(details.provenance[index].checkedAt))
        }
        let updated = Self.parseTimestamp(details.updatedAt)
        if updated == nil { limitations.append(.uncomparableTimestamp(details.updatedAt)) }
        if !parsed.contains(nil), let newestIndex = parsed.indices.max(by: { parsed[$0]! < parsed[$1]! }) {
            let newest = parsed[newestIndex]!
            let newestText = details.provenance[newestIndex].checkedAt
            if let updated, newest < updated {
                limitations.append(.evidencePredatesRecord(newestCheckedAt: newestText, updatedAt: details.updatedAt))
            }
            if let agePolicy {
                let limit = agePolicy.asOf.addingTimeInterval(-Double(agePolicy.maximumAgeDays) * 86_400)
                if newest < limit {
                    limitations.append(.evidenceOlderThanPolicy(newestCheckedAt: newestText,
                                                                maximumAgeDays: agePolicy.maximumAgeDays))
                }
            }
        }
        let statuses = details.provenance.map(\.originalVerificationStatus)
        if Set(statuses).count > 1 { limitations.append(.conflictingDeclarations) }
        for update in contradictingUpdates where !limitations.contains(.contradictoryRecord(otherUpdatedAt: update)) {
            limitations.append(.contradictoryRecord(otherUpdatedAt: update))
        }
        if item.status != "active" { limitations.append(.lifecycle(item.status)) }
        self.limitations = limitations

        // Declared grade for supplied claims: the weakest recorded status.
        let grades = statuses.compactMap(CatalogDeclaredEvidenceGrade.init(rawValue:))
        let weakest = grades.min() ?? .unverified
        let allSources = Array(details.provenance.indices)
        let shared = limitations.filter {
            if case .contradictoryRecord = $0 { return false }
            if case .lifecycle = $0 { return false }
            return true
        }

        func claim(_ section: CatalogClaimSection, _ name: String, _ value: JSONValue?,
                   _ state: CatalogDetailValueState, path: String) -> CatalogMaterialClaim {
            let evidence: CatalogClaimEvidence
            switch state {
            case .missing: evidence = .gap(.notDeclared)
            case .explicitUnknown: evidence = .gap(.declaredUnknown)
            case .emptyText: evidence = .gap(.emptyText)
            case .emptyCollection: evidence = .gap(.emptyCollection)
            case .containsUnknown: evidence = .gap(.partlyUnknown)
            case .supplied: evidence = .declared(grade: weakest, sourceIndices: allSources)
            }
            var own = shared
            if case .gap = evidence { own = [] }
            if uniqueFields.contains(path) {
                for limitation in limitations {
                    if case .contradictoryRecord = limitation { own.append(limitation) }
                }
            }
            return CatalogMaterialClaim(section: section, name: name, value: value, evidence: evidence, limitations: own)
        }

        var claims: [CatalogMaterialClaim] = []
        for field in details.specifications {
            claims.append(claim(.specification, field.name, field.value, field.state, path: "spec." + field.name))
        }
        for field in details.license {
            claims.append(claim(.license, field.name, field.value, field.state, path: "license." + field.name))
        }
        let billingState: CatalogDetailValueState = item.billingClass == "unknown" ? .explicitUnknown : .supplied
        claims.append(claim(.billing, "billing_class", .string(item.billingClass), billingState, path: "billing_class"))
        var lifecycle = claim(.lifecycle, "status", .string(item.status), .supplied, path: "status")
        if item.status != "active" {
            lifecycle = CatalogMaterialClaim(section: .lifecycle, name: "status", value: lifecycle.value,
                                             evidence: lifecycle.evidence,
                                             limitations: lifecycle.limitations + [.lifecycle(item.status)])
        }
        claims.append(lifecycle)
        self.claims = claims
    }

    /// Every material claim is bound to evidence or an explicit gap.
    public var everyClaimHasEvidenceOrGap: Bool { claims.allSatisfy(\.hasInspectableEvidenceOrExplicitGap) }

    private static func updatedAt(_ item: CatalogItem) -> String {
        item.value.object?["updated_at"]?.string ?? ""
    }

    /// Compares the claim-bearing parts of two records with the same identity.
    private static func differingFields(_ lhs: CatalogItem, _ rhs: CatalogItem) -> [String] {
        var fields: [String] = []
        let leftSpec = lhs.spec, rightSpec = rhs.spec
        for key in Set(leftSpec.keys).union(rightSpec.keys) where leftSpec[key] != rightSpec[key] {
            fields.append("spec." + key)
        }
        let leftLicense = lhs.value.object?["license"]?.object ?? [:]
        let rightLicense = rhs.value.object?["license"]?.object ?? [:]
        for key in Set(leftLicense.keys).union(rightLicense.keys) where leftLicense[key] != rightLicense[key] {
            fields.append("license." + key)
        }
        if !lhs.billingClass.utf8.elementsEqual(rhs.billingClass.utf8) { fields.append("billing_class") }
        if !lhs.status.utf8.elementsEqual(rhs.status.utf8) { fields.append("status") }
        return fields.sorted()
    }

    /// Parses the frozen-v1 RFC 3339 timestamp subset (offsets, lowercase
    /// separators and fractional seconds) in UTC without a formatter's locale
    /// or leniency. Anything else is reported as uncomparable, never guessed.
    static func parseTimestamp(_ text: String) -> Date? {
        let pattern = #"\A([0-9]{4})-([0-9]{2})-([0-9]{2})[Tt]([0-9]{2}):([0-9]{2}):([0-9]{2})(\.[0-9]+)?(?:([Zz])|([+-])([0-9]{2}):([0-9]{2}))\z"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        let source = text as NSString
        func group(_ index: Int) -> String? {
            let range = match.range(at: index)
            return range.location == NSNotFound ? nil : source.substring(with: range)
        }
        guard let year = group(1).flatMap(Int.init), let month = group(2).flatMap(Int.init),
              let day = group(3).flatMap(Int.init), let hour = group(4).flatMap(Int.init),
              let minute = group(5).flatMap(Int.init), let second = group(6).flatMap(Int.init),
              year > 0, (1...12).contains(month), hour < 24, minute < 60, second < 60 else { return nil }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        guard (1...[31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1]).contains(day) else { return nil }
        var offset = 0
        if group(8) == nil {
            guard let sign = group(9), let offsetHours = group(10).flatMap(Int.init),
                  let offsetMinutes = group(11).flatMap(Int.init), offsetHours < 24, offsetMinutes < 60 else { return nil }
            offset = (offsetHours * 3_600 + offsetMinutes * 60) * (sign == "-" ? -1 : 1)
        }
        var calendar = Calendar(identifier: .gregorian)
        guard let utc = TimeZone(secondsFromGMT: 0) else { return nil }
        calendar.timeZone = utc
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        guard let base = calendar.date(from: components) else { return nil }
        let fraction = group(7).flatMap { Double("0" + $0) } ?? 0
        return base.addingTimeInterval(fraction - Double(offset))
    }
}
