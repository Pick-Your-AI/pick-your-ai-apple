import PlannerCore
import SwiftUI
import XCTest
@testable import PlannerUI

final class PlannerDesignSystemTests: XCTestCase {
    func testEveryStatusToneUsesDistinctGeometricSymbolSilhouette() {
        let symbols = PlannerStatusTone.allCases.map(\.symbolName)
        XCTAssertEqual(
            Set(symbols).count,
            PlannerStatusTone.allCases.count,
            "Every semantic status tone must have a distinct SF Symbol silhouette so Differentiate Without Color never collides."
        )
    }

    func testIncompleteUnknownAndIncompatibleNeverCollapseToVerifiedOrShareTone() {
        let incomplete = PlannerStatusTone.forRuleOutcome(.skipped)
        let unknownOutcome = PlannerStatusTone.forRuleOutcome(.unknown)
        let failedOutcome = PlannerStatusTone.forRuleOutcome(.fail)
        let unknownCompatibility = PlannerStatusTone.forCompatibility(.indeterminate)
        let unverifiedGrade = PlannerStatusTone.forDisplayGrade(.unverified)

        XCTAssertNotEqual(incomplete, .verified)
        XCTAssertNotEqual(unknownOutcome, .verified)
        XCTAssertNotEqual(unknownCompatibility, .verified)
        XCTAssertNotEqual(unverifiedGrade, .verified)

        XCTAssertNotEqual(incomplete, unknownOutcome)
        XCTAssertNotEqual(unknownOutcome, failedOutcome)
        XCTAssertNotEqual(incomplete, failedOutcome)
    }

    func testDisplayGradesAndReviewRequirementsPreserveConservativeEvidenceHierarchy() {
        XCTAssertEqual(PlannerStatusTone.forDisplayGrade(.independentlyVerified), .verified)
        XCTAssertEqual(PlannerStatusTone.forDisplayGrade(.sourceChecked), .checked)
        XCTAssertEqual(PlannerStatusTone.forDisplayGrade(.userSupplied), .incomplete)
        XCTAssertEqual(PlannerStatusTone.forDisplayGrade(.estimated), .unknown)
        XCTAssertEqual(PlannerStatusTone.forDisplayGrade(.unverified), .unknown)
        XCTAssertEqual(PlannerStatusTone.forDisplayGrade(.unavailable), .critical)

        XCTAssertEqual(PlannerStatusTone.forReviewRequirement(.newerVersionNotice), .checked)
        XCTAssertEqual(PlannerStatusTone.forReviewRequirement(.reviewSelectedEvidence), .warning)
        XCTAssertEqual(PlannerStatusTone.forReviewRequirement(.recheckRequired), .critical)
    }

    func testReduceMotionSuppressesNonEssentialAnimation() {
        XCTAssertNil(PlannerMotion.animation(.snappy, reduceMotion: true))
        XCTAssertNotNil(PlannerMotion.animation(.snappy, reduceMotion: false))
    }

    func testMinimumHitTargetMeetsAppleHIG44PointFloor() {
        XCTAssertGreaterThanOrEqual(PlannerMetrics.minimumHitTarget, 44)
    }

    func testBrandPaletteTokensMatchBrandKitV1() {
        XCTAssertEqual(PlannerBrandPalette.kitVersion, "1.0.0")
        XCTAssertEqual(PlannerBrandPalette.accent, .init(light: "#13775e", dark: "#69e5bd"))
        XCTAssertEqual(PlannerBrandPalette.surface, .init(light: "#ffffff", dark: "#101927"))
        XCTAssertEqual(PlannerBrandPalette.surfaceSecondary, .init(light: "#eaf0ef", dark: "#15202f"))
        XCTAssertEqual(PlannerBrandPalette.border, .init(light: "#cad9d7", dark: "#263441"))
        XCTAssertEqual(PlannerBrandPalette.statusPass, .init(light: "#0f5f45", dark: "#83eac0"))
        XCTAssertEqual(PlannerBrandPalette.statusInfo, .init(light: "#2b4f86", dark: "#91b8fa"))
        XCTAssertEqual(PlannerBrandPalette.statusSkipped, .init(light: "#52716e", dark: "#b9c7cd"))
        XCTAssertEqual(PlannerBrandPalette.statusUnknown, .init(light: "#7a4d13", dark: "#f8d09d"))
        XCTAssertEqual(PlannerBrandPalette.statusFail, .init(light: "#922f2a", dark: "#ffada6"))
        XCTAssertEqual(PlannerBrandPalette.statusSynthetic, .init(light: "#4b3a70", dark: "#cbb6f4"))
        for pair in PlannerBrandPalette.allPairs {
            XCTAssertNotNil(PlannerBrandPalette.rgbComponents(hex: pair.light))
            XCTAssertNotNil(PlannerBrandPalette.rgbComponents(hex: pair.dark))
        }
    }
}
