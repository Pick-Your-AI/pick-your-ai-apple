import Foundation
import XCTest
@testable import PlannerCore

/// Apple #77: worked usage scenarios with exact decimal arithmetic, explicit
/// rounding and uncovered lines kept out of totals. The shared vectors are
/// produced by an independent Python reference (tools/conformance/scenario_cost_vectors.py).
final class UsageScenarioCostTests: XCTestCase {
    private func vectors() throws -> [[String: Any]] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "scenario-cost-vectors", withExtension: "json"))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try XCTUnwrap(root["cases"] as? [[String: Any]])
    }

    private func fixturePricebook() throws -> Pricebook {
        try Pricebook.decode(Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "pricebook", withExtension: "json"))))
    }

    private func scenario(_ object: [String: Any]) throws -> UsageScenario {
        let lines = try XCTUnwrap(object["lines"] as? [[String: Any]]).map { line -> UsageScenarioLine in
            UsageScenarioLine(
                id: try XCTUnwrap(line["id"] as? String),
                selectionID: try XCTUnwrap(line["selection_id"] as? String),
                priceRateID: line["price_rate_id"] as? String,
                meter: try XCTUnwrap(PriceMeter(rawValue: XCTUnwrap(line["meter"] as? String))),
                quantity: try ContractDecimal(XCTUnwrap(line["quantity"] as? String)),
                unit: try XCTUnwrap(UsageQuantityUnit(rawValue: XCTUnwrap(line["unit"] as? String))),
                basis: try XCTUnwrap(UsagePeriodBasis(rawValue: XCTUnwrap(line["basis"] as? String))),
                assumptions: try XCTUnwrap(line["assumptions"] as? [String]))
        }
        return try UsageScenario(
            id: XCTUnwrap(object["id"] as? String), buildID: XCTUnwrap(object["build_id"] as? String),
            buildRevision: XCTUnwrap(object["build_revision"] as? Int),
            pricebookID: XCTUnwrap(object["pricebook_id"] as? String),
            periodDays: XCTUnwrap(object["period_days"] as? Int), currency: XCTUnwrap(object["currency"] as? String),
            region: object["region"] as? String, evaluatedAt: XCTUnwrap(object["evaluated_at"] as? String),
            lines: lines, unpricedSelectionIDs: XCTUnwrap(object["unpriced_selection_ids"] as? [String]))
    }

    private func label(_ error: Error) -> String {
        switch error as? UsageScenarioError {
        case .unitDoesNotMatchMeter(_)?: return "unit_does_not_match_meter"
        case .perDayBasisNotSupported(_)?: return "per_day_basis_not_supported"
        case .quantityNotRepresentable(_)?: return "quantity_not_representable"
        case .duplicateLineID(_)?: return "duplicate_line_id"
        case .pricebookMismatch?: return "pricebook_mismatch"
        case .invalidRoundingScale?: return "invalid_rounding_scale"
        default: return "\(error)"
        }
    }

    private func label(_ assessment: BudgetAssessment) -> String {
        switch assessment {
        case .satisfied: return "satisfied"
        case .exceeded: return "exceeded"
        case .unknown(let reason): return "unknown:\(reason)"
        }
    }

    private func label(_ applicability: RateApplicability) -> String {
        switch applicability {
        case .current: return "current"
        case .expired: return "expired"
        case .unknown: return "unknown"
        }
    }

    private func money(_ amount: String, _ currency: String = "USD") throws -> ContractMoney {
        try ContractMoney(amount: ContractDecimal(amount), currency: currency)
    }

    private func check(_ estimate: ScenarioCostEstimate, _ expected: [String: Any], _ name: String) throws {
        let priced = try XCTUnwrap(expected["priced"] as? [[String: Any]], name)
        XCTAssertEqual(estimate.pricedLines.count, priced.count, name)
        for (line, want) in zip(estimate.pricedLines, priced) {
            XCTAssertEqual(line.usageLineID, want["id"] as? String, name)
            XCTAssertEqual(line.selectionID, want["selection_id"] as? String, name)
            XCTAssertEqual(line.priceRateID, want["price_rate_id"] as? String, name)
            XCTAssertEqual(line.meter.rawValue, want["meter"] as? String, name)
            XCTAssertEqual(line.quantity.rawValue, want["quantity"] as? String, name)
            XCTAssertEqual(line.unitPrice.amount.rawValue, want["unit_price"] as? String, name)
            XCTAssertEqual(line.exactAmount, want["exact_amount"] as? String, name)
            XCTAssertEqual(line.amount.amount.rawValue, want["amount"] as? String, name)
            XCTAssertEqual(line.amount.currency, estimate.scenario.currency, name)
            XCTAssertEqual(line.assumptions, want["assumptions"] as? [String], name)
            XCTAssertEqual(line.derivation, want["derivation"] as? [String], name)
            XCTAssertEqual(line.rateConditions, want["rate_conditions"] as? [String], name)
        }
        let uncovered = try XCTUnwrap(expected["uncovered"] as? [[String: Any]], name)
        XCTAssertEqual(estimate.uncoveredLines.count, uncovered.count, name)
        for (line, want) in zip(estimate.uncoveredLines, uncovered) {
            XCTAssertEqual(line.usageLineID, want["id"] as? String, name)
            XCTAssertEqual(line.selectionID, want["selection_id"] as? String, name)
            XCTAssertEqual(line.reason.rawValue, want["reason"] as? String, name)
        }
        XCTAssertEqual(estimate.coverage.rawValue, expected["coverage"] as? String, name)
        XCTAssertEqual(estimate.coveredSubtotal?.amount.rawValue, expected["covered_subtotal"] as? String, name)
        XCTAssertEqual(estimate.total?.amount.rawValue, expected["total"] as? String, name)
        XCTAssertEqual(estimate.unpricedSelectionIDs, expected["unpriced_selection_ids"] as? [String], name)
        XCTAssertEqual(estimate.unsupportedMeters, expected["unsupported_meters"] as? [String], name)
        XCTAssertEqual(label(estimate.rateApplicability), expected["rate_applicability"] as? String, name)
        let summary = try estimate.costSummary()
        for budget in try XCTUnwrap(expected["budgets"] as? [[String: Any]], name) {
            let limit = try money(XCTUnwrap(budget["limit"] as? String), estimate.scenario.currency)
            let verdict = summary.assessMonthlyBudget(limit, currentBuildID: estimate.scenario.buildID,
                                                      currentBuildRevision: estimate.scenario.buildRevision)
            XCTAssertEqual(label(verdict), budget["assessment"] as? String, "\(name) at \(limit.amount.rawValue)")
        }
    }

    func testSharedVectorsMatchTheIndependentPythonReference() throws {
        let cases = try vectors()
        XCTAssertEqual(cases.count, 29)
        var errors = 0
        for vector in cases {
            let name = vector["name"] as? String ?? "unnamed vector"
            let book = try Pricebook.decode(JSONSerialization.data(withJSONObject: XCTUnwrap(vector["pricebook"])))
            let roundingObject = try XCTUnwrap(vector["rounding"] as? [String: Any], name)
            do {
                let rounding = try ScenarioRounding(
                    scale: XCTUnwrap(roundingObject["scale"] as? Int),
                    mode: XCTUnwrap(ScenarioRounding.Mode(rawValue: XCTUnwrap(roundingObject["mode"] as? String))))
                let estimate = try ScenarioCostEstimate.calculate(
                    scenario(XCTUnwrap(vector["scenario"] as? [String: Any])), pricebook: book, rounding: rounding)
                guard let expected = vector["expected"] as? [String: Any] else {
                    XCTFail("\(name): expected \(vector["expected_error"] ?? "an error")")
                    continue
                }
                try check(estimate, expected, name)
            } catch {
                XCTAssertEqual(label(error), vector["expected_error"] as? String, name)
                errors += 1
            }
        }
        XCTAssertEqual(errors, 6)
    }

    func testCanonicalResearchExampleIsReproducedLineByLine() throws {
        let scenario = try UsageScenario(
            id: "scenario.fixture.1", buildID: "build.fixture.1", buildRevision: 1, pricebookID: "prices.fixture.1",
            periodDays: 30, currency: "USD", region: "us-east-fixture", evaluatedAt: "2026-10-16T09:00:00Z",
            lines: [
                UsageScenarioLine(id: "line.compute_profile.fixture", selectionID: "sel_compute_profile",
                                  priceRateID: "rate.compute_profile.fixture", meter: .gpuHour,
                                  quantity: try ContractDecimal("24"), unit: .gpuHours, basis: .perDay),
                UsageScenarioLine(id: "line.storage.fixture", selectionID: "sel_storage",
                                  priceRateID: "rate.storage.fixture", meter: .storageGBMonth,
                                  quantity: try ContractDecimal("50"), unit: .gigabyteMonths)
            ])
        let estimate = try ScenarioCostEstimate.calculate(scenario, pricebook: fixturePricebook(),
                                                          rounding: ScenarioRounding(scale: 2, mode: .halfEven))
        // Values from the frozen research cost-estimate example at the pinned revision.
        XCTAssertEqual(estimate.pricedLines.map(\.quantity.rawValue), ["720", "50"])
        XCTAssertEqual(estimate.pricedLines.map(\.amount.amount.rawValue), ["576.00", "2.50"])
        XCTAssertEqual(estimate.coveredSubtotal, try money("578.50"))
        XCTAssertEqual(estimate.total, try money("578.50"))
        XCTAssertEqual(estimate.coverage, .complete)
        XCTAssertEqual(estimate.pricedLines[0].verificationStatus, .estimated)
    }

    func testMissingRateRecoveryRestoresTheCompleteTotal() throws {
        func scenario(rate: String?) throws -> UsageScenario {
            try UsageScenario(
                id: "scenario.recovery", buildID: "build.fixture.1", buildRevision: 1, pricebookID: "prices.fixture.1",
                periodDays: 30, currency: "USD", evaluatedAt: "2026-10-17T00:00:00Z",
                lines: [
                    UsageScenarioLine(id: "line.gpu", selectionID: "sel_compute_profile", priceRateID: rate,
                                      meter: .gpuHour, quantity: try ContractDecimal("720"), unit: .gpuHours),
                    UsageScenarioLine(id: "line.storage", selectionID: "sel_storage", priceRateID: "rate.storage.fixture",
                                      meter: .storageGBMonth, quantity: try ContractDecimal("50"), unit: .gigabyteMonths)
                ])
        }
        let rounding = try ScenarioRounding(scale: 2, mode: .halfEven)
        let limit = try money("100")
        let failed = try ScenarioCostEstimate.calculate(scenario(rate: nil), pricebook: fixturePricebook(), rounding: rounding)
        XCTAssertEqual(failed.coveredSubtotal, try money("2.50"))
        XCTAssertNil(failed.total)
        XCTAssertEqual(failed.coverage, .partial)
        XCTAssertEqual(try failed.costSummary().assessMonthlyBudget(limit, currentBuildID: "build.fixture.1", currentBuildRevision: 1),
                       .unknown(.incompleteCoverage))
        let recovered = try ScenarioCostEstimate.calculate(scenario(rate: "rate.compute_profile.fixture"),
                                                           pricebook: fixturePricebook(), rounding: rounding)
        XCTAssertEqual(recovered.total, try money("578.50"))
        XCTAssertEqual(try recovered.costSummary().assessMonthlyBudget(limit, currentBuildID: "build.fixture.1", currentBuildRevision: 1),
                       .exceeded)
        // A newer build revision makes the same estimate stale rather than satisfied.
        XCTAssertEqual(try recovered.costSummary().assessMonthlyBudget(try money("1000"), currentBuildID: "build.fixture.1",
                                                                     currentBuildRevision: 2), .unknown(.staleBuild))
    }

    func testExactDecimalArithmeticCarriesAndRoundsWithoutFloatingPoint() throws {
        func value(_ text: String) throws -> ScenarioDecimal { ScenarioDecimal(try ContractDecimal(text)) }
        XCTAssertEqual(try (value("0.1") * value("3")).canonicalText, "0.3")
        XCTAssertEqual(try (value("0.1") * value("0.2")).canonicalText, "0.02")
        XCTAssertEqual(try (value("999.999") + value("0.001")).canonicalText, "1000")
        XCTAssertEqual(try (value("999.999") + value("0.001")).fixedText, "1000.000")
        XCTAssertEqual(try (value("0") * value("12.5")).canonicalText, "0")
        XCTAssertEqual(try value("9.995").rounded(toScale: 2, mode: .halfUp).fixedText, "10.00")
        XCTAssertEqual(try value("9.995").rounded(toScale: 2, mode: .halfEven).fixedText, "10.00")
        XCTAssertEqual(try value("0.005").rounded(toScale: 2, mode: .halfEven).fixedText, "0.00")
        XCTAssertEqual(try value("0.015").rounded(toScale: 2, mode: .halfEven).fixedText, "0.02")
        XCTAssertEqual(try value("0.0050000000001").rounded(toScale: 2, mode: .halfEven).fixedText, "0.01")
        XCTAssertEqual(try value("0.000000000001").rounded(toScale: 0, mode: .up).fixedText, "1")
        XCTAssertEqual(try value("0.999999999999").rounded(toScale: 0, mode: .down).fixedText, "0")
        XCTAssertEqual(try value("7").rounded(toScale: 3, mode: .down).fixedText, "7.000")
        XCTAssertEqual(try value("1500000").shifted(right: 6).canonicalText, "1.5")
        XCTAssertEqual(try value("1").shifted(right: 18).significantScale, 18)
        let huge = try value("99999999999999999999999999999999999999.999999999999")
        XCTAssertEqual((huge + huge).canonicalText, "199999999999999999999999999999999999999.999999999998")
        XCTAssertThrowsError(try ScenarioRounding(scale: 13, mode: .halfEven))
        XCTAssertThrowsError(try ScenarioRounding(scale: -1, mode: .halfEven))
    }

    func testContractInstantsCompareAcrossOffsetsAndFractions() throws {
        func instant(_ text: String) throws -> ContractInstant { try XCTUnwrap(ContractInstant(text), text) }
        XCTAssertEqual(try instant("1970-01-01T00:00:00Z").seconds, 0)
        XCTAssertEqual(try instant("0001-01-01T00:00:00Z").seconds, -62_135_596_800)
        XCTAssertEqual(try instant("2026-12-01T00:00:00Z"), try instant("2026-12-01T05:00:00+05:00"))
        XCTAssertEqual(try instant("2026-12-01T00:00:00Z"), try instant("2026-11-30T19:00:00-05:00"))
        XCTAssertEqual(try instant("2026-12-01T00:00:00.10Z"), try instant("2026-12-01T00:00:00.1Z"))
        XCTAssertLessThan(try instant("2026-12-01T00:00:00.09Z"), try instant("2026-12-01T00:00:00.1Z"))
        XCTAssertLessThan(try instant("2026-12-01T00:00:00Z"), try instant("2026-12-01T00:00:00.000000000001Z"))
        XCTAssertLessThan(try instant("2024-02-29T23:59:59Z"), try instant("2024-03-01T00:00:00Z"))
        XCTAssertNil(ContractInstant("2026-02-29T00:00:00Z"))
        XCTAssertNil(ContractInstant("2026-12-01 00:00:00Z"))
    }

    func testScenarioRejectsInvalidIdentityRevisionPeriodCurrencyAndTimestamp() throws {
        func make(id: String = "scenario.x", revision: Int = 1, period: Int = 30, currency: String = "USD",
                  at: String = "2026-12-01T00:00:00Z", selection: String = "sel.x") throws -> UsageScenario {
            try UsageScenario(id: id, buildID: "build.x", buildRevision: revision, pricebookID: "prices.x",
                              periodDays: period, currency: currency, evaluatedAt: at,
                              lines: [UsageScenarioLine(id: "line.x", selectionID: selection, priceRateID: "rate.x",
                                                        meter: .request, quantity: try ContractDecimal("1"), unit: .requests)])
        }
        XCTAssertNoThrow(try make())
        XCTAssertThrowsError(try make(id: "")) { XCTAssertEqual($0 as? UsageScenarioError, .invalidIdentity) }
        XCTAssertThrowsError(try make(selection: "")) { XCTAssertEqual($0 as? UsageScenarioError, .invalidIdentity) }
        XCTAssertThrowsError(try make(revision: 0)) { XCTAssertEqual($0 as? UsageScenarioError, .invalidRevision) }
        XCTAssertThrowsError(try make(period: 0)) { XCTAssertEqual($0 as? UsageScenarioError, .invalidPeriod) }
        XCTAssertThrowsError(try make(currency: "usd")) { XCTAssertEqual($0 as? UsageScenarioError, .invalidCurrency) }
        XCTAssertThrowsError(try make(at: "yesterday")) { XCTAssertEqual($0 as? UsageScenarioError, .invalidTimestamp) }
    }

    func testEveryMeterHasAnExplicitUnitOrStaysUnsupported() {
        for meter in PriceMeter.allCases {
            let units = UsageQuantityUnit.allCases.filter { meter.scenarioShift(for: $0) != nil }
            XCTAssertEqual(meter.isScenarioSupported, !units.isEmpty, meter.rawValue)
        }
        XCTAssertEqual(PriceMeter.inputTokens1M.scenarioShift(for: .tokens), 6)
        XCTAssertEqual(PriceMeter.inputTokens1M.scenarioShift(for: .millionTokens), 0)
        XCTAssertNil(PriceMeter.gpuHour.scenarioShift(for: .cpuHours))
    }
}
