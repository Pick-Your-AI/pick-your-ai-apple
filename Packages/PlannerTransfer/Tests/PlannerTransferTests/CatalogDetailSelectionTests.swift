import Foundation
import XCTest
@testable import PlannerTransfer

final class CatalogDetailSelectionTests: XCTestCase {
    private func report(_ kind: CatalogKind, changing update: (inout [String: JSONValue]) -> Void = { _ in })
        throws -> CatalogDetailEvidenceReport {
        try CatalogDetailEvidenceReport(details: CatalogItemDetails(item: CatalogDetailFixtures.item(kind, changing: update)))
    }

    func testAddRequiresAcknowledgingEveryShownLimitation() throws {
        let shown = try report(.model)
        XCTAssertEqual(CatalogDetailSelectionPolicy.prepare(.add, report: shown, acknowledging: []),
                       .failure(.limitationsNotAcknowledged([.noSourceAddress])))
        let intent = try CatalogDetailSelectionPolicy.prepare(.add, report: shown, acknowledging: [.noSourceAddress]).get()
        XCTAssertEqual(intent.action, .add)
        XCTAssertEqual(intent.candidate, try CatalogSelectionReference(kind: .model, itemID: "cat.model.fixture",
                                                                       itemVersion: "2026.10-demo"))
        XCTAssertEqual(intent.acknowledgedLimitations, [.noSourceAddress])
        // Preparing an intent changes nothing about the shown record.
        XCTAssertEqual(shown.details.item, try CatalogDetailFixtures.item(.model))
    }

    func testReplaceKeepsTheKindAndRefusesTheAlreadySelectedRecord() throws {
        let shown = try report(.model)
        let sameRecord = try CatalogSelectionReference(kind: .model, itemID: "cat.model.fixture", itemVersion: "2026.10-demo")
        let olderVersion = try CatalogSelectionReference(kind: .model, itemID: "cat.model.fixture", itemVersion: "2026.09-demo")
        let otherKind = try CatalogSelectionReference(kind: .embeddingModel, itemID: "cat.embedding_model.fixture",
                                                      itemVersion: "2026.10-demo")
        XCTAssertEqual(CatalogDetailSelectionPolicy.prepare(.replace(existing: sameRecord), report: shown,
                                                            acknowledging: [.noSourceAddress]),
                       .failure(.alreadySelected))
        XCTAssertEqual(CatalogDetailSelectionPolicy.prepare(.replace(existing: otherKind), report: shown,
                                                            acknowledging: [.noSourceAddress]),
                       .failure(.kindMismatch(expected: .embeddingModel, shown: .model)))
        let intent = try CatalogDetailSelectionPolicy.prepare(.replace(existing: olderVersion), report: shown,
                                                              acknowledging: [.noSourceAddress]).get()
        XCTAssertEqual(intent.action, .replace(existing: olderVersion))
        XCTAssertEqual(intent.candidate.itemVersion, "2026.10-demo")
    }

    func testRetiredItemsCannotBeChosenAndDeprecatedOnesNeedAcknowledgement() throws {
        let retired = try report(.tool) { $0["status"] = .string("retired") }
        XCTAssertEqual(CatalogDetailSelectionPolicy.prepare(.add, report: retired,
                                                            acknowledging: retired.limitations),
                       .failure(.retired))
        let deprecated = try report(.tool) { $0["status"] = .string("deprecated") }
        XCTAssertEqual(CatalogDetailSelectionPolicy.prepare(.add, report: deprecated, acknowledging: [.noSourceAddress]),
                       .failure(.limitationsNotAcknowledged([.lifecycle("deprecated")])))
        XCTAssertNoThrow(try CatalogDetailSelectionPolicy.prepare(
            .add, report: deprecated, acknowledging: [.noSourceAddress, .lifecycle("deprecated")]).get())
    }

    func testSelectionReferencesCompareExactBytes() throws {
        XCTAssertThrowsError(try CatalogSelectionReference(kind: .model, itemID: "", itemVersion: "1"))
        XCTAssertThrowsError(try CatalogSelectionReference(kind: .model, itemID: "cat.model.fixture", itemVersion: ""))
        let composed = try CatalogSelectionReference(kind: .model, itemID: "cat.model.fixture", itemVersion: "caf\u{E9}")
        let decomposed = try CatalogSelectionReference(kind: .model, itemID: "cat.model.fixture", itemVersion: "cafe\u{301}")
        XCTAssertNotEqual(composed, decomposed)
    }
}
