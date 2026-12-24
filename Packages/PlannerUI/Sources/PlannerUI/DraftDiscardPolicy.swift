import Foundation

struct PendingDiscardRequest<Action: Equatable>: Equatable {
    let dirtyDraftID: UUID
    let dirtyDraftTitle: String
    let action: Action
}

enum DiscardConfirmationResolution<Action: Equatable>: Equatable {
    case ignoreBusy
    case closeAndExecute(Action)
    case reprompt(PendingDiscardRequest<Action>)
    case executeWithoutClosing(Action)
}

enum SheetDismissResolution: Equatable {
    case ignoreBusy
    case requestDiscard
    case closeImmediately
}

enum DraftDiscardPolicy {
    static func makeRequest<Action: Equatable>(
        selectedID: UUID?,
        selectedTitle: String?,
        busy: Bool,
        action: Action
    ) -> PendingDiscardRequest<Action>? {
        guard !busy, let selectedID else { return nil }
        let title = selectedTitle ?? ""
        let displayTitle = title.isEmpty ? "Untitled draft" : title
        return PendingDiscardRequest(
            dirtyDraftID: selectedID,
            dirtyDraftTitle: displayTitle,
            action: action
        )
    }

    static func resolveConfirmation<Action: Equatable>(
        request: PendingDiscardRequest<Action>,
        selectedID: UUID?,
        selectedTitle: String?,
        dirty: Bool,
        busy: Bool
    ) -> DiscardConfirmationResolution<Action> {
        guard !busy else { return .ignoreBusy }
        if selectedID == request.dirtyDraftID {
            return .closeAndExecute(request.action)
        }
        if dirty,
           let reprompt = makeRequest(
               selectedID: selectedID,
               selectedTitle: selectedTitle,
               busy: false,
               action: request.action
           ) {
            return .reprompt(reprompt)
        }
        return .executeWithoutClosing(request.action)
    }

    static func resolveSheetDismiss(dirty: Bool, busy: Bool) -> SheetDismissResolution {
        guard !busy else { return .ignoreBusy }
        return dirty ? .requestDiscard : .closeImmediately
    }
}
