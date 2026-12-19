import Foundation

// Issue #77: client-side cost arithmetic for explicit usage scenarios.
//
// This prices caller-resolved usage lines against a frozen-v1 pricebook with
// exact decimal-string arithmetic and an explicitly supplied rounding policy.
// It does not select dated rates (Apple #76), convert currencies, infer usage,
// call a service or publish a quote. Lines it cannot price stay uncovered and
// are never folded into a total.

// MARK: - Explicit scenario inputs

/// The unit a usage quantity is written in. Every line states its unit; the
/// calculator never guesses one from the meter.
public enum UsageQuantityUnit: String, Codable, CaseIterable, Sendable {
    case tokens
    case millionTokens = "million_tokens"
    case requests
    case gpuHours = "gpu_hours"
    case cpuHours = "cpu_hours"
    case gigabyteMonths = "gb_months"
    case agentRuns = "agent_runs"
}

/// The period a usage quantity covers.
public enum UsagePeriodBasis: String, Codable, CaseIterable, Sendable {
    /// The quantity already covers the whole scenario period.
    case scenarioPeriod = "scenario_period"
    /// The quantity is per day and is multiplied by the scenario's period days.
    case perDay = "per_day"
}

/// Why a usage line was left out of the covered subtotal.
public enum UncoveredUsageReason: String, Codable, CaseIterable, Sendable {
    /// The line names no rate, or the pricebook has no rate with that id.
    case missingRate = "missing_rate"
    /// More than one pricebook rate has the line's rate id.
    case ambiguousRate = "ambiguous_rate"
    /// The meter has no supported scenario period semantics in this client.
    case unsupportedMeter = "unsupported_meter"
    case rateMeterMismatch = "rate_meter_mismatch"
    /// The rate is in another currency. No conversion is attempted.
    case currencyMismatch = "currency_mismatch"
    case regionMismatch = "region_mismatch"
    case rateNotYetValid = "rate_not_yet_valid"
    case rateExpired = "rate_expired"
}

public enum UsageScenarioError: Error, Equatable, Sendable {
    case invalidIdentity
    case invalidRevision
    case invalidPeriod
    case invalidCurrency
    case invalidTimestamp
    case duplicateLineID(String)
    case unitDoesNotMatchMeter(lineID: String)
    case perDayBasisNotSupported(lineID: String)
    case quantityNotRepresentable(lineID: String)
    case pricebookMismatch
    case invalidRoundingScale
}

extension PriceMeter {
    /// Decimal places a quantity in `unit` shifts to reach this meter's unit,
    /// or nil when the unit does not measure this meter.
    func scenarioShift(for unit: UsageQuantityUnit) -> Int? {
        switch (self, unit) {
        case (.inputTokens1M, .tokens), (.outputTokens1M, .tokens),
             (.cachedInputTokens1M, .tokens), (.embeddingTokens1M, .tokens):
            return 6
        case (.inputTokens1M, .millionTokens), (.outputTokens1M, .millionTokens),
             (.cachedInputTokens1M, .millionTokens), (.embeddingTokens1M, .millionTokens):
            return 0
        case (.request, .requests), (.gpuHour, .gpuHours), (.cpuHour, .cpuHours),
             (.storageGBMonth, .gigabyteMonths), (.vectorGBMonth, .gigabyteMonths),
             (.agentRun, .agentRuns):
            return 0
        default:
            return nil
        }
    }

    /// Seat, license and one-time meters need an accepted period policy before
    /// they can be priced for a scenario; they stay uncovered here.
    var isScenarioSupported: Bool {
        switch self {
        case .seatMonth, .licenseMonth, .oneTime: return false
        default: return true
        }
    }

    /// Stored GB-months already state their period, so a per-day basis is refused.
    var allowsPerDayBasis: Bool {
        switch self {
        case .storageGBMonth, .vectorGBMonth: return false
        default: return true
        }
    }
}

/// One explicit usage line. The caller resolves which rate applies; the
/// calculator only checks that the named rate can be used.
public struct UsageScenarioLine: Equatable, Sendable {
    public let id: String
    public let selectionID: String
    public let priceRateID: String?
    public let meter: PriceMeter
    public let quantity: ContractDecimal
    public let unit: UsageQuantityUnit
    public let basis: UsagePeriodBasis
    public let assumptions: [String]

    public init(id: String, selectionID: String, priceRateID: String?, meter: PriceMeter,
                quantity: ContractDecimal, unit: UsageQuantityUnit,
                basis: UsagePeriodBasis = .scenarioPeriod, assumptions: [String] = []) {
        self.id = id
        self.selectionID = selectionID
        self.priceRateID = priceRateID
        self.meter = meter
        self.quantity = quantity
        self.unit = unit
        self.basis = basis
        self.assumptions = assumptions
    }
}

/// A usage scenario for one build revision over an explicit number of days.
public struct UsageScenario: Equatable, Sendable {
    public let id: String
    public let buildID: String
    public let buildRevision: Int
    public let pricebookID: String
    public let periodDays: Int
    public let currency: String
    public let region: String?
    /// The instant rate windows are checked against. Selecting among dated
    /// rates remains Apple #76; this only refuses a rate outside its window.
    public let evaluatedAt: String
    public let lines: [UsageScenarioLine]
    /// Selections in the build that this scenario does not price at all.
    public let unpricedSelectionIDs: [String]

    public init(id: String, buildID: String, buildRevision: Int, pricebookID: String,
                periodDays: Int, currency: String, region: String? = nil, evaluatedAt: String,
                lines: [UsageScenarioLine], unpricedSelectionIDs: [String] = []) throws {
        guard !id.isEmpty, !buildID.isEmpty, !pricebookID.isEmpty,
              lines.allSatisfy({ !$0.id.isEmpty && !$0.selectionID.isEmpty }),
              unpricedSelectionIDs.allSatisfy({ !$0.isEmpty }) else { throw UsageScenarioError.invalidIdentity }
        guard buildRevision >= 1 else { throw UsageScenarioError.invalidRevision }
        guard periodDays >= 1 else { throw UsageScenarioError.invalidPeriod }
        do { try ContractMoney.validateCurrency(currency) } catch { throw UsageScenarioError.invalidCurrency }
        guard ContractInstant(evaluatedAt) != nil else { throw UsageScenarioError.invalidTimestamp }
        var seen = Set<String>()
        for line in lines {
            guard seen.insert(line.id).inserted else { throw UsageScenarioError.duplicateLineID(line.id) }
            // Unsupported meters are recorded and left uncovered without unit checks.
            guard line.meter.isScenarioSupported else { continue }
            guard line.meter.scenarioShift(for: line.unit) != nil else {
                throw UsageScenarioError.unitDoesNotMatchMeter(lineID: line.id)
            }
            if line.basis == .perDay && !line.meter.allowsPerDayBasis {
                throw UsageScenarioError.perDayBasisNotSupported(lineID: line.id)
            }
        }
        self.id = id
        self.buildID = buildID
        self.buildRevision = buildRevision
        self.pricebookID = pricebookID
        self.periodDays = periodDays
        self.currency = currency
        self.region = region
        self.evaluatedAt = evaluatedAt
        self.lines = lines
        self.unpricedSelectionIDs = unpricedSelectionIDs
    }
}

/// The rounding applied to each line amount. The policy is always explicit so
/// a result states which rule produced it; the canonical choice is a pricing
/// policy decision (research #39), not something this client infers.
public struct ScenarioRounding: Equatable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        /// Ties go to the even neighbour.
        case halfEven = "half_even"
        /// Ties go away from zero.
        case halfUp = "half_up"
        /// Any remainder rounds away from zero.
        case up
        /// Any remainder is dropped.
        case down
    }
    public let scale: Int
    public let mode: Mode

    public init(scale: Int, mode: Mode) throws {
        guard (0...12).contains(scale) else { throw UsageScenarioError.invalidRoundingScale }
        self.scale = scale
        self.mode = mode
    }
}

// MARK: - Results

public struct ScenarioPricedLine: Equatable, Sendable {
    public let usageLineID: String
    public let selectionID: String
    public let priceRateID: String
    public let meter: PriceMeter
    /// Quantity in the meter's own unit over the whole scenario period.
    public let quantity: ContractDecimal
    public let unitPrice: ContractMoney
    /// The unrounded product, which may need more than twelve fractional digits.
    public let exactAmount: String
    /// The product rounded by the scenario's policy.
    public let amount: ContractMoney
    /// The caller's assumptions, unchanged and in order.
    public let assumptions: [String]
    /// Deterministic arithmetic notes: unit conversion, product and rounding.
    public let derivation: [String]
    /// The rate's recorded source conditions, unchanged.
    public let rateConditions: [String]
    public let verificationStatus: PriceVerification
}

public struct ScenarioUncoveredLine: Equatable, Sendable {
    public let usageLineID: String
    public let selectionID: String
    public let meter: PriceMeter
    public let reason: UncoveredUsageReason
}

/// The priced result of one scenario. A partial result keeps its covered
/// subtotal visible but never reports it as the total.
public struct ScenarioCostEstimate: Equatable, Sendable {
    public let scenario: UsageScenario
    public let rounding: ScenarioRounding
    public let pricedLines: [ScenarioPricedLine]
    public let uncoveredLines: [ScenarioUncoveredLine]
    public let coverage: CostCoverage
    /// Sum of the rounded priced lines, or nil when nothing was priced.
    public let coveredSubtotal: ContractMoney?
    /// Equal to the covered subtotal only when coverage is complete.
    public let total: ContractMoney?
    /// Scenario-level unpriced selections, then selections of uncovered lines.
    public let unpricedSelectionIDs: [String]
    public let unsupportedMeters: [String]
    public let rateApplicability: RateApplicability

    /// Prices every line of `scenario` with the rate it names in `pricebook`.
    public static func calculate(_ scenario: UsageScenario, pricebook: Pricebook,
                                 rounding: ScenarioRounding) throws -> ScenarioCostEstimate {
        guard scenario.pricebookID.utf8.elementsEqual(pricebook.id.utf8) else {
            throw UsageScenarioError.pricebookMismatch
        }
        guard let evaluatedAt = ContractInstant(scenario.evaluatedAt) else {
            throw UsageScenarioError.invalidTimestamp
        }
        var priced: [ScenarioPricedLine] = []
        var uncovered: [ScenarioUncoveredLine] = []

        for line in scenario.lines {
            func leave(_ reason: UncoveredUsageReason) {
                uncovered.append(ScenarioUncoveredLine(usageLineID: line.id, selectionID: line.selectionID,
                                                       meter: line.meter, reason: reason))
            }
            guard line.meter.isScenarioSupported else { leave(.unsupportedMeter); continue }
            guard let rateID = line.priceRateID else { leave(.missingRate); continue }
            let matches = pricebook.rates.filter { $0.id.utf8.elementsEqual(rateID.utf8) }
            guard !matches.isEmpty else { leave(.missingRate); continue }
            guard matches.count == 1 else { leave(.ambiguousRate); continue }
            let rate = matches[0]
            guard rate.meter == line.meter else { leave(.rateMeterMismatch); continue }
            guard rate.unitPrice.currency == scenario.currency else { leave(.currencyMismatch); continue }
            if let wanted = scenario.region, let offered = rate.region, !wanted.utf8.elementsEqual(offered.utf8) {
                leave(.regionMismatch); continue
            }
            guard let from = ContractInstant(rate.validFrom), !(evaluatedAt < from) else {
                leave(.rateNotYetValid); continue
            }
            if let untilText = rate.validUntil {
                // valid_until is treated as an exclusive end of the window.
                guard let until = ContractInstant(untilText), evaluatedAt < until else {
                    leave(.rateExpired); continue
                }
            }
            // Validated in UsageScenario.init for supported meters.
            guard let shift = line.meter.scenarioShift(for: line.unit) else { leave(.rateMeterMismatch); continue }

            var meterQuantity = ScenarioDecimal(line.quantity).shifted(right: shift)
            var derivation: [String] = []
            if line.basis == .perDay {
                meterQuantity = meterQuantity * ScenarioDecimal(integer: scenario.periodDays)
                derivation.append("\(line.quantity.rawValue) \(line.unit.rawValue) per day x \(scenario.periodDays) days = \(meterQuantity.canonicalText) \(line.meter.rawValue)")
            } else if shift != 0 {
                derivation.append("\(line.quantity.rawValue) \(line.unit.rawValue) = \(meterQuantity.canonicalText) \(line.meter.rawValue)")
            }
            guard meterQuantity.significantScale <= 12,
                  let quantity = try? ContractDecimal(meterQuantity.canonicalText) else {
                throw UsageScenarioError.quantityNotRepresentable(lineID: line.id)
            }
            let exact = meterQuantity * ScenarioDecimal(rate.unitPrice.amount)
            let rounded = exact.rounded(toScale: rounding.scale, mode: rounding.mode)
            let amount = try ContractMoney(amount: ContractDecimal(rounded.fixedText), currency: scenario.currency)
            derivation.append("\(quantity.rawValue) x \(rate.unitPrice.amount.rawValue) \(scenario.currency) = \(exact.canonicalText) \(scenario.currency)")
            derivation.append("\(rounding.mode.rawValue) to \(rounding.scale) decimal places = \(rounded.fixedText) \(scenario.currency)")
            priced.append(ScenarioPricedLine(
                usageLineID: line.id, selectionID: line.selectionID, priceRateID: rate.id, meter: line.meter,
                quantity: quantity, unitPrice: rate.unitPrice, exactAmount: exact.canonicalText, amount: amount,
                assumptions: line.assumptions, derivation: derivation, rateConditions: rate.conditions ?? [],
                verificationStatus: rate.provenance.verificationStatus))
        }

        var subtotal: ContractMoney?
        if !priced.isEmpty {
            var sum = ScenarioDecimal(integer: 0).rounded(toScale: rounding.scale, mode: .down)
            for line in priced { sum = sum + ScenarioDecimal(line.amount.amount) }
            let text = sum.rounded(toScale: rounding.scale, mode: .down).fixedText
            subtotal = try ContractMoney(amount: ContractDecimal(text), currency: scenario.currency)
        }

        let coverage: CostCoverage
        if uncovered.isEmpty && scenario.unpricedSelectionIDs.isEmpty && !priced.isEmpty {
            coverage = .complete
        } else if !priced.isEmpty {
            coverage = .partial
        } else {
            coverage = .unknown
        }

        var unpriced: [String] = []
        for id in scenario.unpricedSelectionIDs + uncovered.map(\.selectionID) where !unpriced.contains(id) {
            unpriced.append(id)
        }
        var meters: [String] = []
        for line in uncovered where line.reason == .unsupportedMeter && !meters.contains(line.meter.rawValue) {
            meters.append(line.meter.rawValue)
        }
        let applicability: RateApplicability
        if uncovered.contains(where: { $0.reason == .rateExpired }) {
            applicability = .expired
        } else if uncovered.contains(where: { $0.reason == .rateNotYetValid }) {
            applicability = .unknown
        } else {
            applicability = .current
        }
        return ScenarioCostEstimate(
            scenario: scenario, rounding: rounding, pricedLines: priced, uncoveredLines: uncovered,
            coverage: coverage, coveredSubtotal: subtotal, total: coverage == .complete ? subtotal : nil,
            unpricedSelectionIDs: unpriced, unsupportedMeters: meters, rateApplicability: applicability)
    }

    /// Projection into the existing budget guard. Partial, unknown, expired and
    /// unsupported results stay unknown there rather than passing a budget.
    public func costSummary() throws -> CostSummary {
        try CostSummary(buildID: scenario.buildID, buildRevision: scenario.buildRevision,
                        periodDays: scenario.periodDays, currency: scenario.currency, total: total,
                        coverage: coverage, unpricedSelectionIDs: unpricedSelectionIDs,
                        unsupportedMeters: unsupportedMeters, rateApplicability: rateApplicability)
    }
}

// MARK: - Exact arithmetic

/// Nonnegative exact decimal with an explicit scale for scenario arithmetic.
/// Arbitrary precision; never Double, Float or Foundation.Decimal.
struct ScenarioDecimal: Equatable, Sendable {
    /// Little-endian base-10 digits of the unscaled integer; empty means zero.
    let digits: [UInt8]
    let scale: Int

    init(digits: [UInt8], scale: Int) {
        var trimmed = digits
        while trimmed.last == 0 { trimmed.removeLast() }
        self.digits = trimmed
        self.scale = scale
    }

    init(_ value: ContractDecimal) {
        let parts = value.rawValue.split(separator: ".", omittingEmptySubsequences: false)
        let fraction: [UInt8] = parts.count == 2 ? Array(parts[1].utf8) : []
        let all: [UInt8] = Array(parts[0].utf8) + fraction
        self.init(digits: all.reversed().map { $0 - 48 }, scale: fraction.count)
    }

    init(integer: Int) {
        precondition(integer >= 0)
        var value = integer
        var result: [UInt8] = []
        while value > 0 {
            result.append(UInt8(value % 10))
            value /= 10
        }
        self.init(digits: result, scale: 0)
    }

    /// Exact division by 10^places.
    func shifted(right places: Int) -> ScenarioDecimal {
        ScenarioDecimal(digits: digits, scale: scale + places)
    }

    /// Fractional digits needed to spell the value exactly.
    var significantScale: Int {
        if digits.isEmpty { return 0 }
        var remaining = scale
        var index = 0
        while remaining > 0 && index < digits.count && digits[index] == 0 {
            remaining -= 1
            index += 1
        }
        return remaining
    }

    static func * (lhs: ScenarioDecimal, rhs: ScenarioDecimal) -> ScenarioDecimal {
        if lhs.digits.isEmpty || rhs.digits.isEmpty { return ScenarioDecimal(digits: [], scale: lhs.scale + rhs.scale) }
        var out = [Int](repeating: 0, count: lhs.digits.count + rhs.digits.count)
        for (i, a) in lhs.digits.enumerated() {
            var carry = 0
            for (j, b) in rhs.digits.enumerated() {
                let t = out[i + j] + Int(a) * Int(b) + carry
                out[i + j] = t % 10
                carry = t / 10
            }
            var k = i + rhs.digits.count
            while carry > 0 {
                let t = out[k] + carry
                out[k] = t % 10
                carry = t / 10
                k += 1
            }
        }
        return ScenarioDecimal(digits: out.map { UInt8($0) }, scale: lhs.scale + rhs.scale)
    }

    static func + (lhs: ScenarioDecimal, rhs: ScenarioDecimal) -> ScenarioDecimal {
        let scale = max(lhs.scale, rhs.scale)
        let a = [UInt8](repeating: 0, count: scale - lhs.scale) + lhs.digits
        let b = [UInt8](repeating: 0, count: scale - rhs.scale) + rhs.digits
        var out: [UInt8] = []
        var carry: UInt8 = 0
        for i in 0..<max(a.count, b.count) {
            let t = (i < a.count ? a[i] : 0) + (i < b.count ? b[i] : 0) + carry
            out.append(t % 10)
            carry = t / 10
        }
        if carry > 0 { out.append(carry) }
        return ScenarioDecimal(digits: out, scale: scale)
    }

    /// Rounds to exactly `target` fractional digits. A value already at or
    /// below that scale is padded without change.
    func rounded(toScale target: Int, mode: ScenarioRounding.Mode) -> ScenarioDecimal {
        guard scale > target else {
            return ScenarioDecimal(digits: [UInt8](repeating: 0, count: target - scale) + digits, scale: target)
        }
        let drop = scale - target
        var kept: [UInt8] = drop < digits.count ? Array(digits[drop...]) : []
        let first: UInt8 = drop - 1 < digits.count ? digits[drop - 1] : 0
        let restNonZero = digits.prefix(drop - 1).contains { $0 != 0 }
        let increment: Bool
        switch mode {
        case .down:
            increment = false
        case .up:
            increment = first != 0 || restNonZero
        case .halfUp:
            increment = first >= 5
        case .halfEven:
            if first > 5 || (first == 5 && restNonZero) {
                increment = true
            } else if first == 5 {
                increment = (kept.first ?? 0) % 2 == 1
            } else {
                increment = false
            }
        }
        if increment {
            var index = 0
            var carry: UInt8 = 1
            while carry > 0 {
                if index == kept.count { kept.append(0) }
                let t = kept[index] + carry
                kept[index] = t % 10
                carry = t / 10
                index += 1
            }
        }
        return ScenarioDecimal(digits: kept, scale: target)
    }

    /// Spelling with exactly `scale` fractional digits; no dot at scale zero.
    var fixedText: String {
        var padded = digits
        if padded.count < scale + 1 {
            padded += [UInt8](repeating: 0, count: scale + 1 - padded.count)
        }
        let bigEndian = padded.reversed().map { String($0) }
        let integer = bigEndian.prefix(bigEndian.count - scale).joined()
        let fraction = bigEndian.suffix(scale).joined()
        return scale == 0 ? integer : integer + "." + fraction
    }

    /// Spelling without trailing fractional zeros.
    var canonicalText: String {
        let target = significantScale
        let dropped = scale - target
        let trimmed = dropped > 0 ? Array(digits.dropFirst(min(dropped, digits.count))) : digits
        return ScenarioDecimal(digits: trimmed, scale: target).fixedText
    }
}

/// An exact instant from a contract timestamp, compared without Foundation
/// date parsing. Fractional seconds keep every supplied digit.
struct ContractInstant: Comparable, Sendable {
    let seconds: Int64
    /// ASCII fractional digits with trailing zeros removed.
    let fraction: [UInt8]

    init?(_ text: String) {
        guard contractTimestamp(text) else { return nil }
        let u = Array(text.utf8)
        func number(_ range: Range<Int>) -> Int64 {
            var value: Int64 = 0
            for index in range { value = value * 10 + Int64(u[index] - 48) }
            return value
        }
        let year = number(0..<4), month = number(5..<7), day = number(8..<10)
        let hour = number(11..<13), minute = number(14..<16), second = number(17..<19)
        var index = 19
        var digits: [UInt8] = []
        if index < u.count && u[index] == 46 {
            index += 1
            while index < u.count && (48...57).contains(u[index]) {
                digits.append(u[index])
                index += 1
            }
        }
        var offset: Int64 = 0
        if index < u.count && (u[index] == 43 || u[index] == 45) {
            let sign: Int64 = u[index] == 43 ? 1 : -1
            offset = sign * (number(index + 1..<index + 3) * 3600 + number(index + 4..<index + 6) * 60)
        }
        while digits.last == 48 { digits.removeLast() }
        // Days from the civil calendar (proleptic Gregorian) to 1970-01-01.
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let monthIndex = (month + 9) % 12
        let dayOfYear = (153 * monthIndex + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        let days = era * 146_097 + dayOfEra - 719_468
        seconds = days * 86_400 + hour * 3_600 + minute * 60 + second - offset
        fraction = digits
    }

    static func < (lhs: ContractInstant, rhs: ContractInstant) -> Bool {
        if lhs.seconds != rhs.seconds { return lhs.seconds < rhs.seconds }
        let width = max(lhs.fraction.count, rhs.fraction.count)
        let left = lhs.fraction + [UInt8](repeating: 48, count: width - lhs.fraction.count)
        let right = rhs.fraction + [UInt8](repeating: 48, count: width - rhs.fraction.count)
        return left.lexicographicallyPrecedes(right)
    }
}
