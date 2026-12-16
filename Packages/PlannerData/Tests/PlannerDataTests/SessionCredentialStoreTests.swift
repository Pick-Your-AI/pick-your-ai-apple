import XCTest
import Foundation
#if canImport(Security)
import Security
#endif
@testable import PlannerData

/// Pick-Your-AI/pick-your-ai-apple#99: session secrets in the Keychain, locked-device and revocation cases.
final class SessionCredentialStoreTests: XCTestCase, @unchecked Sendable {
    /// An in-memory Keychain that can be locked and can refuse deletion.
    private final class FakeKeychain: CredentialKeychain, @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String: Data] = [:]
        private var locked = false
        private var failingDeletes = 0
        private var copyStatus: KeychainStatus?
        private(set) var updates = 0

        func setLocked(_ value: Bool) { lock.lock(); locked = value; lock.unlock() }
        func failNextDeletes(_ count: Int) { lock.lock(); failingDeletes = count; lock.unlock() }
        func forceCopyStatus(_ status: KeychainStatus?) { lock.lock(); copyStatus = status; lock.unlock() }
        func put(_ data: Data, service: String, account: String) {
            lock.lock(); items[service + "/" + account] = data; lock.unlock()
        }
        func stored(service: String, account: String) -> Data? {
            lock.lock(); defer { lock.unlock() }; return items[service + "/" + account]
        }

        func add(service: String, account: String, secret: Data) -> KeychainStatus {
            lock.lock(); defer { lock.unlock() }
            if locked { return .interactionNotAllowed }
            let key = service + "/" + account
            if items[key] != nil { return .duplicateItem }
            items[key] = secret
            return .success
        }

        func update(service: String, account: String, secret: Data) -> KeychainStatus {
            lock.lock(); defer { lock.unlock() }
            if locked { return .interactionNotAllowed }
            let key = service + "/" + account
            guard items[key] != nil else { return .itemNotFound }
            items[key] = secret
            updates += 1
            return .success
        }

        func copy(service: String, account: String) -> (KeychainStatus, Data?) {
            lock.lock(); defer { lock.unlock() }
            if let copyStatus { return (copyStatus, copyStatus == .success ? Data() : nil) }
            if locked { return (.interactionNotAllowed, nil) }
            guard let data = items[service + "/" + account] else { return (.itemNotFound, nil) }
            return (.success, data)
        }

        func delete(service: String, account: String) -> KeychainStatus {
            lock.lock(); defer { lock.unlock() }
            if failingDeletes > 0 { failingDeletes -= 1; return .interactionNotAllowed }
            return items.removeValue(forKey: service + "/" + account) == nil ? .itemNotFound : .success
        }
    }

    private let service = "test.session"
    private let token = "synthetic-token-7f3a9c"
    private var secret: SessionSecret { SessionSecret(Data(token.utf8))! }
    private var primary: CredentialAccount { CredentialAccount("primary")! }

    func testAStoredSecretReadsBackAndNeverAppearsInDescriptionsOrDumps() async throws {
        let store = SessionCredentialStore(service: service, keychain: FakeKeychain())
        try await store.store(secret, for: primary)
        let state = try await store.state(for: primary)
        XCTAssertEqual(state, .present(secret))
        var dumped = ""
        dump(secret, to: &dumped)
        dump(state, to: &dumped)
        for text in ["\(secret)", String(reflecting: secret), "\(state)", String(reflecting: state), dumped] {
            XCTAssertFalse(text.contains(token), "secret leaked into a description")
        }
        XCTAssertTrue(Mirror(reflecting: secret).children.isEmpty)
        XCTAssertNil(secret as Any as? any Encodable)
    }

    func testStoringAgainReplacesTheSecret() async throws {
        let keychain = FakeKeychain()
        let store = SessionCredentialStore(service: service, keychain: keychain)
        try await store.store(secret, for: primary)
        let replacement = SessionSecret(Data("synthetic-token-second".utf8))!
        try await store.store(replacement, for: primary)
        let state = try await store.state(for: primary)
        XCTAssertEqual(state, .present(replacement))
        XCTAssertEqual(keychain.updates, 1)
    }

    func testALockedDeviceReportsUnavailableAndKeepsTheSecret() async throws {
        let keychain = FakeKeychain()
        let store = SessionCredentialStore(service: service, keychain: keychain)
        try await store.store(secret, for: primary)
        keychain.setLocked(true)
        let lockedState = try await store.state(for: primary)
        XCTAssertEqual(lockedState, .protectedDataUnavailable)
        do {
            try await store.store(secret, for: primary)
            XCTFail("A write while locked must fail")
        } catch {
            XCTAssertEqual(error as? SessionCredentialError, .protectedDataUnavailable)
        }
        XCTAssertNotNil(keychain.stored(service: service, account: "primary"), "locked is not signed out")
        keychain.setLocked(false)
        let unlockedState = try await store.state(for: primary)
        XCTAssertEqual(unlockedState, .present(secret))
    }

    func testRevocationRemovesTheSecretAndRepeatsSafely() async throws {
        let keychain = FakeKeychain()
        let store = SessionCredentialStore(service: service, keychain: keychain)
        try await store.store(secret, for: primary)
        let first = await store.revoke(primary)
        XCTAssertEqual(first, .removed)
        let second = await store.revoke(primary)
        XCTAssertEqual(second, .removed)
        let state = try await store.state(for: primary)
        XCTAssertEqual(state, .absent)
        XCTAssertNil(keychain.stored(service: service, account: "primary"))
    }

    func testAFailedRevocationNeverReturnsTheSecretAndRetriesTheDeletion() async throws {
        let keychain = FakeKeychain()
        let store = SessionCredentialStore(service: service, keychain: keychain)
        try await store.store(secret, for: primary)
        keychain.failNextDeletes(2)
        let outcome = await store.revoke(primary)
        XCTAssertEqual(outcome, .pendingRetry)
        let stillFailing = try await store.state(for: primary)
        XCTAssertEqual(stillFailing, .absent)
        XCTAssertNotNil(keychain.stored(service: service, account: "primary"))
        let retried = try await store.state(for: primary)
        XCTAssertEqual(retried, .absent)
        XCTAssertNil(keychain.stored(service: service, account: "primary"), "a later read finishes the deletion")
        try await store.store(secret, for: primary)
        let signedInAgain = try await store.state(for: primary)
        XCTAssertEqual(signedInAgain, .present(secret))
    }

    func testRevokingOneAccountLeavesAnotherAccount() async throws {
        let store = SessionCredentialStore(service: service, keychain: FakeKeychain())
        let other = CredentialAccount("secondary")!
        try await store.store(secret, for: primary)
        try await store.store(secret, for: other)
        await store.revoke(primary)
        let revoked = try await store.state(for: primary)
        let kept = try await store.state(for: other)
        XCTAssertEqual(revoked, .absent)
        XCTAssertEqual(kept, .present(secret))
    }

    func testKeychainFailuresCarryOnlyTheStatusAndInvalidItemsAreRefused() async throws {
        let keychain = FakeKeychain()
        let store = SessionCredentialStore(service: service, keychain: keychain)
        keychain.forceCopyStatus(.other(-25291))
        do {
            _ = try await store.state(for: primary)
            XCTFail("A Keychain failure must throw")
        } catch {
            XCTAssertEqual(error as? SessionCredentialError, .storageUnavailable(status: -25291))
            XCTAssertFalse(String(reflecting: error).contains("primary"))
            XCTAssertFalse(String(reflecting: error).contains(service))
        }
        keychain.forceCopyStatus(.success)
        do {
            _ = try await store.state(for: primary)
            XCTFail("An empty stored item must be refused")
        } catch {
            XCTAssertEqual(error as? SessionCredentialError, .invalidStoredItem)
        }
        keychain.forceCopyStatus(nil)
        keychain.put(Data(repeating: 1, count: SessionSecret.maximumByteCount + 1), service: service, account: "primary")
        do {
            _ = try await store.state(for: primary)
            XCTFail("An oversized stored item must be refused")
        } catch {
            XCTAssertEqual(error as? SessionCredentialError, .invalidStoredItem)
        }
    }

    func testSecretsAndAccountLabelsAreBounded() {
        XCTAssertNil(SessionSecret(Data()))
        XCTAssertNil(SessionSecret(Data(repeating: 1, count: SessionSecret.maximumByteCount + 1)))
        XCTAssertNotNil(SessionSecret(Data(repeating: 1, count: SessionSecret.maximumByteCount)))
        XCTAssertNotEqual(secret, SessionSecret(Data("synthetic-token-7f3a9d".utf8))!)
        for label in ["", "person@example.com", "has space", "née", String(repeating: "a", count: 65)] {
            XCTAssertNil(CredentialAccount(label), label)
        }
        for label in ["primary", "a", "refresh_token-2.v1", String(repeating: "a", count: 64)] {
            XCTAssertNotNil(CredentialAccount(label), label)
        }
        XCTAssertEqual(KeychainStatus(code: -25308), .interactionNotAllowed)
        XCTAssertEqual(KeychainStatus(code: -34018), .other(-34018))
        for status in [KeychainStatus.success, .itemNotFound, .duplicateItem, .interactionNotAllowed, .other(-1)] {
            XCTAssertEqual(KeychainStatus(code: status.code), status)
        }
    }

    /// Every system query names one generic password that never syncs, is device-only and
    /// readable only while unlocked. The class read-back on hardware is separate device evidence.
    func testSystemKeychainItemsAreDeviceOnlyUnlockedOnlyAndNeverSynchronized() {
        #if canImport(Security)
        let query = SystemCredentialKeychain.query(service: service, account: "primary")
        XCTAssertEqual(query[kSecClass as String] as? String, kSecClassGenericPassword as String)
        XCTAssertEqual(query[kSecAttrService as String] as? String, service)
        XCTAssertEqual(query[kSecAttrAccount as String] as? String, "primary")
        XCTAssertEqual(query[kSecAttrSynchronizable as String] as? Bool, false)
        XCTAssertEqual(query[kSecUseDataProtectionKeychain as String] as? Bool, true)
        XCTAssertNil(query[kSecAttrAccessGroup as String])
        let value = SystemCredentialKeychain.protectedValue(Data(token.utf8))
        XCTAssertEqual(value[kSecAttrAccessible as String] as? String,
                       kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        XCTAssertEqual(value[kSecValueData as String] as? Data, Data(token.utf8))
        #endif
    }

    /// Calls the real Keychain on the iOS Simulator. CI runs this package's tests in an unsigned
    /// bundle with no app host, where the Keychain answers errSecMissingEntitlement (-34018).
    /// The store must then fail closed: no secret, only the status code, and a revocation that
    /// stays pending. A signed, entitled app host must do the full round trip instead.
    /// On macOS the data protection Keychain needs the same entitlement, so the body does nothing there.
    func testTheRealKeychainRoundTripsOrFailsClosedWithoutAnEntitlement() async throws {
        #if os(iOS)
        let missingEntitlement: Int32 = -34018
        let store = SessionCredentialStore(service: "test.session." + UUID().uuidString)
        do {
            try await store.store(secret, for: primary)
        } catch let error as SessionCredentialError {
            XCTAssertEqual(error, .storageUnavailable(status: missingEntitlement))
            XCTAssertFalse(String(reflecting: error).contains(token))
            do {
                _ = try await store.state(for: primary)
                XCTFail("An unentitled read must not report a session")
            } catch {
                XCTAssertEqual(error as? SessionCredentialError, .storageUnavailable(status: missingEntitlement))
            }
            let outcome = await store.revoke(primary)
            XCTAssertEqual(outcome, .pendingRetry)
            let afterRevocation = try await store.state(for: primary)
            XCTAssertEqual(afterRevocation, .absent)
            return
        }
        let state = try await store.state(for: primary)
        XCTAssertEqual(state, .present(secret))
        let outcome = await store.revoke(primary)
        XCTAssertEqual(outcome, .removed)
        let after = try await store.state(for: primary)
        XCTAssertEqual(after, .absent)
        #endif
    }
}
