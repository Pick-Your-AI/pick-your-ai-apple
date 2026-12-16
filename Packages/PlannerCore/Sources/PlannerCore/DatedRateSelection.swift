import Foundation

/// An exact UTC instant from a validated frozen-v1 timestamp, using integer
/// arithmetic only. Fraction digits are kept as text with trailing zeros trimmed,
/// so no `Double` or `Date` rounding can move a boundary.
struct ContractInstant: Comparable, Hashable, Sendable {
    let seconds: Int
    let fraction: [UInt8]

    init?(_ text: String) {
        guard contractTimestamp(text) else { return nil }
        let bytes = Array(text.utf8)
        guard bytes.count >= 20 else { return nil }
        func number(_ range: Range<Int>) -> Int? {
            var value = 0
            for index in range {
                guard index < bytes.count, (48...57).contains(bytes[index]) else { return nil }
                value = value * 10 + Int(bytes[index] - 48)
            }
            return value
        }
        guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10),
              let hour = number(11..<13), let minute = number(14..<16), let second = number(17..<19),
              (1...12).contains(month) else { return nil }
        var index = 19
        var digits: [UInt8] = []
        if bytes[index] == 46 {
            index += 1
            while index < bytes.count, (48...57).contains(bytes[index]) {
                digits.append(bytes[index]); index += 1
            }
            while digits.last == 48 { digits.removeLast() }
        }
        guard index < bytes.count else { return nil }
        var offset = 0
        if bytes[index] == 90 || bytes[index] == 122 {
            guard index == bytes.count - 1 else { return nil }
        } else if bytes[index] == 43 || bytes[index] == 45 {
            guard index + 6 == bytes.count, let offsetHour = number((index + 1)..<(index + 3)),
                  let offsetMinute = number((index + 4)..<(index + 6)) else { return nil }
            offset = (offsetHour * 3600 + offsetMinute * 60) * (bytes[index] == 45 ? -1 : 1)
        } else { return nil }
        // Days from civil date (proleptic Gregorian), then UTC seconds.
        let shiftedYear = month <= 2 ? year - 1 : year
        let era = (shiftedYear >= 0 ? shiftedYear : shiftedYear - 399) / 400
        let yearOfEra = shiftedYear - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        let days = era * 146097 + dayOfEra - 719468
        seconds = days * 86400 + hour * 3600 + minute * 60 + second - offset
        fraction = digits
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.seconds != rhs.seconds { return lhs.seconds < rhs.seconds }
        return lhs.fraction.lexicographicallyPrecedes(rhs.fraction)
    }
}

/// One priced need: an exact catalog item version and meter, in one currency,
/// at one explicit evaluation instant. The selector never reads the clock.
public struct RateSelectionRequest: Equatable, Sendable {
    public enum ValidationError: Error, Equatable, Sendable {
        case invalidCatalogItemID, emptyCatalogItemVersion, emptyRegion, invalidCurrency
        case invalidEvaluationTime, invalidEvidenceCutoff
    }

    /// An optional caller label (for example a Build selection ID), carried unchanged.
    public let selectionID: String?
    public let catalogItemID: String
    public let catalogItemVersion: String
    public let meter: PriceMeter
    /// The requested region. `nil` asks for region-independent rates only.
    public let region: String?
    public let currency: String
    /// The instant the rate must apply at, as a frozen-v1 timestamp.
    public let evaluatedAt: String
    /// When supplied, a selected rate whose provenance was checked before this
    /// instant is reported as stale. Absent means no freshness cutoff was supplied.
    public let evidenceCheckedOnOrAfter: String?
    let evaluationInstant: ContractInstant
    let evidenceCutoff: ContractInstant?

    public init(selectionID: String? = nil, catalogItemID: String, catalogItemVersion: String,
                meter: PriceMeter, region: String?, currency: String, evaluatedAt: String,
                evidenceCheckedOnOrAfter: String? = nil) throws {
        guard contractID(catalogItemID) else { throw ValidationError.invalidCatalogItemID }
        guard !catalogItemVersion.isEmpty else { throw ValidationError.emptyCatalogItemVersion }
        if let region, region.isEmpty { throw ValidationError.emptyRegion }
        do { try ContractMoney.validateCurrency(currency) } catch { throw ValidationError.invalidCurrency }
        guard let instant = ContractInstant(evaluatedAt) else { throw ValidationError.invalidEvaluationTime }
        var cutoff: ContractInstant?
        if let evidenceCheckedOnOrAfter {
            guard let parsed = ContractInstant(evidenceCheckedOnOrAfter) else { throw ValidationError.invalidEvidenceCutoff }
            cutoff = parsed
        }
        self.selectionID = selectionID
        self.catalogItemID = catalogItemID
        self.catalogItemVersion = catalogItemVersion
        self.meter = meter
        self.region = region
        self.currency = currency
        self.evaluatedAt = evaluatedAt
        self.evidenceCheckedOnOrAfter = evidenceCheckedOnOrAfter
        evaluationInstant = instant
        evidenceCutoff = cutoff
    }
}

/// Why a rate for the requested catalog item was not the applicable rate.
/// Each considered rate receives the first failing check in this declared order.
public enum RateExclusionReason: String, CaseIterable, Sendable {
    case otherItemVersion = "other_item_version"
    case otherMeter = "other_meter"
    case otherCurrency = "other_currency"
    case otherRegion = "other_region"
    case regionNotRequested = "region_not_requested"
    case invertedValidityWindow = "inverted_validity_window"
    case notYetValid = "not_yet_valid"
    case expired = "expired"
    case supersededByRegionalRate = "superseded_by_regional_rate"
}

/// How the selected rate's region relates to the request.
public enum RateRegionMatch: String, Sendable {
    /// The rate records exactly the requested region (byte-for-byte UTF-8).
    case exact
    /// The rate records no region. It applies when no exact regional rate does.
    case regionIndependent = "region_independent"
}

/// Facts about a selected rate's evidence. They never upgrade a reported label.
public enum SelectedRateObservation: String, CaseIterable, Sendable {
    /// Provenance `checked_at` is before the request's evidence cutoff.
    case staleEvidence = "stale_evidence"
    /// Provenance reports a status other than `verified`.
    case provenanceNotVerified = "provenance_not_verified"
    /// Provenance records no source URI.
    case sourceURIAbsent = "source_uri_absent"
}

/// A considered rate that did not apply, with its pricebook position.
public struct ExcludedRate: Equatable, Sendable {
    public let position: Int
    public let rateID: String
    public let reason: RateExclusionReason
}

/// The single applicable rate and every source condition needed to identify it.
public struct SelectedRate: Equatable, Sendable {
    /// The complete original rate: ID, item/version, meter, region, unit price,
    /// validity window, price type, ordered conditions and provenance.
    public let rate: PriceRate
    /// Index of the rate in the supplied pricebook's `rates`.
    public let position: Int
    public let regionMatch: RateRegionMatch
    public let observations: [SelectedRateObservation]

    public var rateID: String { rate.id }
    public var unitPrice: ContractMoney { rate.unitPrice }
    public var validFrom: String { rate.validFrom }
    public var validUntil: String? { rate.validUntil }
    public var conditions: [String]? { rate.conditions }
    public var priceType: PriceType { rate.priceType }
    public var provenance: PriceProvenance { rate.provenance }
}

public enum RateSelectionOutcome: Equatable, Sendable {
    /// Exactly one rate applies. It may be used to price the line.
    case selected(SelectedRate)
    /// Exactly one rate applies, but it states a zero price without verified,
    /// sourced evidence. It must not price the line as free or included.
    case unsupportedFreeClaim(SelectedRate)
    /// More than one rate applies at the same precedence. None is chosen.
    case ambiguous(rateIDs: [String])
    /// No rate applies. The line stays unpriced; it is never treated as zero.
    case missing
}

/// The result for one request, tied to the exact pricebook it was selected from.
public struct RateSelection: Equatable, Sendable {
    public let request: RateSelectionRequest
    public let pricebookID: String
    public let pricebookRevision: Int
    public let pricebookCapturedAt: String
    public let outcome: RateSelectionOutcome
    /// Every other rate for the requested catalog item, in pricebook order.
    public let excluded: [ExcludedRate]

    /// The rate that may price this line, or `nil` when it must stay unpriced.
    public var pricedRate: SelectedRate? {
        if case .selected(let rate) = outcome { return rate }
        return nil
    }

    /// True when nothing applies and at least one rate that matched the item version,
    /// meter, currency and region had expired before the evaluation instant.
    public var missingBecauseExpired: Bool {
        guard case .missing = outcome else { return false }
        return excluded.contains { $0.reason == .expired }
    }
}

/// Results for several requests against one pricebook.
public struct RateSelectionSet: Equatable, Sendable {
    public let selections: [RateSelection]

    /// `current` only when every line has a priced rate with no stale evidence;
    /// `expired` when any line is missing because its matching rates expired;
    /// otherwise `unknown`. An empty set is `unknown`.
    public var rateApplicability: RateApplicability {
        guard !selections.isEmpty else { return .unknown }
        if selections.contains(where: \.missingBecauseExpired) { return .expired }
        let allCurrent = selections.allSatisfy { selection in
            guard let rate = selection.pricedRate else { return false }
            return !rate.observations.contains(.staleEvidence)
        }
        return allCurrent ? .current : .unknown
    }

    /// `complete` when every line is priced, `partial` when some are, otherwise `unknown`.
    public var coverage: CostCoverage {
        let priced = selections.filter { $0.pricedRate != nil }.count
        if selections.isEmpty || priced == 0 { return .unknown }
        return priced == selections.count ? .complete : .partial
    }

    /// Requested currencies in first-seen order. More than one means the lines
    /// cannot be summed into one total; nothing here converts currencies.
    public var currencies: [String] {
        var seen: [String] = []
        for selection in selections where !seen.contains(selection.request.currency) {
            seen.append(selection.request.currency)
        }
        return seen
    }

    /// Selection IDs (or positions, when no ID was supplied) of lines without a priced rate.
    public var unpricedSelectionIDs: [String] {
        selections.enumerated().compactMap { index, selection in
            selection.pricedRate == nil ? (selection.request.selectionID ?? "#\(index)") : nil
        }
    }
}

/// Selects the applicable dated rate for an exact catalog item version, meter,
/// region and currency from one supplied frozen-v1 pricebook.
///
/// Rules (see `DATED_RATE_SELECTION.md`):
/// - Item ID and version, meter, currency and region compare as exact UTF-8 text.
/// - A rate applies when `valid_from <= evaluatedAt < valid_until`; an absent
///   `valid_until` is open-ended.
/// - An exact regional rate takes precedence over a region-independent rate.
///   A request without a region accepts only region-independent rates.
/// - Two or more applicable rates at the same precedence are ambiguous.
/// - Currencies are never converted and missing rates are never treated as free.
/// - A zero unit price applies as free only with `verified` provenance and a source URI.
public struct DatedRateSelector: Sendable {
    public let pricebook: Pricebook

    public init(pricebook: Pricebook) { self.pricebook = pricebook }

    public func select(_ requests: [RateSelectionRequest]) -> RateSelectionSet {
        RateSelectionSet(selections: requests.map { select($0) })
    }

    public func select(_ request: RateSelectionRequest) -> RateSelection {
        var excluded: [ExcludedRate] = []
        var exact: [(Int, PriceRate)] = []
        var independent: [(Int, PriceRate)] = []
        for (position, rate) in pricebook.rates.enumerated()
        where Self.same(rate.catalogItemID, request.catalogItemID) {
            if let reason = Self.exclusion(rate, request) {
                excluded.append(ExcludedRate(position: position, rateID: rate.id, reason: reason))
            } else if rate.region == nil {
                independent.append((position, rate))
            } else {
                exact.append((position, rate))
            }
        }
        let applicable: [(Int, PriceRate)]
        if exact.isEmpty {
            applicable = independent
        } else {
            applicable = exact
            excluded += independent.map {
                ExcludedRate(position: $0.0, rateID: $0.1.id, reason: .supersededByRegionalRate)
            }
            excluded.sort { $0.position < $1.position }
        }

        let outcome: RateSelectionOutcome
        if applicable.isEmpty {
            outcome = .missing
        } else if applicable.count > 1 {
            outcome = .ambiguous(rateIDs: applicable.map { $0.1.id })
        } else {
            let (position, rate) = applicable[0]
            let selected = SelectedRate(
                rate: rate, position: position,
                regionMatch: rate.region == nil ? .regionIndependent : .exact,
                observations: Self.observations(rate, request)
            )
            outcome = Self.unsupportedFree(rate) ? .unsupportedFreeClaim(selected) : .selected(selected)
        }
        return RateSelection(request: request, pricebookID: pricebook.id,
                             pricebookRevision: pricebook.revision,
                             pricebookCapturedAt: pricebook.capturedAt,
                             outcome: outcome, excluded: excluded)
    }

    private static func same(_ left: String, _ right: String) -> Bool {
        left.utf8.elementsEqual(right.utf8)
    }

    private static func exclusion(_ rate: PriceRate, _ request: RateSelectionRequest) -> RateExclusionReason? {
        guard same(rate.catalogItemVersion, request.catalogItemVersion) else { return .otherItemVersion }
        guard rate.meter == request.meter else { return .otherMeter }
        guard same(rate.unitPrice.currency, request.currency) else { return .otherCurrency }
        if let rateRegion = rate.region {
            guard let requested = request.region else { return .regionNotRequested }
            guard same(rateRegion, requested) else { return .otherRegion }
        }
        guard let from = ContractInstant(rate.validFrom) else { return .invertedValidityWindow }
        var until: ContractInstant?
        if let text = rate.validUntil {
            guard let parsed = ContractInstant(text), !(parsed < from) else { return .invertedValidityWindow }
            until = parsed
        }
        if request.evaluationInstant < from { return .notYetValid }
        if let until, !(request.evaluationInstant < until) { return .expired }
        return nil
    }

    private static func observations(_ rate: PriceRate, _ request: RateSelectionRequest) -> [SelectedRateObservation] {
        var result: [SelectedRateObservation] = []
        if let cutoff = request.evidenceCutoff {
            // An uninterpretable checked_at cannot show freshness, so it is stale.
            if let checked = ContractInstant(rate.provenance.checkedAt) {
                if checked < cutoff { result.append(.staleEvidence) }
            } else {
                result.append(.staleEvidence)
            }
        }
        if rate.provenance.verificationStatus != .verified { result.append(.provenanceNotVerified) }
        if rate.provenance.sourceURI == nil { result.append(.sourceURIAbsent) }
        return result
    }

    private static let zero: ContractDecimal = {
        do { return try ContractDecimal("0") } catch { preconditionFailure("valid literal") }
    }()

    private static func unsupportedFree(_ rate: PriceRate) -> Bool {
        guard rate.unitPrice.amount == zero else { return false }
        return rate.provenance.verificationStatus != .verified || rate.provenance.sourceURI == nil
    }
}
