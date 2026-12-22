import Foundation
import XCTest
@testable import PlannerUI

final class DraftDiscardPolicyTests: XCTestCase {
    private enum SampleAction: Equatable {
        case close
        case createNew
        case open(UUID)
    }

    func testMakeRequestIgnoresBusyOrMissingSelectionAndNormalizesEmptyTitle() {
        let id = UUID()
        XCTAssertNil(
            DraftDiscardPolicy.makeRequest(
                selectedID: id,
                selectedTitle: "Notes",
                busy: true,
                action: SampleAction.close
            )
        )
        XCTAssertNil(
            DraftDiscardPolicy.makeRequest(
                selectedID: nil,
                selectedTitle: "Notes",
                busy: false,
                action: SampleAction.close
            )
        )
        let request = DraftDiscardPolicy.makeRequest(
            selectedID: id,
            selectedTitle: "",
            busy: false,
            action: SampleAction.createNew
        )
        XCTAssertEqual(
            request,
            PendingDiscardRequest(
                dirtyDraftID: id,
                dirtyDraftTitle: "Untitled draft",
                action: .createNew
            )
        )
    }

    func testResolveConfirmationClosesAndExecutesWhenSelectedMatchesDirtyDraft() {
        let dirtyID = UUID()
        let nextID = UUID()
        let request = PendingDiscardRequest(
            dirtyDraftID: dirtyID,
            dirtyDraftTitle: "Draft A",
            action: SampleAction.open(nextID)
        )
        let resolution = DraftDiscardPolicy.resolveConfirmation(
            request: request,
            selectedID: dirtyID,
            selectedTitle: "Draft A",
            dirty: true,
            busy: false
        )
        XCTAssertEqual(resolution, .closeAndExecute(.open(nextID)))
    }

    func testResolveConfirmationRepromptsWhenSelectionChangedToAnotherDirtyDraft() {
        let dirtyID = UUID()
        let otherID = UUID()
        let request = PendingDiscardRequest(
            dirtyDraftID: dirtyID,
            dirtyDraftTitle: "Draft A",
            action: SampleAction.createNew
        )
        let resolution = DraftDiscardPolicy.resolveConfirmation(
            request: request,
            selectedID: otherID,
            selectedTitle: "Draft B",
            dirty: true,
            busy: false
        )
        XCTAssertEqual(
            resolution,
            .reprompt(
                PendingDiscardRequest(
                    dirtyDraftID: otherID,
                    dirtyDraftTitle: "Draft B",
                    action: .createNew
                )
            )
        )
    }

    func testResolveConfirmationExecutesWithoutClosingWhenCleanOrDifferentCleanDraft() {
        let dirtyID = UUID()
        let request = PendingDiscardRequest(
            dirtyDraftID: dirtyID,
            dirtyDraftTitle: "Draft A",
            action: SampleAction.createNew
        )
        let resolution = DraftDiscardPolicy.resolveConfirmation(
            request: request,
            selectedID: UUID(),
            selectedTitle: "Draft C",
            dirty: false,
            busy: false
        )
        XCTAssertEqual(resolution, .executeWithoutClosing(.createNew))
    }

    func testResolveConfirmationIgnoresBusyState() {
        let dirtyID = UUID()
        let request = PendingDiscardRequest(
            dirtyDraftID: dirtyID,
            dirtyDraftTitle: "Draft A",
            action: SampleAction.close
        )
        let resolution = DraftDiscardPolicy.resolveConfirmation(
            request: request,
            selectedID: dirtyID,
            selectedTitle: "Draft A",
            dirty: true,
            busy: true
        )
        XCTAssertEqual(resolution, .ignoreBusy)
    }

    func testResolveSheetDismissGuardsBusyAndDirtyStates() {
        XCTAssertEqual(DraftDiscardPolicy.resolveSheetDismiss(dirty: true, busy: true), .ignoreBusy)
        XCTAssertEqual(DraftDiscardPolicy.resolveSheetDismiss(dirty: false, busy: true), .ignoreBusy)
        XCTAssertEqual(DraftDiscardPolicy.resolveSheetDismiss(dirty: true, busy: false), .requestDiscard)
        XCTAssertEqual(DraftDiscardPolicy.resolveSheetDismiss(dirty: false, busy: false), .closeImmediately)
    }
}
