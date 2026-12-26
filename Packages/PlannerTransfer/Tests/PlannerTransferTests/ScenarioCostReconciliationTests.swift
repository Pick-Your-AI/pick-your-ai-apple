import Foundation
import PlannerCore
import XCTest
@testable import PlannerTransfer

/// Apple #77: a worked usage scenario must reconcile line by line with the
/// canonical cost-estimate record, and every disagreement must be named.
final class ScenarioCostReconciliationTests: XCTestCase {
    private typealias Mutation = (path: [String], value: JSONValue?)
    private let fixtureAssumption = "FIXTURE ONLY: usage and pricing are illustrative."

    private func fixture(_ name: String) throws -> JSONValue {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json"))
        var parser = try JSONParser(Data(contentsOf: url))
        return try parser.parse()
    }

    private func replacing(_ value: JSONValue, path: ArraySlice<String>, with replacement: JSONValue?) throws -> JSONValue {
        guard let key = path.first else { return try XCTUnwrap(replacement) }
        if var object = value.object {
            if path.count == 1 { object[key] = replacement }
            else { object[key] = try replacing(XCTUnwrap(object[key]), path: path.dropFirst(), with: replacement) }
            return .object(object)
        }
        var array = try XCTUnwrap(value.array)
        let index = try XCTUnwrap(Int(key))
        guard array.indices.contains(index) else { throw TransferError.malformed }
        array[index] = try replacing(array[index], path: path.dropFirst(), with: replacement)
        return .array(array)
    }

    private func input(_ name: String, _ changes: [Mutation] = []) throws -> Data {
        var value = try fixture(name)
        for change in changes { value = try replacing(value, path: change.path[...], with: change.value) }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }

    private func record(_ changes: [Mutation] = []) throws -> CostEstimateRecord {
        try CostEstimateRecord.decode(input("cost-estimate", changes))
    }

    private func estimate(storageRate: String? = "rate.storage.fixture",
                          storageQuantity: String = "50",
                          assumption: String? = nil,
                          revision: Int = 1) throws -> ScenarioCostEstimate {
        let assumptions = [assumption ?? fixtureAssumption]
        let scenario = try UsageScenario(
            id: "scenario.fixture.1", buildID: "build.fixture.1", buildRevision: revision,
            pricebookID: "prices.fixture.1", periodDays: 30, currency: "USD", region: "us-east-fixture",
            evaluatedAt: "2026-10-16T09:00:00Z",
            lines: [
                UsageScenarioLine(id: "line.compute_profile.fixture", selectionID: "sel_compute_profile",
                                  priceRateID: "rate.compute_profile.fixture", meter: .gpuHour,
                                  quantity: try ContractDecimal("24"), unit: .gpuHours, basis: .perDay,
                                  assumptions: assumptions),
                UsageScenarioLine(id: "line.storage.fixture", selectionID: "sel_storage",
                                  priceRateID: storageRate, meter: .storageGBMonth,
                                  quantity: try ContractDecimal(storageQuantity), unit: .gigabyteMonths,
                                  assumptions: assumptions)
            ])
        let book = try Pricebook.decode(input("pricebook"))
        return try ScenarioCostEstimate.calculate(scenario, pricebook: book,
                                                  rounding: ScenarioRounding(scale: 2, mode: .halfEven))
    }

    func testCanonicalExampleReconcilesWithNoDifferences() throws {
        XCTAssertEqual(ScenarioCostReconciliation.reconcile(try estimate(), against: try record()), [])
    }

    func testEquivalentDecimalSpellingsAreNotDifferences() throws {
        let respelled = try record([
            (["line_items", "0", "quantity"], .string("720.000")),
            (["line_items", "0", "amount", "amount"], .string("576")),
            (["subtotal", "amount"], .string("578.5")),
            (["total", "amount"], .string("578.500"))
        ])
        XCTAssertEqual(ScenarioCostReconciliation.reconcile(try estimate(), against: respelled), [])
    }

    func testLineDisagreementsAreNamedPerLine() throws {
        let changed = try record([
            (["line_items", "0", "selection_id"], .string("sel_other")),
            (["line_items", "0", "price_rate_id"], .string("rate.other.fixture")),
            (["line_items", "0", "meter"], .string("cpu_hour")),
            (["line_items", "0", "quantity"], .string("721")),
            (["line_items", "0", "unit_price", "amount"], .string("0.81")),
            (["line_items", "1", "assumptions"], .array([.string("Different wording.")]))
        ])
        let differences = ScenarioCostReconciliation.reconcile(try estimate(), against: changed)
        let line = "line.compute_profile.fixture"
        for expected: ScenarioReconciliationDifference in [
            .selectionDiffers(line), .priceRateDiffers(line), .meterDiffers(line),
            .quantityDiffers(line), .unitPriceDiffers(line),
            .assumptionMissing(lineID: "line.storage.fixture", assumption: fixtureAssumption)
        ] {
            XCTAssertTrue(differences.contains(expected), "missing \(expected) in \(differences)")
        }
        XCTAssertFalse(differences.contains(.amountDiffers(line)))
    }

    func testRoundedAmountAndTotalsDisagreementsAreNamed() throws {
        // A one-cent rounding disagreement on one line also breaks the record's own sum.
        let changed = try record([(["line_items", "1", "amount", "amount"], .string("2.51"))])
        let differences = ScenarioCostReconciliation.reconcile(try estimate(), against: changed)
        XCTAssertTrue(differences.contains(.amountDiffers("line.storage.fixture")))
        XCTAssertTrue(differences.contains(.recordLinesDoNotSumToSubtotal))
        XCTAssertFalse(differences.contains(.subtotalDiffers))

        let total = try record([(["total", "amount"], .string("578.51"))])
        XCTAssertEqual(ScenarioCostReconciliation.reconcile(try estimate(), against: total),
                       [.recordSubtotalPlusTaxDiffersFromTotal])
    }

    func testHeaderDisagreementsAreNamed() throws {
        let changed = try record([
            (["build_id"], .string("build.other.1")),
            (["pricebook_id"], .string("prices.other.1")),
            (["period_days"], .number(31))
        ])
        let differences = ScenarioCostReconciliation.reconcile(try estimate(revision: 2), against: changed)
        for expected: ScenarioReconciliationDifference in [
            .buildIDDiffers, .buildRevisionDiffers, .pricebookIDDiffers, .periodDaysDiffers
        ] {
            XCTAssertTrue(differences.contains(expected), "missing \(expected) in \(differences)")
        }
    }

    func testUncoveredScenarioLineIsNeverSilentlyPricedByTheRecord() throws {
        // The scenario has no rate for storage, so it is partial with 576.00 covered.
        let partial = try estimate(storageRate: nil)
        XCTAssertEqual(partial.coverage, .partial)
        let differences = ScenarioCostReconciliation.reconcile(partial, against: try record())
        XCTAssertTrue(differences.contains(.uncoveredLinePricedByRecord("line.storage.fixture")))
        XCTAssertTrue(differences.contains(.subtotalDiffers))
        XCTAssertTrue(differences.contains(.coverageDiffers))
        XCTAssertTrue(differences.contains(.unpricedSelectionsDiffer))
    }

    func testMissingAndUnexpectedRecordLinesAreNamed() throws {
        let renamed = try record([(["line_items", "1", "id"], .string("line.extra.fixture"))])
        let differences = ScenarioCostReconciliation.reconcile(try estimate(), against: renamed)
        XCTAssertTrue(differences.contains(.recordLineMissing("line.storage.fixture")))
        XCTAssertTrue(differences.contains(.unexpectedRecordLine("line.extra.fixture")))
    }
}
