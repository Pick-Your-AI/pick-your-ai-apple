# Atomic refresh and background scheduling

Implementation for [Apple #88](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/88).
It builds on the atomic pair commit in [CatalogCache](Sources/PlannerCatalog/CatalogCache.swift)
and adds the foreground/background coordinator that the [package README](README.md)
left for later. Integration acceptance still depends on
[#87](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/87).

## What changed

[`CatalogRefreshCoordinator`](Sources/PlannerCatalog/CatalogRefreshCoordinator.swift)
runs every refresh, foreground or background, against one `CatalogCache`.

- **No mixed release.** Only `CatalogCache.refresh` activates anything, and it commits a
  complete, validated pair with one atomic file replacement. The coordinator never writes
  the active envelope.
- **Resume after the OS cancels.** Each downloaded artifact whose size and pinned SHA-256
  match is written to `refresh-staging-v1.json`, a separate file that loads never read.
  A later run for the same target re-hashes staged bytes and downloads only what is
  missing. Staging for another target, unreadable staging and bytes that no longer match
  their pin are discarded and downloaded again. CatalogCache still validates every byte
  in full before commit. Staging is best effort: if it cannot be written, the run keeps
  the bytes in memory and a later run downloads them again.
- **Low connectivity.** Timeouts, lost or absent connectivity, HTTP 408, 429 and 5xx are
  retried within one run, with exponential backoff capped by `CatalogRefreshPolicy`
  (default 3 attempts, 2 s then 4 s, at most 30 s). An optional deadline stops retries
  that would outlast an OS background window. Digest, identity, contract and storage
  failures are never retried; they discard staging for that target and are thrown.
- **Overlap.** A second refresh while one runs returns `busy` instead of racing it.
- **Scheduling without guarantees.** Every report carries `nextEarliestBegin`: the
  refresh interval (default 6 h) once the target is active, otherwise the retry interval
  (default 15 min). It is only the earliest time to request another window.

[`CatalogBackgroundRefresh.run`](Sources/PlannerCatalog/CatalogRefreshCoordinator.swift)
drives one OS-granted window: it requests the next window before any work starts, so a
request remains if the process is ended; replaces that request with the report's date;
and completes exactly once. Expiration cancels the work and completes unsuccessfully at
once, leaving the previous complete release active and verified artifacts staged. On iOS,
`registerAppRefresh(identifier:fallbackInterval:work:)` and
`submitAppRefresh(identifier:earliestBegin:)` bind it to `BGAppRefreshTask`.

Staging uses the same iOS protection class as the active cache (until first user
authentication), so a locked device after first unlock can still stage and commit.
The staging reader opens with `O_NOFOLLOW`, checks the opened object with `fstat` and
reads at most its byte limit. That metadata use stays inside the app container covered
by the existing `C617.1` privacy reason.

## Tests

`CatalogRefreshCoordinatorTests` covers the required case and its recovery:

| Test | What it shows |
| --- | --- |
| `testOSCancellationAfterPartialDownloadKeepsOldReleaseAndResumesOnlyMissingArtifact` | Cancellation after the catalog arrives leaves the stored envelope byte-for-byte unchanged and the old pair active after reopen; a new process resumes with only the pricebook request and commits |
| `testStagingForAnotherReleaseIsDiscardedBeforeDownloading` | Staging for a different target is never served |
| `testTamperedStagedBytesAreDownloadedAgainNotServed`, `testUnreadableStagingIsIgnored` | Staged bytes must still match their pin |
| `testTransientFailuresRetryWithBackoffAndKeepVerifiedArtifacts` | Retries back off 2 s then 4 s and do not re-download the verified catalog |
| `testExhaustedRetriesDeferAndLeaveTheOldReleaseActive` | A deferred run keeps the old release and a later window fetches only the missing artifact |
| `testDeadlineStopsRetriesThatWouldOutlastTheBackgroundWindow`, `testCancellationDuringBackoffReportsCancelled` | OS window limits stop work cleanly |
| `testNonTransientFailureDiscardsStagingAndIsThrown` | Digest failures are not retried and leave no staging |
| `testOverlappingForegroundAndBackgroundRefreshReportsBusy`, `testAlreadyActiveReleaseMakesNoRequest`, `testProductionModeIsRejectedBeforeAnyRequest` | Overlap, no-op and production boundaries |
| `testBackgroundWindow…` (3 tests) | Next window requested first, single completion, expiration cancels work |

Run `swift test --filter CatalogRefreshCoordinatorTests` from this directory on macOS.
The `macos-catalog-cache` workflow runs the package tests and compiles the iOS adapter for
the iOS Simulator. The tests use synthetic header-only fixtures and fake transports.

## Limitations

- The app target does not register the task yet. That needs a task identifier listed in
  the app's `BGTaskSchedulerPermittedIdentifiers` and a decision on where refresh targets
  come from, which is not settled by this package.
- Package tests and a simulator compile are not device evidence. OS scheduling, low power
  mode, Background App Refresh settings, locked-device behavior and real network
  conditions still need simulator or physical-device runs, as does the receiving review
  named in #88.
- Staging resumes whole artifacts; byte-range resume within one artifact is not claimed.
