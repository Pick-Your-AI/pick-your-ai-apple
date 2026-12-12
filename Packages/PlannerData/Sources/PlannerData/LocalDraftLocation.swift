import Foundation

/// Errors never include paths or system messages.
public enum LocalDraftLocationError: Error, Equatable, Sendable {
    /// The location or a store file is not a real directory or regular file (for example a symlink).
    case unsafeLocation
    /// Data protection could not be applied. The caller must not open the store.
    case protectionUnavailable
}

/// The on-device directory for local drafts, with iOS data protection applied
/// (Pick-Your-AI/pick-your-ai-apple#99, partial).
///
/// `createDirectory(attributes:)` sets protection only when it creates the directory.
/// A directory or database from an earlier launch keeps its old class. So this type
/// applies the class explicitly to the directory and to every existing store file,
/// before and after the store opens. Protection is applied on iOS only, as in
/// PlannerCatalog; on macOS the protection step does nothing.
public struct LocalDraftLocation: Sendable {
    public static let storeFileName = "drafts.sqlite"
    /// Drafts stay readable for background work after the first unlock since boot.
    public static var protection: FileProtectionType { .completeUntilFirstUserAuthentication }
    /// The database plus every SQLite sidecar that can exist after an interruption.
    static let sidecarSuffixes = ["", "-journal", "-wal", "-shm"]

    public let directory: URL
    private let protect: @Sendable (URL) throws -> Void

    public var storeURL: URL { directory.appendingPathComponent(Self.storeFileName) }

    public static func prepare(directory: URL) throws -> LocalDraftLocation {
        try prepare(directory: directory, protect: { url in try applyProtection(url) })
    }

    package static func prepare(directory: URL,
                                protect: @escaping @Sendable (URL) throws -> Void) throws -> LocalDraftLocation {
        guard directory.isFileURL else { throw LocalDraftLocationError.unsafeLocation }
        let fileManager = FileManager.default
        if try itemType(directory) == nil {
            do {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: creationAttributes)
            } catch { throw LocalDraftLocationError.protectionUnavailable }
        }
        guard try itemType(directory) == FileAttributeType.typeDirectory else { throw LocalDraftLocationError.unsafeLocation }
        let location = LocalDraftLocation(directory: directory, protect: protect)
        try location.run(protect, on: directory)
        try location.protectExistingStoreFiles()
        return location
    }

    /// Call again after `DraftStore` opens, so a database it has just created gets the
    /// class explicitly and does not depend on the directory default.
    public func protectExistingStoreFiles() throws {
        for suffix in Self.sidecarSuffixes {
            let url = directory.appendingPathComponent(Self.storeFileName + suffix)
            guard let type = try Self.itemType(url) else { continue }
            guard type == FileAttributeType.typeRegular else { throw LocalDraftLocationError.unsafeLocation }
            try run(protect, on: url)
        }
    }

    private func run(_ protect: (URL) throws -> Void, on url: URL) throws {
        do { try protect(url) } catch { throw LocalDraftLocationError.protectionUnavailable }
    }

    /// The item's own type without following a final symlink, or nil when absent.
    private static func itemType(_ url: URL) throws -> FileAttributeType? {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            return attributes[.type] as? FileAttributeType
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        } catch {
            throw LocalDraftLocationError.unsafeLocation
        }
    }

    private static var creationAttributes: [FileAttributeKey: Any]? {
        #if os(iOS)
        return [.protectionKey: protection]
        #else
        return nil
        #endif
    }

    private static func applyProtection(_ url: URL) throws {
        #if os(iOS)
        try FileManager.default.setAttributes([.protectionKey: protection], ofItemAtPath: url.path)
        #endif
    }
}
