import Foundation

/// The exact build revision that a share names. A view never shows another revision.
public struct SharedBuildPin: Sendable, Equatable {
    public let buildID: String
    public let revision: Int
    public init(buildID: String, revision: Int) {
        self.buildID = buildID
        self.revision = revision
    }
}

/// Share state as reported by the share service. The service (Pick-Your-AI/pick-your-ai-apple#48)
/// does not exist yet, so the caller supplies this state. A view does not decide it.
public enum SharedBuildAvailability: Sendable, Equatable {
    case available, revoked, expired, inaccessible, unavailableVersion
}

/// A later change shown next to the pinned build, never merged into it.
public struct SharedBuildNotice: Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case newerRevision(Int), correction }
    public let kind: Kind
    public let summary: String
    public init(kind: Kind, summary: String) {
        self.kind = kind
        self.summary = summary
    }
}

public enum SharedBuildError: Error, Equatable, Sendable {
    /// The received snapshot is not the pinned build ID and revision.
    case pinMismatch
    /// A notice names a revision that is not newer than the pin.
    case invalidNotice
}

/// A read-only view of one shared build revision (Pick-Your-AI/pick-your-ai-apple#83, partial).
///
/// The view holds no store, owner or network authority, so viewing cannot change the
/// share or a local draft. Content is kept only while the share is available. For a
/// revoked, expired, inaccessible or unavailable share, the view keeps the pin and the
/// state and drops the content. Notices stay separate from the pinned snapshot. The
/// only way to edit is a fork, which always makes a new draft identity.
public struct SharedBuildView: Sendable {
    public let pin: SharedBuildPin
    public let availability: SharedBuildAvailability
    public let notices: [SharedBuildNotice]
    private let preview: ImportPreview?

    /// The pinned snapshot, or nil when the share is not available.
    public var pinnedSnapshot: BuildSnapshot? { preview?.snapshot }

    /// Validates received bytes with the same rules as an import preview and checks the pin.
    /// For a share that is not available, the bytes are not read.
    public static func open(_ data: Data?, pin: SharedBuildPin, availability: SharedBuildAvailability,
                            notices: [SharedBuildNotice] = []) throws -> SharedBuildView {
        for notice in notices {
            if case .newerRevision(let revision) = notice.kind, revision <= pin.revision {
                throw SharedBuildError.invalidNotice
            }
        }
        guard availability == .available else {
            return SharedBuildView(pin: pin, availability: availability, notices: notices, preview: nil)
        }
        guard let data else { throw TransferError.malformed }
        let preview = try BuildTransfer.preview(data)
        guard let object = preview.snapshot.value.object,
              object["id"] == .string(pin.buildID),
              object["revision"] == .number(Decimal(pin.revision)) else { throw SharedBuildError.pinMismatch }
        return SharedBuildView(pin: pin, availability: availability, notices: notices, preview: preview)
    }

    /// A new local draft from the pinned revision. The share and existing drafts are unchanged.
    public func fork(localOwner: String, timestamp: String) throws -> BuildSnapshot {
        guard let preview else { throw TransferError.invalidFork }
        return try preview.fork(localOwner: localOwner, timestamp: timestamp)
    }
}
