import Foundation

/// Why the explicitly selected offline resources cannot supply analysis inputs.
/// Each case is a disclosure for the editor, never a reason to block a local edit.
public enum OfflineResourceGap: Equatable, Sendable {
    /// No offline selection was ever recorded in this directory.
    case noSelection
    /// The selected catalog/pricebook pair is no longer retained.
    case catalogPairMissing
    /// The selected ruleset is no longer retained.
    case rulesetMissing
    /// The selection record is malformed, oversized, not a regular file or a future format.
    case selectionUnreadable
    /// Retained cache data failed revalidation or no longer matches the selection.
    case resourcesUnreadable
    /// Real data needs a canonical publication receipt that does not exist yet.
    case productionUnavailable
}

/// Offline status of current compatibility, rule and price checks. There is
/// deliberately no passed case: neither cached nor missing inputs prove a check.
public enum OfflineCheckStatus: Equatable, Sendable {
    /// Exact cached inputs are available, but whether they are current is unknown.
    case unknown
    /// Required inputs are missing or unreadable, so checks cannot run at all.
    case unavailable
}

/// What an offline editor can disclose about its analysis inputs. It is produced
/// only by `OfflineReleaseStore.availability(mode:)` and never performs a download.
public struct OfflineAvailability: Sendable {
    /// The complete selected tuple, or nil when any part is missing or unreadable.
    public let release: CachedOfflineRelease?
    /// Why `release` is nil. Always nil when `release` is present.
    public let gap: OfflineResourceGap?

    init(release: CachedOfflineRelease) {
        self.release = release
        gap = nil
    }

    init(gap: OfflineResourceGap) {
        release = nil
        self.gap = gap
    }

    public var checks: OfflineCheckStatus { release == nil ? .unavailable : .unknown }
    /// Original cache date of the selected catalog/pricebook pair.
    public var catalogCachedAt: Date? { release?.catalog.cachedAt }
    /// Original cache date of the selected ruleset.
    public var rulesetCachedAt: Date? { release?.ruleset.cachedAt }
    /// The caller's clock when the tuple was selected. Not a freshness date.
    public var selectedAt: Date? { release?.selectedAt }
    /// Earliest original cache date among the selected inputs.
    public var oldestCachedAt: Date? {
        guard let catalog = catalogCachedAt, let rules = rulesetCachedAt else { return nil }
        return min(catalog, rules)
    }
    /// Age of the oldest selected input. Never negative, even with a skewed clock.
    public func age(at now: Date) -> TimeInterval? {
        oldestCachedAt.map { max(0, now.timeIntervalSince($0)) }
    }
}

extension OfflineReleaseStore {
    /// Reports the selected offline inputs without downloading, refreshing or
    /// rewriting anything. Missing, incomplete and unreadable resources become a
    /// disclosed gap instead of an error, so a draft editor can keep saving local
    /// edits. Only task cancellation propagates.
    public func availability(mode: CatalogDataMode) async throws -> OfflineAvailability {
        if case .production = mode { return OfflineAvailability(gap: .productionUnavailable) }
        do {
            guard let release = try await load(mode: mode) else { return OfflineAvailability(gap: .noSelection) }
            return OfflineAvailability(release: release)
        } catch let error as CancellationError {
            throw error
        } catch let error as OfflineReleaseStoreError {
            return OfflineAvailability(gap: Self.gap(for: error))
        } catch {
            return OfflineAvailability(gap: .resourcesUnreadable)
        }
    }

    private static func gap(for error: OfflineReleaseStoreError) -> OfflineResourceGap {
        switch error {
        case .missingCatalogPair: return .catalogPairMissing
        case .missingRuleset: return .rulesetMissing
        case .corruptSelection, .oversizedSelection, .unsupportedStorageVersion, .invalidSelection:
            return .selectionUnreadable
        case .productionReceiptUnavailable: return .productionUnavailable
        case .incompatibleResources, .invalidConfiguration, .activationInProgress, .publicationFailed:
            return .resourcesUnreadable
        }
    }
}
