import Foundation
import XCTest
@testable import PlannerCore

final class LabeledIdentifierTests: XCTestCase {
    func testIdentityIgnoresTheDisplayLabel() {
        let english = LabeledIdentifier(id: PriceMeter.gpuHour.rawValue, label: "per GPU hour")
        let german = LabeledIdentifier(id: PriceMeter.gpuHour.rawValue, label: "pro GPU-Stunde")
        XCTAssertEqual(english, german)
        XCTAssertEqual(Set([english, german]).count, 1)
        XCTAssertEqual(english.id, "gpu_hour")
    }

    func testEqualLabelsNeverMergeDifferentIdentifiers() {
        let first = LabeledIdentifier(id: "request", label: "per request")
        let second = LabeledIdentifier(id: "agent_run", label: "per request")
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(Set([first, second]).count, 2)
    }

    func testALabelThatLooksLikeAnotherIdentifierStaysALabel() {
        let entry = LabeledIdentifier(id: "seat_month", label: "license_month")
        XCTAssertEqual(entry.id, "seat_month")
        XCTAssertNotEqual(entry, LabeledIdentifier(id: "license_month", label: "license_month"))
    }

    func testOrderFollowsTheLocaleCollationWithoutChangingIdentifiers() {
        let entries = [LabeledIdentifier(id: "z", label: "Zebra"),
                       LabeledIdentifier(id: "a-umlaut", label: "Ärlig"),
                       LabeledIdentifier(id: "a", label: "Apfel")]
        let german = LabeledIdentifier.localizedOrder(entries, locale: Locale(identifier: "de_DE"))
        XCTAssertEqual(german.map(\.id), ["a", "a-umlaut", "z"])
        // Swedish collates Ä after Z; only the order changes, never an identifier.
        let swedish = LabeledIdentifier.localizedOrder(entries, locale: Locale(identifier: "sv_SE"))
        XCTAssertEqual(swedish.map(\.id), ["a", "z", "a-umlaut"])
        XCTAssertEqual(Set(german.map(\.id)), Set(swedish.map(\.id)))
    }

    func testTiedLabelsKeepTheirOriginalRelativeOrder() {
        let entries = (0..<20).map { LabeledIdentifier(id: "id-\($0)", label: "Same label") }
        for identifier in ["en_US", "ar_EG", "de_DE"] {
            let ordered = LabeledIdentifier.localizedOrder(entries, locale: Locale(identifier: identifier))
            XCTAssertEqual(ordered.map(\.id), entries.map(\.id), identifier)
        }
    }

    func testLongAndRightToLeftLabelsArePreservedVerbatim() {
        let long = String(repeating: "Sehr lange Beschreibung ", count: 40)
        let arabic = "لكل مليون رمز إدخال"
        let entries = [LabeledIdentifier(id: 2, label: long), LabeledIdentifier(id: 1, label: arabic)]
        let ordered = LabeledIdentifier.localizedOrder(entries, locale: Locale(identifier: "ar"))
        XCTAssertEqual(Set(ordered.map(\.label)), [long, arabic])
        XCTAssertEqual(Set(ordered.map(\.id)), [1, 2])
    }
}
