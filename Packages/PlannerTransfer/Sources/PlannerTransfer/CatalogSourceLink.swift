import Foundation

/// Exact source hosts that a reviewed configuration allows the app to open.
/// The list comes from configuration, never from a catalog record or a user
/// action. An empty list (the fictional preview's default) opens nothing.
public struct CatalogSourceHostAllowlist: Equatable, Sendable {
    public let hosts: [String]

    public static let empty = CatalogSourceHostAllowlist(validated: [])

    /// Each entry must be a lowercase ASCII DNS name with at least two labels.
    /// IP literals, wildcards, ports and trailing dots are refused.
    public init(hosts: [String]) throws {
        for host in hosts where !CatalogSourceLinkPolicy.isDNSHost(host) {
            throw TransferError.schemaViolation
        }
        var unique: [String] = []
        for host in hosts where !unique.contains(where: { $0.utf8.elementsEqual(host.utf8) }) { unique.append(host) }
        self.hosts = unique
    }

    private init(validated: [String]) { hosts = validated }

    func allows(_ host: String) -> Bool { hosts.contains { $0.utf8.elementsEqual(host.utf8) } }
}

public enum CatalogSourceLinkRejection: Equatable, Sendable {
    case missing
    case tooLong
    case disallowedCharacters
    case notHTTPS
    case containsUserInfo
    case explicitPort
    case hostNotDNSName
    case hostNotApproved
    case unparseable
}

/// A destination that passed every check. Show `host` and `displayURL` in full
/// before the person chooses to open it.
public struct CatalogSourceDestination: Equatable, Sendable {
    public let url: URL
    public let host: String
    public let displayURL: String
}

public enum CatalogSourceLinkAssessment: Equatable, Sendable {
    case eligible(CatalogSourceDestination)
    case rejected(CatalogSourceLinkRejection)
}

/// Decides whether a recorded `source_uri` may be offered for external
/// navigation. The check is deliberately narrower than the URI grammar: only
/// printable ASCII, lowercase `https://`, an exact approved DNS host with no
/// user info or port, and a URL that Foundation parses back to the same host.
public enum CatalogSourceLinkPolicy {
    public static let maximumLength = 2_048

    public static func assess(_ sourceURI: String?, allowlist: CatalogSourceHostAllowlist) -> CatalogSourceLinkAssessment {
        guard let sourceURI, !sourceURI.isEmpty else { return .rejected(.missing) }
        let bytes = Array(sourceURI.utf8)
        guard bytes.count <= maximumLength else { return .rejected(.tooLong) }
        // Printable ASCII only: no spaces, controls, bidi marks or backslashes.
        guard bytes.allSatisfy({ (0x21...0x7E).contains($0) && $0 != 0x5C }) else {
            return .rejected(.disallowedCharacters)
        }
        let prefix = Array("https://".utf8)
        guard bytes.starts(with: prefix) else { return .rejected(.notHTTPS) }
        let rest = bytes.dropFirst(prefix.count)
        let authorityEnd = rest.firstIndex { $0 == 0x2F || $0 == 0x3F || $0 == 0x23 } ?? rest.endIndex
        let authority = String(decoding: rest[rest.startIndex..<authorityEnd], as: UTF8.self)
        guard !authority.contains("@") else { return .rejected(.containsUserInfo) }
        guard !authority.contains(":") else { return .rejected(.explicitPort) }
        guard isDNSHost(authority) else { return .rejected(.hostNotDNSName) }
        guard allowlist.allows(authority) else { return .rejected(.hostNotApproved) }
        guard let url = URL(string: sourceURI),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.scheme == "https",
              let parsedHost = parts.host, parsedHost.utf8.elementsEqual(authority.utf8),
              parts.user == nil, parts.password == nil, parts.port == nil else {
            return .rejected(.unparseable)
        }
        return .eligible(CatalogSourceDestination(url: url, host: authority, displayURL: sourceURI))
    }

    /// Lowercase LDH labels of 1-63 bytes, at least two labels, no label that
    /// starts or ends with a hyphen, and not an all-numeric (IPv4-like) name.
    static func isDNSHost(_ host: String) -> Bool {
        let bytes = Array(host.utf8)
        guard (1...253).contains(bytes.count) else { return false }
        let labels = bytes.split(separator: 0x2E, omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        for label in labels {
            guard (1...63).contains(label.count), label.first != 0x2D, label.last != 0x2D,
                  label.allSatisfy({ (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) || $0 == 0x2D }) else {
                return false
            }
        }
        // The top-level label must contain a letter, which excludes IPv4 forms.
        return labels.last!.contains { (0x61...0x7A).contains($0) }
    }
}

/// A one-use review of a single source record for a single displayed item.
public struct CatalogSourceReview: Equatable, Sendable {
    public let id: UUID
    public let itemID: String
    public let itemVersion: String
    public let sourceIndex: Int
    public let assessment: CatalogSourceLinkAssessment
}

/// Gate between the detail screen and the system URL handoff. A destination is
/// released only for the current review, only once, and only if it was
/// eligible. Dismissing or replacing the details cancels the pending review.
public actor CatalogSourceNavigationGate {
    private let allowlist: CatalogSourceHostAllowlist
    private var pending: CatalogSourceReview?

    public init(allowlist: CatalogSourceHostAllowlist) { self.allowlist = allowlist }

    /// Starts a review of `details.provenance[sourceIndex]`, replacing any
    /// earlier review. A rejected review is still returned so the screen can
    /// explain why the source cannot be opened.
    public func review(_ details: CatalogItemDetails, sourceIndex: Int) -> CatalogSourceReview? {
        guard details.provenance.indices.contains(sourceIndex) else { pending = nil; return nil }
        let review = CatalogSourceReview(
            id: UUID(), itemID: details.item.id, itemVersion: details.item.version, sourceIndex: sourceIndex,
            assessment: CatalogSourceLinkPolicy.assess(details.provenance[sourceIndex].sourceURI, allowlist: allowlist))
        pending = review
        return review
    }

    /// Releases the destination for the person's explicit "Open source" action.
    /// The review is consumed whether or not it was eligible.
    public func authorizeOpen(_ reviewID: UUID) -> CatalogSourceDestination? {
        guard let review = pending, review.id == reviewID else { return nil }
        pending = nil
        guard case .eligible(let destination) = review.assessment else { return nil }
        return destination
    }

    /// Cancels the pending review, for example when the details are dismissed.
    public func cancel() { pending = nil }
}
