import XCTest
import PlannerData
@testable import PlannerUI

/// Information architecture prototype (#53): moving between Build, Catalog,
/// Compare and Library keeps the active stack, its unsaved input and each
/// section's place, and Return to stack is always a single step.
final class PlannerNavigationTests: XCTestCase {
    private let first = UUID()
    private let second = UUID()

    func testStartsInBuildWithNothingToReturnTo() {
        var state = PlannerNavigationState()
        XCTAssertEqual(state.section, .builder)
        XCTAssertNil(state.activeStack)
        XCTAssertFalse(state.canReturnToStack)
        XCTAssertFalse(state.returnToStack())
        state.select(.compare)
        XCTAssertFalse(state.canReturnToStack, "No stack means no return button")
    }

    func testSectionOrderCoversTheDecisionJourney() {
        XCTAssertEqual(PlannerSection.allCases, [.builder, .catalog, .compare, .library])
        XCTAssertEqual(Set(PlannerSection.allCases.map(\.title)).count, 4)
        XCTAssertEqual(PlannerRoute.shareReview.section, .builder)
        XCTAssertEqual(PlannerRoute.componentDetail.section, .catalog)
        XCTAssertEqual(PlannerRoute.comparisonDetail.section, .compare)
    }

    func testReturningFromComparisonKeepsTheSameStackAndUnsavedInput() {
        var state = PlannerNavigationState()
        state.sync(selectedDraft: first, title: "FAQ helper", hasUnsavedChanges: false)
        state.sync(selectedDraft: first, title: "FAQ helper", hasUnsavedChanges: true)
        state.select(.catalog)
        XCTAssertTrue(state.push(.componentDetail))
        state.select(.compare)
        XCTAssertTrue(state.push(.comparisonDetail))
        XCTAssertEqual(state.section, .compare)
        XCTAssertTrue(state.canReturnToStack)

        XCTAssertTrue(state.returnToStack())
        XCTAssertEqual(state.section, .builder)
        XCTAssertEqual(state.activeStack, ActiveStackContext(draftID: first, title: "FAQ helper", hasUnsavedChanges: true))
        XCTAssertFalse(state.canReturnToStack, "Already on the stack")
        XCTAssertEqual(state.path(for: .catalog), [.componentDetail], "Catalog keeps its place")
        XCTAssertEqual(state.path(for: .compare), [.comparisonDetail], "Compare keeps its place")
    }

    func testReturnIsOneStepFromInsideShareReview() {
        var state = PlannerNavigationState()
        state.sync(selectedDraft: first, title: "Draft", hasUnsavedChanges: false)
        XCTAssertTrue(state.push(.shareReview))
        XCTAssertTrue(state.canReturnToStack)
        state.returnToStack()
        XCTAssertEqual(state.path(for: .builder), [])
        XCTAssertEqual(state.section, .builder)
    }

    func testShareReviewNeedsAnActiveStack() {
        var state = PlannerNavigationState()
        XCTAssertFalse(state.push(.shareReview))
        state.setPath([.shareReview], for: .builder)
        XCTAssertEqual(state.path(for: .builder), [])
        XCTAssertEqual(state.section, .builder)
    }

    func testForeignRoutesAreDroppedFromASectionPath() {
        var state = PlannerNavigationState()
        state.setPath([.comparisonDetail, .componentDetail, .shareReview], for: .catalog)
        XCTAssertEqual(state.path(for: .catalog), [.componentDetail])
        state.setPath([.componentDetail], for: .library)
        XCTAssertEqual(state.path(for: .library), [])
    }

    func testPushShowsTheOwningSection() {
        var state = PlannerNavigationState()
        state.select(.library)
        state.push(.comparisonDetail)
        XCTAssertEqual(state.section, .compare)
        XCTAssertEqual(state.path(for: .compare), [.comparisonDetail])
    }

    func testOpeningAnotherDraftStartsItsOwnStackInBuild() {
        var state = PlannerNavigationState()
        state.sync(selectedDraft: first, title: "First", hasUnsavedChanges: false)
        state.push(.shareReview)
        state.select(.library)
        state.sync(selectedDraft: second, title: "Second", hasUnsavedChanges: false)
        XCTAssertEqual(state.section, .builder)
        XCTAssertEqual(state.activeStack?.draftID, second)
        XCTAssertEqual(state.path(for: .builder), [], "The first stack's share review is not carried over")
    }

    func testSameDraftUpdatesWithoutMovingTheUser() {
        var state = PlannerNavigationState()
        state.sync(selectedDraft: first, title: "", hasUnsavedChanges: false)
        XCTAssertEqual(state.activeStack?.title, "Untitled draft")
        state.select(.compare)
        state.sync(selectedDraft: first, title: "  Renamed  ", hasUnsavedChanges: true)
        XCTAssertEqual(state.section, .compare)
        XCTAssertEqual(state.activeStack?.title, "Renamed")
        XCTAssertEqual(state.activeStack?.hasUnsavedChanges, true)
    }

    func testClosingTheStackRemovesItAndItsShareReview() {
        var state = PlannerNavigationState()
        state.sync(selectedDraft: first, title: "Draft", hasUnsavedChanges: false)
        state.push(.shareReview)
        state.select(.catalog)
        state.sync(selectedDraft: nil, title: "", hasUnsavedChanges: false)
        XCTAssertNil(state.activeStack)
        XCTAssertEqual(state.path(for: .builder), [])
        XCTAssertEqual(state.section, .catalog, "Closing does not move the user")
        XCTAssertFalse(state.canReturnToStack)
    }

    func testRestorationKeepsPlaceButNotUnsavedInput() {
        var state = PlannerNavigationState()
        state.sync(selectedDraft: first, title: "FAQ helper", hasUnsavedChanges: true)
        state.push(.shareReview)
        state.select(.catalog)
        state.push(.componentDetail)
        state.select(.compare)

        let restored = PlannerNavigationState(restoring: state.encoded())
        XCTAssertEqual(restored.section, .compare)
        XCTAssertEqual(restored.activeStack, ActiveStackContext(draftID: first, title: "FAQ helper", hasUnsavedChanges: false),
                       "Only saved revisions survive a relaunch")
        XCTAssertEqual(restored.path(for: .builder), [.shareReview])
        XCTAssertEqual(restored.path(for: .catalog), [.componentDetail])
        XCTAssertEqual(restored.path(for: .compare), [])
        XCTAssertFalse(state.encoded().isEmpty)
    }

    func testUnreadableOrNewerStoredStateFallsBackToDefault() {
        var withStack = PlannerNavigationState()
        withStack.sync(selectedDraft: first, title: "Draft", hasUnsavedChanges: false)
        withStack.select(.compare)
        let newer = withStack.encoded().replacingOccurrences(of: "\"formatVersion\":1", with: "\"formatVersion\":2")
        XCTAssertNotEqual(newer, withStack.encoded())
        for text in ["", "not json", "{}", newer,
                     withStack.encoded().replacingOccurrences(of: "\"compare\"", with: "\"settings\"")] {
            XCTAssertEqual(PlannerNavigationState(restoring: text), PlannerNavigationState(), text)
        }
    }

    func testRestoredShareReviewWithoutAStackIsDropped() throws {
        var state = PlannerNavigationState()
        state.sync(selectedDraft: first, title: "Draft", hasUnsavedChanges: false)
        state.push(.shareReview)
        let encoded = state.encoded()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(encoded.utf8)) as? [String: Any])
        var stripped = object
        stripped.removeValue(forKey: "draftID")
        let text = String(decoding: try JSONSerialization.data(withJSONObject: stripped), as: UTF8.self)
        let restored = PlannerNavigationState(restoring: text)
        XCTAssertNil(restored.activeStack)
        XCTAssertEqual(restored.path(for: .builder), [])
    }

    /// The same model instance backs Build and Library, so moving to Compare and
    /// back never re-reads storage or replaces the user's in-memory edit.
    @MainActor
    func testEditorInputSurvivesATripToCompare() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try DraftStore(url: folder.appendingPathComponent("drafts.sqlite"))
        let library = DraftLibraryModel(store: store)
        var state = PlannerNavigationState()

        await library.create()
        let id = try XCTUnwrap(library.selected?.id)
        state.sync(selectedDraft: library.selected?.id, title: library.title, hasUnsavedChanges: library.dirty)
        library.title = "FAQ helper"; library.notes = "Embedding model, vector store"
        state.sync(selectedDraft: library.selected?.id, title: library.title, hasUnsavedChanges: library.dirty)

        state.select(.compare)
        state.push(.comparisonDetail)
        state.select(.library)
        await library.refresh() // Library reloads its list while the stack is unsaved.
        state.returnToStack()

        XCTAssertEqual(state.activeStack?.draftID, id)
        XCTAssertEqual(state.activeStack?.hasUnsavedChanges, true)
        XCTAssertEqual(library.selected?.id, id)
        XCTAssertEqual(library.notes, "Embedding model, vector store")
        XCTAssertTrue(library.dirty)

        await library.save()
        state.sync(selectedDraft: library.selected?.id, title: library.title, hasUnsavedChanges: library.dirty)
        XCTAssertEqual(state.activeStack?.hasUnsavedChanges, false)
    }
}
