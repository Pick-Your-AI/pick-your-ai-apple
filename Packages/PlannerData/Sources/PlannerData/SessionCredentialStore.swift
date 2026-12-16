import Foundation
#if canImport(Security)
import Security
#endif

/// A session secret, such as an access or refresh token (Pick-Your-AI/pick-your-ai-apple#99).
///
/// The value never appears in `description`, `debugDescription`, `dump` or a `Mirror`,
/// and the type is deliberately not `Codable`, so it cannot reach a log line, a clipboard
/// string or an export document by accident. Read the bytes only through `withBytes`.
public struct SessionSecret: Sendable, Equatable, CustomStringConvertible,
                             CustomDebugStringConvertible, CustomReflectable {
    /// Larger values are refused rather than stored.
    public static let maximumByteCount = 16_384

    private let bytes: Data

    public init?(_ bytes: Data) {
        guard !bytes.isEmpty, bytes.count <= Self.maximumByteCount else { return nil }
        self.bytes = Data(bytes)
    }

    public func withBytes<Result>(_ body: (Data) throws -> Result) rethrows -> Result {
        try body(bytes)
    }

    public var description: String { "SessionSecret(redacted)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: [Mirror.Child](), displayStyle: .struct) }

    /// Compares every byte, so the time taken does not depend on where the values differ.
    public static func == (lhs: SessionSecret, rhs: SessionSecret) -> Bool {
        guard lhs.bytes.count == rhs.bytes.count else { return false }
        var difference: UInt8 = 0
        for (left, right) in zip(lhs.bytes, rhs.bytes) { difference |= left ^ right }
        return difference == 0
    }
}

/// A fixed label for one stored session, such as `primary`. It is a label, never an
/// email address or other personal text: 1 to 64 ASCII letters, digits, `.`, `_` or `-`.
public struct CredentialAccount: Sendable, Hashable {
    public let label: String

    public init?(_ label: String) {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        guard (1...64).contains(label.count), label.allSatisfy({ allowed.contains($0) }) else { return nil }
        self.label = label
    }
}

/// What a read found. A locked device is reported as such and is never confused with
/// a signed-out (absent) session, so a caller does not discard a session it cannot read yet.
public enum SessionCredentialState: Sendable, Equatable {
    case present(SessionSecret)
    case absent
    /// The device is locked, so the item cannot be read now. It is kept.
    case protectedDataUnavailable
}

public enum SessionRevocation: Sendable, Equatable {
    /// The local copy is gone (or was already gone).
    case removed
    /// Deletion failed. This store will not return the secret again in this process and
    /// retries the deletion on every later read of the account.
    case pendingRetry
}

/// Errors carry at most a Keychain status code, never a secret, an account label or a path.
public enum SessionCredentialError: Error, Equatable, Sendable {
    /// The device is locked, so the secret cannot be written now.
    case protectedDataUnavailable
    /// The stored item is empty, too large or otherwise not a session secret.
    case invalidStoredItem
    /// Any other Keychain failure, with its status code.
    case storageUnavailable(status: Int32)
}

/// The Keychain outcomes this store distinguishes. Codes match Security's `OSStatus` values.
package enum KeychainStatus: Sendable, Equatable {
    case success
    case itemNotFound
    case duplicateItem
    case interactionNotAllowed
    case other(Int32)

    package init(code: Int32) {
        switch code {
        case 0: self = .success
        case -25300: self = .itemNotFound
        case -25299: self = .duplicateItem
        case -25308: self = .interactionNotAllowed
        default: self = .other(code)
        }
    }

    package var code: Int32 {
        switch self {
        case .success: 0
        case .itemNotFound: -25300
        case .duplicateItem: -25299
        case .interactionNotAllowed: -25308
        case let .other(code): code
        }
    }
}

/// The four Keychain operations the store needs, so locked-device and failure cases can be
/// tested without a device.
package protocol CredentialKeychain: Sendable {
    func add(service: String, account: String, secret: Data) -> KeychainStatus
    func update(service: String, account: String, secret: Data) -> KeychainStatus
    func copy(service: String, account: String) -> (KeychainStatus, Data?)
    func delete(service: String, account: String) -> KeychainStatus
}

/// Session secrets in the Keychain (Pick-Your-AI/pick-your-ai-apple#99).
///
/// Items are generic passwords that are readable only while the device is unlocked,
/// stay on this device (no iCloud Keychain sync and no restore to another device) and
/// use the data protection Keychain. The store keeps no copy of a secret in memory.
/// No account flow uses it yet: sign-in and token issue belong to
/// Pick-Your-AI/pick-your-ai-apple#50.
public actor SessionCredentialStore {
    public static let defaultService = "invalid.pickyourai.localpreview.session"

    private let service: String
    private let keychain: any CredentialKeychain
    private var pendingRevocations: Set<CredentialAccount> = []

    #if canImport(Security)
    public init(service: String = SessionCredentialStore.defaultService) {
        self.init(service: service, keychain: SystemCredentialKeychain())
    }
    #endif

    package init(service: String, keychain: any CredentialKeychain) {
        self.service = service
        self.keychain = keychain
    }

    /// Stores or replaces the secret. A new secret ends any pending revocation of the account.
    public func store(_ secret: SessionSecret, for account: CredentialAccount) throws {
        let data = secret.withBytes { $0 }
        var status = keychain.add(service: service, account: account.label, secret: data)
        if status == .duplicateItem {
            status = keychain.update(service: service, account: account.label, secret: data)
        }
        switch status {
        case .success: pendingRevocations.remove(account)
        case .interactionNotAllowed: throw SessionCredentialError.protectedDataUnavailable
        default: throw SessionCredentialError.storageUnavailable(status: status.code)
        }
    }

    public func state(for account: CredentialAccount) throws -> SessionCredentialState {
        if pendingRevocations.contains(account) {
            if deleted(account) { pendingRevocations.remove(account) }
            return .absent
        }
        let (status, data) = keychain.copy(service: service, account: account.label)
        switch status {
        case .success:
            guard let data, let secret = SessionSecret(data) else { throw SessionCredentialError.invalidStoredItem }
            return .present(secret)
        case .itemNotFound: return .absent
        case .interactionNotAllowed: return .protectedDataUnavailable
        default: throw SessionCredentialError.storageUnavailable(status: status.code)
        }
    }

    /// Removes the local copy, for sign-out or after the service revokes the session.
    /// This never contacts a service and does not revoke the session anywhere else.
    @discardableResult
    public func revoke(_ account: CredentialAccount) -> SessionRevocation {
        pendingRevocations.insert(account)
        guard deleted(account) else { return .pendingRetry }
        pendingRevocations.remove(account)
        return .removed
    }

    private func deleted(_ account: CredentialAccount) -> Bool {
        switch keychain.delete(service: service, account: account.label) {
        case .success, .itemNotFound: true
        default: false
        }
    }
}

#if canImport(Security)
/// The system Keychain. Every query is built by `query(service:account:)`, so the
/// protection attributes cannot differ between operations.
package struct SystemCredentialKeychain: CredentialKeychain {
    package init() {}

    /// Identifies one item: generic password, never synchronized, data protection Keychain.
    package static func query(service: String, account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false,
         kSecUseDataProtectionKeychain as String: true]
    }

    /// Applied on every add and update, so an older item with a weaker class is corrected.
    package static func protectedValue(_ secret: Data) -> [String: Any] {
        [kSecValueData as String: secret,
         kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
    }

    package func add(service: String, account: String, secret: Data) -> KeychainStatus {
        let attributes = Self.query(service: service, account: account)
            .merging(Self.protectedValue(secret)) { _, new in new }
        return KeychainStatus(code: SecItemAdd(attributes as CFDictionary, nil))
    }

    package func update(service: String, account: String, secret: Data) -> KeychainStatus {
        KeychainStatus(code: SecItemUpdate(Self.query(service: service, account: account) as CFDictionary,
                                           Self.protectedValue(secret) as CFDictionary))
    }

    package func copy(service: String, account: String) -> (KeychainStatus, Data?) {
        var query = Self.query(service: service, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = KeychainStatus(code: SecItemCopyMatching(query as CFDictionary, &result))
        return (status, status == .success ? result as? Data : nil)
    }

    package func delete(service: String, account: String) -> KeychainStatus {
        KeychainStatus(code: SecItemDelete(Self.query(service: service, account: account) as CFDictionary))
    }
}
#endif
