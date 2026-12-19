import Foundation
import XCTest
@testable import PlannerTransfer

/// Fictional catalog records adapted from the bundled synthetic fixture.
enum CatalogDetailFixtures {
    static func items() throws -> [CatalogItem] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "catalog", withExtension: "json"))
        var parser = try JSONParser(Data(contentsOf: url))
        let values = try XCTUnwrap(parser.parse().object?["items"]?.array)
        return try values.map { try CatalogItem.decode(JSONEncoder().encode($0)) }
    }

    static func item(_ kind: CatalogKind, changing update: (inout [String: JSONValue]) -> Void = { _ in }) throws -> CatalogItem {
        var value = try XCTUnwrap(items().first { $0.kind == kind }?.value.object)
        update(&value)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try CatalogItem.decode(encoder.encode(JSONValue.object(value)))
    }

    static func setSpec(_ value: inout [String: JSONValue], _ key: String, _ field: JSONValue?) {
        var spec = value["spec"]!.object!
        spec[key] = field
        value["spec"] = .object(spec)
    }

    static func date(_ text: String) throws -> Date {
        try XCTUnwrap(CatalogDetailEvidenceReport.parseTimestamp(text))
    }
}

final class CatalogDetailEvidenceTests: XCTestCase {
    private func claim(_ name: String, _ section: CatalogClaimSection,
                       in report: CatalogDetailEvidenceReport) throws -> CatalogMaterialClaim {
        try XCTUnwrap(report.claims.first { $0.name == name && $0.section == section })
    }

    func testEveryMaterialClaimOfEveryKindHasEvidenceOrAnExplicitGap() throws {
        let items = try CatalogDetailFixtures.items()
        XCTAssertEqual(items.count, 29)
        for item in items {
            let details = try CatalogItemDetails(item: item)
            let report = CatalogDetailEvidenceReport(details: details)
            XCTAssertTrue(report.everyClaimHasEvidenceOrGap, item.id)
            XCTAssertEqual(report.claims.count, details.specifications.count + details.license.count + 2)
            XCTAssertEqual(report.claims.filter { $0.section == .specification }.map(\.name),
                           details.specifications.map(\.name))
            for claim in report.claims {
                switch claim.evidence {
                case .gap:
                    XCTAssertTrue(claim.limitations.isEmpty, claim.name)
                case .declared(let grade, let sources):
                    // The synthetic fixture declares its facts as user supplied.
                    XCTAssertEqual(grade, .userSupplied)
                    XCTAssertEqual(sources, Array(details.provenance.indices))
                    XCTAssertTrue(claim.limitations.contains(.sourceNotFieldSpecific))
                }
            }
            XCTAssertEqual(report.limitations, [.sourceNotFieldSpecific, .noSourceAddress])
            XCTAssertTrue(report.variants.isEmpty)
            XCTAssertTrue(report.contradictedFields.isEmpty)
        }
    }

    func testUnknownMissingAndEmptyValuesBecomeGapsWithoutAGrade() throws {
        let provider = try CatalogDetailEvidenceReport(details: CatalogItemDetails(item: CatalogDetailFixtures.item(.modelProvider) { value in
            CatalogDetailFixtures.setSpec(&value, "supported_regions", .array([.string("eu-test"), .string("unknown")]))
            CatalogDetailFixtures.setSpec(&value, "supports_fine_tuning", nil)
            value["license"] = .object(["spdx_id": .string(""), "commercial_use_allowed": .bool(false)])
            value["billing_class"] = .string("unknown")
        }))
        XCTAssertEqual(try claim("supported_regions", .specification, in: provider).evidence, .gap(.partlyUnknown))
        XCTAssertEqual(try claim("supports_fine_tuning", .specification, in: provider).evidence, .gap(.notDeclared))
        XCTAssertNil(try claim("supports_fine_tuning", .specification, in: provider).value)
        XCTAssertEqual(try claim("spdx_id", .license, in: provider).evidence, .gap(.emptyText))
        XCTAssertEqual(try claim("self_hosting_allowed", .license, in: provider).evidence, .gap(.notDeclared))
        // A declared false is a claim with evidence, not a gap.
        if case .declared = try claim("commercial_use_allowed", .license, in: provider).evidence {} else {
            XCTFail("declared false must keep its evidence")
        }
        XCTAssertEqual(try claim("billing_class", .billing, in: provider).evidence, .gap(.declaredUnknown))

        let accelerator = try CatalogDetailEvidenceReport(details: CatalogItemDetails(item: CatalogDetailFixtures.item(.accelerator) { value in
            CatalogDetailFixtures.setSpec(&value, "vendor", .string("unknown"))
        }))
        XCTAssertEqual(try claim("vendor", .specification, in: accelerator).evidence, .gap(.declaredUnknown))
        let deployment = try CatalogDetailEvidenceReport(details: CatalogItemDetails(item: CatalogDetailFixtures.item(.deploymentMode) { value in
            CatalogDetailFixtures.setSpec(&value, "allowed_regions", .array([]))
        }))
        XCTAssertEqual(try claim("allowed_regions", .specification, in: deployment).evidence, .gap(.emptyCollection))
    }

    /// Required #61 case: a stale, contradictory specification with an unsafe
    /// source address shows its limitations and offers no navigation.
    func testStaleContradictorySpecificationWithUnsafeSourceExposesEveryLimitation() throws {
        let shown = try CatalogDetailFixtures.item(.accelerator) { value in
            CatalogDetailFixtures.setSpec(&value, "vendor", .string("FICTIONAL Vendor A"))
            value["provenance"] = .array([
                .object(["source_uri": .string("javascript:alert(1)"), "checked_at": .string("2020-01-01T00:00:00Z"),
                         "verification_status": .string("verified")]),
                .object(["checked_at": .string("2021-06-01T12:00:00+02:00"),
                         "verification_status": .string("unverified")])
            ])
            value["updated_at"] = .string("2026-10-16T09:00:00Z")
        }
        let sameVersionElsewhere = try CatalogDetailFixtures.item(.accelerator) { value in
            CatalogDetailFixtures.setSpec(&value, "vendor", .string("FICTIONAL Vendor B"))
            value["updated_at"] = .string("2026-10-17T09:00:00Z")
        }
        let details = try CatalogItemDetails(item: shown)
        let policy = try CatalogEvidenceAgePolicy(asOf: CatalogDetailFixtures.date("2026-12-01T00:00:00Z"),
                                                  maximumAgeDays: 365)
        let report = CatalogDetailEvidenceReport(details: details, related: [sameVersionElsewhere], agePolicy: policy)

        XCTAssertEqual(report.limitations, [
            .sourceNotFieldSpecific,
            .evidencePredatesRecord(newestCheckedAt: "2021-06-01T12:00:00+02:00", updatedAt: "2026-10-16T09:00:00Z"),
            .evidenceOlderThanPolicy(newestCheckedAt: "2021-06-01T12:00:00+02:00", maximumAgeDays: 365),
            .conflictingDeclarations,
            .contradictoryRecord(otherUpdatedAt: "2026-10-17T09:00:00Z")
        ])
        XCTAssertEqual(report.contradictedFields, ["spec.vendor"])
        let vendor = try claim("vendor", .specification, in: report)
        XCTAssertEqual(vendor.value, .string("FICTIONAL Vendor A"))
        // The weaker of "verified" and "unverified" is shown; "verified" is never promoted.
        XCTAssertEqual(vendor.evidence, .declared(grade: .unverified, sourceIndices: [0, 1]))
        XCTAssertTrue(vendor.limitations.contains(.contradictoryRecord(otherUpdatedAt: "2026-10-17T09:00:00Z")))
        XCTAssertTrue(vendor.limitations.contains(.conflictingDeclarations))
        let other = try XCTUnwrap(report.claims.first { $0.section == .specification && $0.name != "vendor" })
        XCTAssertFalse(other.limitations.contains { if case .contradictoryRecord = $0 { true } else { false } })
        // The unsafe address stays inert and cannot be offered for navigation.
        XCTAssertEqual(details.provenance[0].sourceURI, "javascript:alert(1)")
        let allowlist = try CatalogSourceHostAllowlist(hosts: ["docs.example.org"])
        XCTAssertEqual(CatalogSourceLinkPolicy.assess(details.provenance[0].sourceURI, allowlist: allowlist),
                       .rejected(.notHTTPS))
        XCTAssertEqual(CatalogSourceLinkPolicy.assess(details.provenance[1].sourceURI, allowlist: allowlist),
                       .rejected(.missing))
        // Nothing was rewritten: the shown record is exactly the admitted one.
        XCTAssertEqual(report.details.item, shown)
    }

    func testFreshEvidenceWithinPolicyReportsNoAgeLimitation() throws {
        let item = try CatalogDetailFixtures.item(.model) { value in
            value["provenance"] = .array([.object(["source_uri": .string("https://docs.example.org/model"),
                                                    "checked_at": .string("2026-11-30T23:59:59.5Z"),
                                                    "verification_status": .string("verified")])])
            value["updated_at"] = .string("2026-11-30T23:00:00Z")
        }
        let policy = try CatalogEvidenceAgePolicy(asOf: CatalogDetailFixtures.date("2026-12-01T00:00:00Z"),
                                                  maximumAgeDays: 30)
        let report = try CatalogDetailEvidenceReport(details: CatalogItemDetails(item: item), agePolicy: policy)
        XCTAssertEqual(report.limitations, [.sourceNotFieldSpecific])
        let supplied = try XCTUnwrap(report.claims.first { $0.section == .specification && $0.value != nil })
        XCTAssertEqual(supplied.evidence, .declared(grade: .declaredVerified, sourceIndices: [0]))
        XCTAssertThrowsError(try CatalogEvidenceAgePolicy(asOf: Date(timeIntervalSince1970: 0), maximumAgeDays: 0))
    }

    func testVariantsListOtherVersionsOfTheSameItemOnly() throws {
        let shown = try CatalogDetailFixtures.item(.model)
        let older = try CatalogDetailFixtures.item(.model) { value in
            value["version"] = .string("2026.09-demo")
            value["updated_at"] = .string("2026-09-01T00:00:00Z")
            value["status"] = .string("deprecated")
        }
        let newer = try CatalogDetailFixtures.item(.model) { value in
            value["version"] = .string("2026.11-demo")
            value["updated_at"] = .string("2026-11-01T00:00:00-05:00")
        }
        let identical = try CatalogDetailFixtures.item(.model)
        let otherItem = try CatalogDetailFixtures.item(.model) { $0["id"] = .string("cat.model.other-fixture") }
        let report = try CatalogDetailEvidenceReport(details: CatalogItemDetails(item: shown),
                                                     related: [older, identical, otherItem, newer, older])
        XCTAssertEqual(report.variants.map(\.version), ["2026.11-demo", "2026.09-demo"])
        XCTAssertEqual(report.variants.map(\.status), ["active", "deprecated"])
        XCTAssertTrue(report.contradictedFields.isEmpty)
        XCTAssertEqual(report.limitations, [.sourceNotFieldSpecific, .noSourceAddress])
    }

    func testLifecycleStatusIsAClaimWithItsOwnLimitation() throws {
        let preview = try CatalogDetailEvidenceReport(details: CatalogItemDetails(item: CatalogDetailFixtures.item(.tool) { value in
            value["status"] = .string("preview")
        }))
        XCTAssertTrue(preview.limitations.contains(.lifecycle("preview")))
        let status = try claim("status", .lifecycle, in: preview)
        XCTAssertEqual(status.value, .string("preview"))
        XCTAssertTrue(status.limitations.contains(.lifecycle("preview")))
    }

    func testTimestampParsingIsExactAndRefusesInvalidInput() throws {
        XCTAssertEqual(try CatalogDetailFixtures.date("2026-10-16T09:00:00Z"),
                       try CatalogDetailFixtures.date("2026-10-16t04:00:00-05:00"))
        XCTAssertEqual(try CatalogDetailFixtures.date("2026-10-16T09:00:00.250z").timeIntervalSince(
            CatalogDetailFixtures.date("2026-10-16T09:00:00Z")), 0.25, accuracy: 0.000_1)
        for invalid in ["2026-02-30T00:00:00Z", "2026-10-16 09:00:00Z", "2026-10-16T24:00:00Z", "yesterday", ""] {
            XCTAssertNil(CatalogDetailEvidenceReport.parseTimestamp(invalid), invalid)
        }
    }
}
