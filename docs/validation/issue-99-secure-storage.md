# #99: Keychain, data protection and secure networking

This records the implementation evidence for
[Apple #99](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/99) on top of the draft
file protection merged in [#488](https://github.com/Pick-Your-AI/pick-your-ai-apple/pull/488).
It maps to threat-model rows T03, T06, T07 and T09 in
[issue-98-data-threats.md](issue-98-data-threats.md). It is package and source evidence,
not physical-device evidence, a security receiving review or release approval.

## What is implemented

| Area | Implementation | Automated evidence |
| --- | --- | --- |
| Draft files | `LocalDraftLocation` applies `completeUntilFirstUserAuthentication` to the directory and every SQLite file, before and after the store opens (#488). | `LocalDraftLocationTests`, 8 methods, host and both simulators. |
| Session secrets | `PlannerData.SessionCredentialStore` keeps tokens as Keychain generic passwords: `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, never synchronized, data protection Keychain, protection re-applied on every update. It keeps no copy in memory. | `SessionCredentialStoreTests`, 10 methods, host and both simulators. On the simulators the real Keychain call returns errSecMissingEntitlement (-34018), because CI runs package tests in an unsigned bundle with no app host; the test checks that the store then fails closed. A real round trip needs a signed, entitled app host. |
| Locked device | A read while locked returns `protectedDataUnavailable` and keeps the item, so a locked device is never treated as signed out. A write while locked throws the same case. | `testALockedDeviceReportsUnavailableAndKeepsTheSecret` (simulated lock). |
| Revocation | `revoke` deletes the local copy and is safe to repeat. If deletion fails, the store never returns that secret again in this process and retries deletion on each later read. A new sign-in ends the pending revocation. | `testRevocationRemovesTheSecretAndRepeatsSafely`, `testAFailedRevocationNeverReturnsTheSecretAndRetriesTheDeletion`, `testRevokingOneAccountLeavesAnotherAccount`. |
| Redaction | `SessionSecret` prints as `SessionSecret(redacted)`, has an empty mirror and is not `Codable`. Errors carry only a Keychain status code, never a secret, account label or path. Account labels are restricted to short ASCII labels, so an email address cannot become a Keychain account name. | `testAStoredSecretReadsBackAndNeverAppearsInDescriptionsOrDumps`, `testKeychainFailuresCarryOnlyTheStatusAndInvalidItemsAreRefused`, `testSecretsAndAccountLabelsAreBounded`. |
| Log, clipboard and transport paths | [`tools/security/check_secure_surface.py`](../../tools/security/check_secure_surface.py) rejects, in App and package sources: pasteboard use, `print`/`NSLog`/`os_log`/`Logger`, `http://` literals, App Transport Security exceptions, weak or synchronized Keychain classes, `FileProtectionType.none`, and Keychain calls outside the reviewed store. Two crash-replay probes are reviewed exceptions. Findings name file, line and rule, never the matched text. | `tools/security/tests/test_secure_surface.py`, run by the Dependency review workflow on every pull request. |
| Public downloads | `PublicArtifactClient` was already HTTPS-only with exact origin, no redirects, no shared cookies, credentials or cache (T09). The app uses the system App Transport Security defaults with no exception. | Existing catalog tests; the source check above keeps ATS exceptions out. |

## Decisions

- **Keychain class:** `WhenUnlockedThisDeviceOnly`. No current feature needs a token while the device
  is locked: catalog downloads are credential-free. If the account work in
  [#50](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/50) needs background refresh,
  revisit this with the security reviewer rather than loosening it silently.
- **Draft files** keep `completeUntilFirstUserAuthentication` from #488, unchanged here.
- **Placement:** Keychain access is in `PlannerData`, as the [platform ADR](../decisions/issue-22-platform.md) assigns.

## Not done, still open for #99

- No account flow uses the store yet. Sign-in, token issue and server-side revocation belong to #50.
  `revoke` removes the local copy only and contacts no service.
- A failed deletion is retried only within the same process; after a relaunch the item would be readable again until the next successful revocation.
- No successful real Keychain round trip yet: it needs a signed app host with a Keychain entitlement.
- No physical-device evidence: Keychain class read-back, first-unlock and relock behavior,
  backup and restore, and app-switcher snapshots are untested. The simulator reports no file protection class.
- The app has no copy, share or log feature today. Export goes through the known-field projection in `PlannerTransfer` (T03). The source check only keeps new paths from arriving unreviewed.
- The transient SQLite rollback journal still relies on the directory class (#488).
- Receiving review by the security/privacy reviewer named in #98 has not happened.
