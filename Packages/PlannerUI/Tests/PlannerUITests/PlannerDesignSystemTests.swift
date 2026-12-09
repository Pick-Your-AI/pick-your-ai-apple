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
}
