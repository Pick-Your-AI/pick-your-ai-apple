import Foundation
import XCTest
@testable import PlannerCore

final class DatedRateSelectionTests: XCTestCase {
    private struct VectorFile: Decodable {
        let cases: [Vector]
    }
    private struct Vector: Decodable {
        let id: String
        let request: Request
        let expected: Expected
    }
    private struct Request: Decodable {
        let catalogItemID: String
        let catalogItemVersion: String
        let meter: String
        let region: String?
        let currency: String
        let evaluatedAt: String
        let evidenceCheckedOnOrAfter: String?
        enum CodingKeys: String, CodingKey {
            case catalogItemID = "catalog_item_id", catalogItemVersion = "catalog_item_version"
            case meter, region, currency, evaluatedAt = "evaluated_at"
            case evidenceCheckedOnOrAfter = "evidence_checked_on_or_after"
        }
    }
    private struct Expected: Decodable {
        let outcome: String
        let rateID: String?
        let rateIDs: [String]?
        let position: Int?
        let regionMatch: String?
        let observations: [String]?
        let excluded: [[ExcludedValue]]
        let missingBecauseExpired: Bool
        enum CodingKeys: String, CodingKey {
            case outcome, rateID = "rate_id", rateIDs = "rate_ids", position
            case regionMatch = "region_match", observations, excluded
            case missingBecauseExpired = "missing_because_expired"
        }
    }
    private enum ExcludedValue: Decodable, Equatable {
        case int(Int), text(String)
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(Int.self) { self = .int(value) } else { self = .text(try container.decode(String.self)) }
        }
    }

    private func vectorData() throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "dated-rate-selection-vectors", withExtension: "json", subdirectory: "Fixtures")
            ?? Bundle.module.url(forResource: "dated-rate-selection-vectors", withExtension: "json"))
        return try Data(contentsOf: url)
    }
    private func pricebookObject() throws -> [String: Any] {
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: vectorData()) as? [String: Any])
        return try XCTUnwrap(root["pricebook"] as? [String: Any])
    }
    private func pricebook(_ mutate: (inout [[String: Any]]) -> Void = { _ in }) throws -> Pricebook {
        var object = try pricebookObject()
        var rates = try XCTUnwrap(object["rates"] as? [[String: Any]])
        mutate(&rates)
        object["rates"] = rates
        return try Pricebook.decode(JSONSerialization.data(withJSONObject: object))
    }
    private func vectors() throws -> [Vector] {
        try JSONDecoder().decode(VectorFile.self, from: vectorData()).cases
    }
    private func request(_ value: Request, selectionID: String? = nil) throws -> RateSelectionRequest {
        try RateSelectionRequest(selectionID: selectionID, catalogItemID: value.catalogItemID,
                                 catalogItemVersion: value.catalogItemVersion,
                                 meter: XCTUnwrap(PriceMeter(rawValue: value.meter)),
                                 region: value.region, currency: value.currency,
                                 evaluatedAt: value.evaluatedAt,
                                 evidenceCheckedOnOrAfter: value.evidenceCheckedOnOrAfter)
    }
    private func request(_ id: String, selectionID: String? = nil) throws -> RateSelectionRequest {
        let vector = try XCTUnwrap(vectors().first { $0.id == id }, id)
        return try request(vector.request, selectionID: selectionID)
    }
    private func gpu(region: String? = "us-east", currency: String = "USD",
                     at: String = "2026-12-16T00:00:00Z") throws -> RateSelectionRequest {
        try RateSelectionRequest(catalogItemID: "cat.gpu.synthetic", catalogItemVersion: "v1",
                                 meter: .gpuHour, region: region, currency: currency, evaluatedAt: at)
    }

    func testSharedVectorsSelectExactlyTheExpectedRate() throws {
        let book = try pricebook()
        let selector = DatedRateSelector(pricebook: book)
        let cases = try vectors()
        XCTAssertGreaterThanOrEqual(cases.count, 20)
        XCTAssertEqual(Set(cases.map(\.id)).count, cases.count)
        for vector in cases {
            let selection = selector.select(try request(vector.request))
            let expected = vector.expected
            XCTAssertEqual(selection.pricebookID, "prices.rate-selection.synthetic", vector.id)
            XCTAssertEqual(selection.pricebookRevision, 3, vector.id)
            XCTAssertEqual(selection.pricebookCapturedAt, "2026-12-01T00:00:00Z", vector.id)
            XCTAssertEqual(selection.missingBecauseExpired, expected.missingBecauseExpired, vector.id)
            let excluded = selection.excluded.map { [ExcludedValue.int($0.position), .text($0.rateID), .text($0.reason.rawValue)] }
            XCTAssertEqual(excluded, expected.excluded, vector.id)
            switch selection.outcome {
            case .selected(let rate), .unsupportedFreeClaim(let rate):
                let isFree: Bool
                if case .unsupportedFreeClaim = selection.outcome { isFree = true } else { isFree = false }
                XCTAssertEqual(isFree ? "unsupported_free_claim" : "selected", expected.outcome, vector.id)
                XCTAssertEqual(rate.rateID, expected.rateID, vector.id)
                XCTAssertEqual(rate.position, expected.position, vector.id)
                XCTAssertEqual(rate.rate, book.rates[rate.position], vector.id)
                XCTAssertEqual(rate.regionMatch.rawValue, expected.regionMatch, vector.id)
                XCTAssertEqual(rate.observations.map(\.rawValue), expected.observations, vector.id)
                XCTAssertEqual(selection.pricedRate != nil, !isFree, vector.id)
            case .ambiguous(let ids):
                XCTAssertEqual("ambiguous", expected.outcome, vector.id)
                XCTAssertEqual(ids, expected.rateIDs, vector.id)
                XCTAssertNil(selection.pricedRate, vector.id)
            case .missing:
                XCTAssertEqual("missing", expected.outcome, vector.id)
                XCTAssertNil(selection.pricedRate, vector.id)
            }
        }
    }

    func testPricedLineCarriesRateSourceConditionsAndPricebookIdentity() throws {
        let selection = DatedRateSelector(pricebook: try pricebook()).select(try request("regional-current-rate", selectionID: "sel.gpu"))
        let rate = try XCTUnwrap(selection.pricedRate)
        XCTAssertEqual(selection.request.selectionID, "sel.gpu")
        XCTAssertEqual(rate.rateID, "rate.gpu.us.2026q4")
        XCTAssertEqual(rate.unitPrice.amount.rawValue, "1.10")
        XCTAssertEqual(rate.unitPrice.currency, "USD")
        XCTAssertEqual(rate.validFrom, "2026-10-01T00:00:00Z")
        XCTAssertEqual(rate.validUntil, "2027-01-01T00:00:00Z")
        XCTAssertEqual(rate.conditions, ["on-demand", "per-second billing"])
        XCTAssertEqual(rate.priceType, .list)
        XCTAssertEqual(rate.provenance.verificationStatus, .verified)
        XCTAssertEqual(rate.provenance.sourceURI, "https://prices.example.com/gpu/2026q4")
        XCTAssertEqual(rate.provenance.checkedAt, "2026-10-01T00:00:00Z")
        XCTAssertEqual(rate.rate.region, "us-east")
        XCTAssertEqual(selection.pricebookID, "prices.rate-selection.synthetic")
        XCTAssertEqual(selection.pricebookRevision, 3)
    }

    func testMissingRatesStayAbsentAndAreNeverZero() throws {
        let selector = DatedRateSelector(pricebook: try pricebook())
        for id in ["mixed-currency-not-converted", "only-expired-rates", "item-without-rates", "inverted-window-never-applies"] {
            let selection = selector.select(try request(id))
            XCTAssertEqual(selection.outcome, .missing, id)
            XCTAssertNil(selection.pricedRate, id)
        }
        // Removing the regional rate makes the region-independent rate apply, labelled as such.
        let withoutRegional = DatedRateSelector(pricebook: try pricebook { rates in
            rates.removeAll { ($0["id"] as? String) == "rate.gpu.us.2026q4" }
        })
        let fallback = try XCTUnwrap(withoutRegional.select(try gpu()).pricedRate)
        XCTAssertEqual(fallback.rateID, "rate.gpu.any")
        XCTAssertEqual(fallback.regionMatch, .regionIndependent)
        // Removing every USD gpu rate leaves the line unpriced; the EUR rate is not converted.
        let eurOnly = DatedRateSelector(pricebook: try pricebook { rates in
            rates.removeAll { ($0["catalog_item_id"] as? String) == "cat.gpu.synthetic"
                && (($0["unit_price"] as? [String: Any])?["currency"] as? String) == "USD" }
        })
        let missing = eurOnly.select(try gpu())
        XCTAssertEqual(missing.outcome, .missing)
        XCTAssertEqual(missing.excluded.map(\.reason), [.otherCurrency])
    }

    func testFreeOrIncludedClaimsRequireVerifiedSourcedEvidence() throws {
        let selector = DatedRateSelector(pricebook: try pricebook())
        let unsupported = selector.select(try request("unevidenced-included-claim"))
        guard case .unsupportedFreeClaim(let rate) = unsupported.outcome else {
            return XCTFail("Expected an unsupported free claim, got \(unsupported.outcome)")
        }
        XCTAssertEqual(rate.unitPrice.amount.rawValue, "0.00")
        XCTAssertNil(unsupported.pricedRate)
        XCTAssertNotNil(selector.select(try request("verified-sourced-free-rate")).pricedRate)

        // Verified without a source URI, or sourced without verification, is still unsupported.
        let mutations: [(String, Any?, String, Any?)] = [
            ("verification_status", "verified", "source_uri", nil),
            ("verification_status", "user_supplied", "source_uri", "https://prices.example.com/api"),
        ]
        for mutation in mutations {
            let book = try pricebook { rates in
                let index = rates.firstIndex { ($0["id"] as? String) == "rate.api.included" }!
                var provenance = rates[index]["provenance"] as! [String: Any]
                provenance[mutation.0] = mutation.1
                provenance[mutation.2] = mutation.3
                rates[index]["provenance"] = provenance
            }
            let outcome = DatedRateSelector(pricebook: book).select(try request("unevidenced-included-claim")).outcome
            guard case .unsupportedFreeClaim = outcome else { return XCTFail("\(mutation): \(outcome)") }
        }
        // With both, the zero rate may price the line as free.
        let evidenced = try pricebook { rates in
            let index = rates.firstIndex { ($0["id"] as? String) == "rate.api.included" }!
            rates[index]["provenance"] = ["checked_at": "2026-10-01T00:00:00Z", "verification_status": "verified",
                                          "source_uri": "https://prices.example.com/api"]
        }
        XCTAssertNotNil(DatedRateSelector(pricebook: evidenced).select(try request("unevidenced-included-claim")).pricedRate)
        // A nonzero estimate is priced; its unverified label stays visible rather than blocking it.
        let estimate = try XCTUnwrap(selector.select(try request("regional-rate-in-other-currency")).pricedRate)
        XCTAssertEqual(estimate.observations, [.provenanceNotVerified, .sourceURIAbsent])
    }

    func testExactTextIdentityAndNoFallbackAcrossVersionsOrMeters() throws {
        let selector = DatedRateSelector(pricebook: try pricebook())
        XCTAssertNil(selector.select(try request("decomposed-version-is-another-version")).pricedRate)
        XCTAssertNotNil(selector.select(try request("precomposed-version-exact")).pricedRate)
        let regionVariant = selector.select(try gpu(region: "US-EAST"))
        XCTAssertEqual(regionVariant.pricedRate?.rateID, "rate.gpu.any")
        XCTAssertEqual(regionVariant.pricedRate?.regionMatch, .regionIndependent)
        let cpu = try RateSelectionRequest(catalogItemID: "cat.gpu.synthetic", catalogItemVersion: "v1",
                                           meter: .cpuHour, region: "us-east", currency: "USD",
                                           evaluatedAt: "2026-12-16T00:00:00Z")
        XCTAssertEqual(selector.select(cpu).pricedRate?.rateID, "rate.gpu.us.cpu")
        let v3 = try RateSelectionRequest(catalogItemID: "cat.gpu.synthetic", catalogItemVersion: "v3",
                                          meter: .gpuHour, region: "us-east", currency: "USD",
                                          evaluatedAt: "2026-12-16T00:00:00Z")
        XCTAssertEqual(selector.select(v3).outcome, .missing)
    }

    func testDuplicateApplicableRatesStayAmbiguousEvenWhenIdentical() throws {
        let book = try pricebook { rates in
            let original = rates.first { ($0["id"] as? String) == "rate.gpu.us.2026q4" }!
            rates.append(original)
        }
        let selection = DatedRateSelector(pricebook: book).select(try gpu())
        XCTAssertEqual(selection.outcome, .ambiguous(rateIDs: ["rate.gpu.us.2026q4", "rate.gpu.us.2026q4"]))
        XCTAssertNil(selection.pricedRate)
    }

    func testSelectionSetKeepsCoverageApplicabilityAndBudgetTruthful() throws {
        let selector = DatedRateSelector(pricebook: try pricebook())
        let current = try request("regional-current-rate", selectionID: "sel.gpu")
        let free = try request("verified-sourced-free-rate", selectionID: "sel.storage")
        let unsupported = try request("unevidenced-included-claim", selectionID: "sel.api")
        let expired = try request("only-expired-rates", selectionID: "sel.setup")
        let stale = try request("stale-evidence-before-cutoff", selectionID: "sel.gpu.stale")
        let euro = try request("regional-rate-in-other-currency")

        let complete = selector.select([current, free])
        XCTAssertEqual(complete.coverage, .complete)
        XCTAssertEqual(complete.rateApplicability, .current)
        XCTAssertEqual(complete.unpricedSelectionIDs, [])
        XCTAssertEqual(complete.currencies, ["USD"])

        let partial = selector.select([current, unsupported])
        XCTAssertEqual(partial.coverage, .partial)
        XCTAssertEqual(partial.rateApplicability, .unknown)
        XCTAssertEqual(partial.unpricedSelectionIDs, ["sel.api"])

        let withExpired = selector.select([current, expired])
        XCTAssertEqual(withExpired.rateApplicability, .expired)
        XCTAssertEqual(withExpired.unpricedSelectionIDs, ["sel.setup"])

        XCTAssertEqual(selector.select([stale]).rateApplicability, .unknown)
        XCTAssertEqual(selector.select([stale]).coverage, .complete)
        XCTAssertEqual(selector.select([unsupported]).coverage, .unknown)
        XCTAssertEqual(selector.select([]).coverage, .unknown)
        XCTAssertEqual(selector.select([]).rateApplicability, .unknown)
        XCTAssertEqual(selector.select([current, euro]).currencies, ["USD", "EUR"])
        XCTAssertEqual(selector.select([euro]).unpricedSelectionIDs, [])
        XCTAssertEqual(selector.select([unsupported, try gpu(currency: "JPY")]).unpricedSelectionIDs, ["sel.api", "#1"])

        // Budget checks consume the set's applicability and coverage, so an
        // expired or unsupported rate cannot produce a satisfied budget.
        let limit = try ContractMoney(amount: ContractDecimal("1000"), currency: "USD")
        func budget(_ set: RateSelectionSet) throws -> BudgetAssessment {
            try CostSummary(buildID: "build.fixture", buildRevision: 1, periodDays: 30, currency: "USD",
                            total: ContractMoney(amount: ContractDecimal("1"), currency: "USD"),
                            coverage: set.coverage, unpricedSelectionIDs: set.unpricedSelectionIDs,
                            unsupportedMeters: [], rateApplicability: set.rateApplicability)
                .assessMonthlyBudget(limit, currentBuildID: "build.fixture", currentBuildRevision: 1)
        }
        XCTAssertEqual(try budget(complete), .satisfied)
        XCTAssertEqual(try budget(withExpired), .unknown(.expiredRates))
        XCTAssertEqual(try budget(partial), .unknown(.unverifiedRates))
        XCTAssertEqual(try budget(selector.select([stale])), .unknown(.unverifiedRates))
    }

    func testRequestValidationRejectsUnusableInputs() throws {
        func make(id: String = "cat.gpu.synthetic", version: String = "v1", region: String? = "us-east",
                  currency: String = "USD", at: String = "2026-12-16T00:00:00Z", cutoff: String? = nil) throws -> RateSelectionRequest {
            try RateSelectionRequest(catalogItemID: id, catalogItemVersion: version, meter: .gpuHour, region: region,
                                     currency: currency, evaluatedAt: at, evidenceCheckedOnOrAfter: cutoff)
        }
        XCTAssertNoThrow(try make())
        XCTAssertThrowsError(try make(id: "Cat")) { XCTAssertEqual($0 as? RateSelectionRequest.ValidationError, .invalidCatalogItemID) }
        XCTAssertThrowsError(try make(version: "")) { XCTAssertEqual($0 as? RateSelectionRequest.ValidationError, .emptyCatalogItemVersion) }
        XCTAssertThrowsError(try make(region: "")) { XCTAssertEqual($0 as? RateSelectionRequest.ValidationError, .emptyRegion) }
        for currency in ["usd", "US", "USDT", ""] {
            XCTAssertThrowsError(try make(currency: currency)) { XCTAssertEqual($0 as? RateSelectionRequest.ValidationError, .invalidCurrency) }
        }
        for at in ["2026-12-16", "2026-02-30T00:00:00Z", "2026-12-16T00:00:00", "now"] {
            XCTAssertThrowsError(try make(at: at)) { XCTAssertEqual($0 as? RateSelectionRequest.ValidationError, .invalidEvaluationTime) }
        }
        XCTAssertThrowsError(try make(cutoff: "yesterday")) { XCTAssertEqual($0 as? RateSelectionRequest.ValidationError, .invalidEvidenceCutoff) }
    }

    func testInstantComparisonUsesExactIntegerArithmetic() throws {
        func instant(_ text: String) throws -> ContractInstant { try XCTUnwrap(ContractInstant(text), text) }
        XCTAssertEqual(try instant("2026-10-01T00:00:00Z"), try instant("2026-09-30T20:00:00-04:00"))
        XCTAssertEqual(try instant("2026-10-01T00:00:00.500Z"), try instant("2026-10-01T00:00:00.5z"))
        XCTAssertLessThan(try instant("2026-10-01T00:00:00.4999999999Z"), try instant("2026-10-01T00:00:00.5Z"))
        XCTAssertLessThan(try instant("2026-10-01T00:00:00Z"), try instant("2026-10-01T00:00:00.000000000001Z"))
        XCTAssertLessThan(try instant("2028-02-28T23:59:59Z"), try instant("2028-02-29T00:00:00Z"))
        XCTAssertEqual(try instant("2028-03-01T00:00:00+00:00").seconds - (try instant("2028-02-28T00:00:00Z")).seconds, 2 * 86400)
        XCTAssertEqual(try instant("1970-01-01T00:00:00Z").seconds, 0)
        XCTAssertEqual(try instant("0001-01-01T00:00:00Z").seconds, -62_135_596_800)
        XCTAssertNil(ContractInstant("2027-02-29T00:00:00Z"))
        XCTAssertNil(ContractInstant("2026-10-01T00:00:00"))
    }
}
