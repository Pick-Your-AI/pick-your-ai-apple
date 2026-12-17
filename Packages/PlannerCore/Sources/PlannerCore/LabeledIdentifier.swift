import Foundation

/// A canonical identifier paired with a display label for one locale.
///
/// Identity, equality and hashing use only `id`. The label is presentation text:
/// it can change with the locale, repeat across identifiers or look like another
/// identifier, and it is never persisted, exported, compared for arithmetic or
/// used to look anything up. Callers keep storing and exchanging `id`.
public struct LabeledIdentifier<ID: Hashable & Sendable>: Hashable, Sendable {
    public let id: ID
    public let label: String

    public init(id: ID, label: String) {
        self.id = id
        self.label = label
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// Orders entries by their labels with the given locale's collation rules.
    /// Entries whose labels compare equal keep their original relative order, so
    /// a locale change never silently swaps two different identifiers that happen
    /// to share a label. The identifiers themselves are returned unchanged.
    public static func localizedOrder(_ entries: [Self], locale: Locale) -> [Self] {
        entries.enumerated().sorted { left, right in
            switch left.element.label.compare(right.element.label,
                                              options: [.caseInsensitive],
                                              range: nil,
                                              locale: locale) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: left.offset < right.offset
            }
        }.map(\.element)
    }
}
