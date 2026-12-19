import Foundation

/// A display projection supplied only AFTER the receiver validates canonical catalog
/// records. These are local view fields, not a new publisher schema or API protocol.
public struct CatalogSearchEntry: Equatable, Sendable {
    public let id: String
    public let version: String
    public let kind: String
    public let title: String
    /// Numeric facts the receiver already validated for local value ordering, keyed
    /// by a caller-chosen field name. A missing key means the value is unknown for
    /// this entry. It is never read as zero, a default or the worst value.
    public let sortValues: [String: Decimal]
    public init(id: String, version: String, kind: String, title: String,
                sortValues: [String: Decimal] = [:]) {
        self.id = id; self.version = version; self.kind = kind; self.title = title
        self.sortValues = sortValues
    }
    public static func == (lhs: CatalogSearchEntry, rhs: CatalogSearchEntry) -> Bool {
        lhs.id.utf8.elementsEqual(rhs.id.utf8) &&
        lhs.version.utf8.elementsEqual(rhs.version.utf8) &&
        lhs.kind.utf8.elementsEqual(rhs.kind.utf8) &&
        lhs.title.utf8.elementsEqual(rhs.title.utf8) &&
        lhs.sortValues == rhs.sortValues
    }
}

public enum CatalogSearchError: Error, Equatable, Sendable {
    case invalidSnapshot, invalidQuery, snapshotUnavailable, stalePage, mismatchedPage
    case immutableIdentityConflict
}

/// Direction for a value sort. Unknown values follow known values in both directions.
public enum CatalogSortOrder: Equatable, Sendable {
    case ascending, descending
}

/// Local display order only. No case ranks compatibility, evidence or suitability.
/// `.value` orders by one supplied numeric fact; rows without that fact are kept
/// after every known value and counted in `CatalogSearchPage.unknownValueCount`.
public enum CatalogSearchSort: Equatable, Sendable {
    case title, kind
    case value(key: String, order: CatalogSortOrder)
}

/// Opaque in-process pagination state. It is neither persisted nor accepted from a
/// remote service; only the issuing index can create valid tokens.
public struct CatalogPageToken: Sendable {
    fileprivate let generation: UUID
    fileprivate let offset: Int
    fileprivate let query: String
    fileprivate let kinds: Set<String>
    fileprivate let limit: Int
    fileprivate let sort: CatalogSearchSort
}

public struct CatalogSearchPage: Sendable {
    public let identity: ArtifactIdentity
    public let entries: [CatalogSearchEntry]
    public let totalCount: Int
    /// Matching rows whose requested sort value is unknown. Always 0 for `.title`
    /// and `.kind`. Unknown rows are included in `totalCount`, never dropped.
    public let unknownValueCount: Int
    public let next: CatalogPageToken?
}

/// One bounded, immutable snapshot is searched at a time. Refresh invalidates old
/// tokens instead of appending results from different releases. This actor has no
/// network, cache promotion, persistence, evidence grading, or compatibility logic.
public actor CatalogSearchIndex {
    private struct EntryKey: Hashable {
        let id: [UInt8]
        let version: [UInt8]
        init(_ entry: CatalogSearchEntry) {
            id = Array(entry.id.utf8); version = Array(entry.version.utf8)
        }
    }
    private struct IndexedEntry: Sendable {
        let entry: CatalogSearchEntry
        let search: String
        let title: String
    }
    private var identity: ArtifactIdentity?
    private var entries: [IndexedEntry] = []
    private var generation = UUID()
    public init() {}

    public func install(identity: ArtifactIdentity, entries: [CatalogSearchEntry]) throws {
        guard identity.schemaVersion == "1.0.0", identity.revision >= 1,
              !identity.id.isEmpty, identity.id.utf8.count <= 256,
              !identity.capturedAt.isEmpty, identity.capturedAt.utf8.count <= 128,
              entries.count <= 10_000,
              entries.allSatisfy({ entry in
                  !entry.id.isEmpty && entry.id.utf8.count <= 256 &&
                  !entry.version.isEmpty && entry.version.utf8.count <= 128 &&
                  !entry.kind.isEmpty && entry.kind.utf8.count <= 64 &&
                  !entry.title.isEmpty && entry.title.utf8.count <= 1_024 &&
                  entry.sortValues.count <= 32 &&
                  entry.sortValues.allSatisfy { key, value in Self.isValidSortKey(key) && !value.isNaN }
              }), Set(entries.map(EntryKey.init)).count == entries.count else {
            throw CatalogSearchError.invalidSnapshot
        }
        let indexed = entries.map { entry in
            IndexedEntry(entry: entry, search: Self.normalize(entry.title + " " + entry.id + " " + entry.kind),
                         title: Self.normalize(entry.title))
        }.sorted(by: Self.titleOrderPrecedes)
        if let current = self.identity, current.id == identity.id, current.revision == identity.revision {
            guard current == identity, self.entries.map(\.entry) == indexed.map(\.entry) else {
                throw CatalogSearchError.immutableIdentityConflict
            }
            return // Idempotent receipt of the same release preserves valid cursors.
        }
        self.identity = identity
        self.entries = indexed
        generation = UUID()
    }

    public func clear() {
        identity = nil; entries = []; generation = UUID()
    }

    public func search(query: String = "", kinds: Set<String> = [], limit: Int = 50,
                       sort: CatalogSearchSort = .title,
                       after token: CatalogPageToken? = nil) throws -> CatalogSearchPage {
        guard query.utf8.count <= 1_024, (1...100).contains(limit), kinds.count <= 64,
              kinds.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 64 }) else {
            throw CatalogSearchError.invalidQuery
        }
        if case .value(let key, _) = sort, !Self.isValidSortKey(key) { throw CatalogSearchError.invalidQuery }
        guard let identity else { throw CatalogSearchError.snapshotUnavailable }
        let query = Self.normalize(query.trimmingCharacters(in: .whitespacesAndNewlines))
        if let token {
            guard token.generation == generation else { throw CatalogSearchError.stalePage }
            guard token.query == query, token.kinds == kinds, token.limit == limit, token.sort == sort else {
                throw CatalogSearchError.mismatchedPage
            }
        }
        let filtered = entries.filter { item in
            (kinds.isEmpty || kinds.contains(item.entry.kind)) && (query.isEmpty || item.search.contains(query))
        }
        let matching: [IndexedEntry]
        switch sort {
        case .title:
            matching = filtered // Retain the original folded-title/kind/ID/version order.
        case .kind:
            matching = filtered.sorted { a, b in
                if !a.entry.kind.utf8.elementsEqual(b.entry.kind.utf8) { return Self.textPrecedes(a.entry.kind, b.entry.kind) }
                if a.title != b.title { return a.title < b.title }
                if !a.entry.id.utf8.elementsEqual(b.entry.id.utf8) { return Self.textPrecedes(a.entry.id, b.entry.id) }
                return Self.textPrecedes(a.entry.version, b.entry.version)
            }
        case .value(let key, let order):
            matching = filtered.sorted { a, b in
                switch (a.entry.sortValues[key], b.entry.sortValues[key]) {
                case let (lhs?, rhs?) where lhs != rhs:
                    return order == .ascending ? lhs < rhs : lhs > rhs
                case (.some, nil): return true  // Known values precede unknown ones.
                case (nil, .some): return false
                default: return Self.titleOrderPrecedes(a, b) // Equal or both unknown.
                }
            }
        }
        let unknownValueCount: Int
        if case .value(let key, _) = sort {
            unknownValueCount = filtered.reduce(0) { $0 + ($1.entry.sortValues[key] == nil ? 1 : 0) }
        } else {
            unknownValueCount = 0
        }
        let start = token?.offset ?? 0
        let end = min(start + limit, matching.count)
        let next = end < matching.count ? CatalogPageToken(generation: generation, offset: end,
            query: query, kinds: kinds, limit: limit, sort: sort) : nil
        return CatalogSearchPage(identity: identity, entries: matching[start..<end].map(\.entry),
                                 totalCount: matching.count, unknownValueCount: unknownValueCount, next: next)
    }

    private static func titleOrderPrecedes(_ a: IndexedEntry, _ b: IndexedEntry) -> Bool {
        if a.title != b.title { return a.title < b.title }
        if !a.entry.kind.utf8.elementsEqual(b.entry.kind.utf8) { return textPrecedes(a.entry.kind, b.entry.kind) }
        if !a.entry.id.utf8.elementsEqual(b.entry.id.utf8) { return textPrecedes(a.entry.id, b.entry.id) }
        return textPrecedes(a.entry.version, b.entry.version)
    }

    private static func isValidSortKey(_ key: String) -> Bool {
        !key.isEmpty && key.utf8.count <= 64
    }

    private static func textPrecedes(_ lhs: String, _ rhs: String) -> Bool {
        // Preserve the existing text order; distinguish canonically equal pins
        // with their original bytes so reversing input cannot reorder a page.
        lhs == rhs ? lhs.utf8.lexicographicallyPrecedes(rhs.utf8) : lhs < rhs
    }

    private static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}
