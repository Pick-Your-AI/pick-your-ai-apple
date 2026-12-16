import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if os(iOS) && canImport(BackgroundTasks)
import BackgroundTasks
#endif

/// What one refresh attempt window did. In every case except `committed` the previous
/// complete release stays active: CatalogCache only ever commits a complete pair.
public enum CatalogRefreshOutcome: Equatable, Sendable {
    /// The complete, validated target pair is now the active release.
    case committed(attempts: Int)
    /// The target pair was already active, so nothing was downloaded.
    case alreadyCurrent
    /// The task was cancelled, for example because the OS ended background time. The
    /// listed artifacts were verified and stay staged so a later run can resume.
    case cancelled(staged: [CatalogArtifact])
    /// Transient failures used every attempt allowed in this window, or the next retry
    /// would pass the caller's deadline. Verified artifacts stay staged.
    case deferred(staged: [CatalogArtifact], attempts: Int)
    /// Another refresh through this coordinator is still running; this call did nothing.
    case busy
}

public struct CatalogRefreshReport: Equatable, Sendable {
    public let outcome: CatalogRefreshOutcome
    /// The earliest time to ask the OS for another refresh. It is a lower bound for a
    /// request only: the OS may run it much later or never, so nothing may depend on it.
    public let nextEarliestBegin: Date

    public init(outcome: CatalogRefreshOutcome, nextEarliestBegin: Date) {
        self.outcome = outcome
        self.nextEarliestBegin = nextEarliestBegin
    }

    /// True only when the requested release is active after this run.
    public var isCurrent: Bool {
        switch outcome {
        case .committed, .alreadyCurrent: return true
        case .cancelled, .deferred, .busy: return false
        }
    }
}

/// Bounded retry and scheduling inputs. Retries inside one window back off
/// exponentially and never exceed `maximumAttempts`; later windows are only requested.
public struct CatalogRefreshPolicy: Equatable, Sendable {
    public let maximumAttempts: Int
    public let initialBackoff: TimeInterval
    public let maximumBackoff: TimeInterval
    /// Requested gap after the target release is active.
    public let refreshInterval: TimeInterval
    /// Requested gap after a cancelled, deferred or busy run.
    public let retryInterval: TimeInterval

    public static let standard = CatalogRefreshPolicy(checked: 3, initialBackoff: 2, maximumBackoff: 30,
                                                      refreshInterval: 6 * 60 * 60, retryInterval: 15 * 60)

    public init?(maximumAttempts: Int, initialBackoff: TimeInterval, maximumBackoff: TimeInterval,
                 refreshInterval: TimeInterval, retryInterval: TimeInterval) {
        guard (1...10).contains(maximumAttempts),
              initialBackoff.isFinite, initialBackoff >= 0,
              maximumBackoff.isFinite, maximumBackoff >= initialBackoff, maximumBackoff <= 3_600,
              refreshInterval.isFinite, refreshInterval > 0, refreshInterval <= 7 * 24 * 60 * 60,
              retryInterval.isFinite, retryInterval > 0, retryInterval <= refreshInterval else {
            return nil
        }
        self.init(checked: maximumAttempts, initialBackoff: initialBackoff, maximumBackoff: maximumBackoff,
                  refreshInterval: refreshInterval, retryInterval: retryInterval)
    }

    private init(checked maximumAttempts: Int, initialBackoff: TimeInterval, maximumBackoff: TimeInterval,
                 refreshInterval: TimeInterval, retryInterval: TimeInterval) {
        self.maximumAttempts = maximumAttempts
        self.initialBackoff = initialBackoff
        self.maximumBackoff = maximumBackoff
        self.refreshInterval = refreshInterval
        self.retryInterval = retryInterval
    }

    /// Delay before the attempt that follows failed attempt `attempt` (1-based).
    public func backoff(afterAttempt attempt: Int) -> TimeInterval {
        guard attempt >= 1 else { return initialBackoff }
        var delay = initialBackoff
        for _ in 1..<min(attempt, 32) {
            delay *= 2
            if delay >= maximumBackoff { return maximumBackoff }
        }
        return min(delay, maximumBackoff)
    }
}

/// Runs foreground and background catalog refreshes against one CatalogCache.
///
/// Atomicity stays with CatalogCache: only a complete, validated pair is ever committed,
/// and the active release is untouched until that single commit. This coordinator adds
/// what a cancelled or poorly connected device needs on top of that:
/// - each downloaded artifact whose size and pinned digest match is staged in a separate
///   file that loads never read, so a run the OS cancels after a partial download can
///   resume with only the missing artifact;
/// - transient network failures are retried a bounded number of times with backoff,
///   within an optional deadline such as the end of an OS background window;
/// - a second refresh while one is running returns `busy` instead of racing it;
/// - every report names the earliest time to request another run, never assuming the OS
///   will grant it.
/// Keep one coordinator per staging directory. Only PUBLIC artifacts are staged.
public actor CatalogRefreshCoordinator {
    public typealias Clock = @Sendable () -> Date
    public typealias Sleeper = @Sendable (TimeInterval) async throws -> Void

    private let cache: CatalogCache
    private let stagingURL: URL
    private let maximumArtifactBytes: Int
    private let maximumStagingBytes: Int
    private let policy: CatalogRefreshPolicy
    private let isTransient: @Sendable (any Error) -> Bool
    private let clock: Clock
    private let sleep: Sleeper
    private var running = false
    private var staged: [CatalogArtifact: Data] = [:]

    public init(cache: CatalogCache, stagingDirectory: URL,
                maximumArtifactBytes: Int = 8 * 1_024 * 1_024,
                policy: CatalogRefreshPolicy = .standard,
                isTransient: @escaping @Sendable (any Error) -> Bool = { CatalogRefreshCoordinator.isTransientDownloadFailure($0) },
                clock: @escaping Clock = { Date() },
                sleep: @escaping Sleeper = { seconds in
                    guard seconds > 0 else { return }
                    try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                }) throws {
        guard stagingDirectory.isFileURL, maximumArtifactBytes > 0,
              maximumArtifactBytes <= 64 * 1_024 * 1_024 else {
            throw CatalogCacheError.invalidManifest
        }
        self.cache = cache
        self.stagingURL = stagingDirectory.appendingPathComponent("refresh-staging-v1.json")
        self.maximumArtifactBytes = maximumArtifactBytes
        // Two base64-encoded artifacts plus the target manifest and keys.
        self.maximumStagingBytes = maximumArtifactBytes * 3 + 1_048_576
        self.policy = policy
        self.isTransient = isTransient
        self.clock = clock
        self.sleep = sleep
    }

    /// Network conditions worth another attempt: timeouts, lost or absent connectivity,
    /// request timeout, rate limiting and server errors. Everything else, including any
    /// digest, identity, contract or storage failure, is not retried.
    public static func isTransientDownloadFailure(_ error: any Error) -> Bool {
        if let error = error as? URLError {
            return transientURLErrorCodes.contains(error.code.rawValue)
        }
        #if canImport(Darwin)
        if let error = error as? ArtifactDownloadError {
            switch error {
            case .transport(let code): return transientURLErrorCodes.contains(code)
            case .unexpectedStatus(let status): return status == 408 || status == 429 || (500...599).contains(status)
            case .invalidConfiguration, .forbiddenURL, .invalidResponse, .unsupportedContentType, .oversized:
                return false
            }
        }
        #endif
        return false
    }

    private static let transientURLErrorCodes: Set<Int> = [
        URLError.Code.timedOut.rawValue, URLError.Code.cannotFindHost.rawValue,
        URLError.Code.cannotConnectToHost.rawValue, URLError.Code.networkConnectionLost.rawValue,
        URLError.Code.dnsLookupFailed.rawValue, URLError.Code.notConnectedToInternet.rawValue,
        URLError.Code.internationalRoamingOff.rawValue, URLError.Code.callIsActive.rawValue,
        URLError.Code.dataNotAllowed.rawValue
    ]

    /// Brings `target` to the active release, or leaves the previous complete release
    /// active and reports why. Non-transient failures are thrown after discarding staged
    /// bytes for this target. `deadline` bounds retries, not a download in progress:
    /// cancel the calling task to stop one, as an OS expiration handler does.
    public func refresh(to target: CacheManifest, mode: CatalogDataMode, deadline: Date? = nil,
                        download: @escaping CatalogCache.Downloader) async throws -> CatalogRefreshReport {
        if case .production = mode { throw CatalogCacheError.productionReceiptUnavailable }
        guard !running else { return report(.busy) }
        running = true
        defer { running = false; staged = [:] }

        // A load failure is not fatal here: CatalogCache.refresh decides whether the
        // stored envelope can be replaced, and throws its own precise error if not.
        if let active = try? await cache.load(mode: mode), Self.samePair(active.manifest, target) {
            clearStaging()
            return report(.alreadyCurrent)
        }
        staged = loadStaging(for: target)

        var attempt = 0
        while true {
            attempt += 1
            do {
                try Task.checkCancellation()
                try await cache.refresh(target, mode: mode, now: clock()) { kind in
                    try await self.artifact(kind, target: target, download: download)
                }
                clearStaging()
                return report(.committed(attempts: attempt))
            } catch {
                if error is CancellationError || Task.isCancelled {
                    return report(.cancelled(staged: stagedKinds))
                }
                guard isTransient(error) else {
                    clearStaging()
                    throw error
                }
                guard attempt < policy.maximumAttempts else {
                    return report(.deferred(staged: stagedKinds, attempts: attempt))
                }
                let delay = policy.backoff(afterAttempt: attempt)
                if let deadline, clock().addingTimeInterval(delay) >= deadline {
                    return report(.deferred(staged: stagedKinds, attempts: attempt))
                }
                do { try await sleep(delay) } catch {
                    return report(.cancelled(staged: stagedKinds))
                }
            }
        }
    }

    private var stagedKinds: [CatalogArtifact] {
        CatalogArtifact.allCases.filter { staged[$0] != nil }
    }

    private func report(_ outcome: CatalogRefreshOutcome) -> CatalogRefreshReport {
        let gap: TimeInterval
        switch outcome {
        case .committed, .alreadyCurrent: gap = policy.refreshInterval
        case .cancelled, .deferred, .busy: gap = policy.retryInterval
        }
        return CatalogRefreshReport(outcome: outcome, nextEarliestBegin: clock().addingTimeInterval(gap))
    }

    /// Serves a staged artifact, or downloads one, checks its size and pinned digest and
    /// stages it before handing it to CatalogCache, which validates it again in full.
    private func artifact(_ kind: CatalogArtifact, target: CacheManifest,
                          download: CatalogCache.Downloader) async throws -> Data {
        guard let pin = target.pins.first(where: { $0.kind == kind }) else {
            throw CatalogCacheError.invalidManifest
        }
        if let bytes = staged[kind] { return bytes }
        let bytes = try await download(kind)
        guard bytes.count <= maximumArtifactBytes else { throw CatalogCacheError.oversizedRelease }
        guard try CatalogCache.sha256(bytes) == pin.sha256 else { throw CatalogCacheError.digestMismatch }
        staged[kind] = bytes
        persistStaging(target)
        return bytes
    }

    // MARK: - Staging (never read by CatalogCache, never activated)

    private struct StagingRecord: Codable {
        let storageVersion: Int
        let target: CacheManifest
        let artifacts: [String: Data]
    }

    /// Returns only staged artifacts that belong to `target` and still match its pins.
    /// Anything else, including a missing, foreign, unreadable or tampered file, yields
    /// an empty staging set; a mismatched regular file is removed.
    private func loadStaging(for target: CacheManifest) -> [CatalogArtifact: Data] {
        guard let bytes = readStagingBytes(),
              let record = try? JSONDecoder().decode(StagingRecord.self, from: bytes),
              record.storageVersion == 1, Self.samePair(record.target, target) else {
            clearStaging()
            return [:]
        }
        var verified: [CatalogArtifact: Data] = [:]
        for pin in target.pins {
            guard let data = record.artifacts[pin.kind.rawValue], data.count <= maximumArtifactBytes,
                  (try? CatalogCache.sha256(data)) == pin.sha256 else { continue }
            verified[pin.kind] = data
        }
        return verified
    }

    /// Best effort: if staging cannot be written, this run still holds the bytes in memory
    /// and a later run downloads them again. Staging is never required for correctness.
    private func persistStaging(_ target: CacheManifest) {
        let record = StagingRecord(storageVersion: 1, target: target,
                                   artifacts: Dictionary(uniqueKeysWithValues: staged.map { ($0.key.rawValue, $0.value) }))
        guard let bytes = try? JSONEncoder().encode(record), bytes.count <= maximumStagingBytes else { return }
        do {
            try FileManager.default.createDirectory(at: stagingURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            // Background refresh can run while the device is locked after its first
            // unlock, so staging uses the same protection class as the active cache.
            #if os(iOS)
            try bytes.write(to: stagingURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try bytes.write(to: stagingURL, options: .atomic)
            #endif
        } catch {}
    }

    /// Removes the staging file only when it is a regular file; any other object at the
    /// path is left alone and simply never read as staging.
    private func clearStaging() {
        guard let type = (try? FileManager.default.attributesOfItem(atPath: stagingURL.path))?[.type] as? FileAttributeType,
              type == .typeRegular else { return }
        try? FileManager.default.removeItem(at: stagingURL)
    }

    private func readStagingBytes() -> Data? {
        let descriptor: Int32 = stagingURL.withUnsafeFileSystemRepresentation { path in
            guard let path else { return -1 }
            return open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
        }
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0,
              metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { return nil }
        var bytes = Data()
        while bytes.count <= maximumStagingBytes {
            let remaining = maximumStagingBytes + 1 - bytes.count
            guard let chunk = try? handle.read(upToCount: min(65_536, remaining)), !chunk.isEmpty else { break }
            bytes.append(chunk)
        }
        return bytes.count <= maximumStagingBytes ? bytes : nil
    }

    private static func samePair(_ lhs: CacheManifest, _ rhs: CacheManifest) -> Bool {
        lhs.formatVersion == rhs.formatVersion && lhs.pins.count == rhs.pins.count &&
            lhs.pins.allSatisfy { rhs.pins.contains($0) }
    }
}

/// Drives one OS-granted background window around a refresh. It is platform-neutral so
/// its ordering can be tested; the iOS adapter binds it to BGTaskScheduler.
public enum CatalogBackgroundRefresh {
    /// 1. Requests the next window at `fallbackBegin` before any work starts, so a
    ///    request remains even if the OS ends the process during this window.
    /// 2. Runs `work`. When it reports, replaces that request with the report's
    ///    `nextEarliestBegin`.
    /// 3. Calls `complete` exactly once: true only when the target release is active.
    ///    Expiration cancels the work and completes with false at once; the previous
    ///    complete release stays active and verified artifacts stay staged.
    public static func run(fallbackBegin: Date,
                           submit: @escaping @Sendable (Date) -> Void,
                           onExpiration: (@escaping @Sendable () -> Void) -> Void,
                           complete: @escaping @Sendable (Bool) -> Void,
                           work: @escaping @Sendable () async throws -> CatalogRefreshReport) {
        submit(fallbackBegin)
        let completion = CompleteOnce(complete)
        let worker = Task {
            do {
                let report = try await work()
                submit(report.nextEarliestBegin)
                completion.finish(report.isCurrent)
            } catch {
                completion.finish(false)
            }
        }
        onExpiration {
            worker.cancel()
            completion.finish(false)
        }
    }
}

private final class CompleteOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private let complete: @Sendable (Bool) -> Void

    init(_ complete: @escaping @Sendable (Bool) -> Void) { self.complete = complete }

    func finish(_ success: Bool) {
        lock.lock()
        guard !done else { lock.unlock(); return }
        done = true
        lock.unlock()
        complete(success)
    }
}

#if os(iOS) && canImport(BackgroundTasks)
extension CatalogBackgroundRefresh {
    /// Requests an app-refresh window no earlier than `earliestBegin`. A new request with
    /// the same identifier replaces the pending one. The OS decides whether and when it
    /// runs; low power mode, background app refresh settings and usage all affect it.
    public static func submitAppRefresh(identifier: String, earliestBegin: Date) throws {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = earliestBegin
        try BGTaskScheduler.shared.submit(request)
    }

    /// Registers the app-refresh handler. Call before the app finishes launching, and list
    /// `identifier` under BGTaskSchedulerPermittedIdentifiers in the app's Info.plist.
    @discardableResult
    public static func registerAppRefresh(identifier: String, fallbackInterval: TimeInterval,
                                          work: @escaping @Sendable () async throws -> CatalogRefreshReport) -> Bool {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            let box = BackgroundTaskBox(task)
            run(fallbackBegin: Date().addingTimeInterval(fallbackInterval),
                submit: { try? submitAppRefresh(identifier: identifier, earliestBegin: $0) },
                onExpiration: { handler in box.task.expirationHandler = handler },
                complete: { box.task.setTaskCompleted(success: $0) },
                work: work)
        }
    }
}

/// BGTask is not Sendable; the scheduler documents its handlers as callable from any
/// thread, and only `expirationHandler` and `setTaskCompleted` are used here.
private final class BackgroundTaskBox: @unchecked Sendable {
    let task: BGTask
    init(_ task: BGTask) { self.task = task }
}
#endif
