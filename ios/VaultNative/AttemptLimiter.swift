import Foundation

struct VaultClockSample: Equatable {
    let wallUtcMs: Int64
    let uptimeMs: Int64
    let bootToken: String
}

enum AttemptScope: String {
    case unlock
    case trash
    case masterPassword = "master-password"
    case recoveryKey = "recovery-key"
    case backupImport = "backup-import"
}

enum VaultAttemptLimiterError: Error, Equatable {
    case invalidGeneration
    case corruptedState
    case locked(remainingMs: Int64)
    case wipeRequired
}

struct AttemptOutcome: Equatable {
    let failureCount: Int
    let lockRemainingMs: Int64
}

private struct StoredAttemptState: Codable {
    var failures: Int = 0
    var lockRemainingMs: Int64 = 0
    var anchorWallMs: Int64?
    var anchorUptimeMs: Int64?
    var bootToken: String?
}

final class VaultAttemptLimiter {
    private let lock = NSLock()
    private let delayTableMs: [Int64] = [30_000, 60_000, 300_000, 1_800_000]

    func status(
        scope: AttemptScope,
        generation: String,
        at sample: VaultClockSample
    ) throws -> AttemptOutcome {
        let account = try accountName(scope: scope, generation: generation)
        lock.lock()
        defer { lock.unlock() }
        let state = try load(account: account)
        return AttemptOutcome(
            failureCount: state.failures,
            lockRemainingMs: remainingMs(state, at: sample)
        )
    }

    func checkAllowed(
        scope: AttemptScope,
        generation: String,
        at sample: VaultClockSample
    ) throws {
        let outcome = try status(scope: scope, generation: generation, at: sample)
        if outcome.lockRemainingMs > 0 {
            throw VaultAttemptLimiterError.locked(remainingMs: outcome.lockRemainingMs)
        }
    }

    func registerFailure(
        scope: AttemptScope,
        generation: String,
        at sample: VaultClockSample
    ) throws -> AttemptOutcome {
        let account = try accountName(scope: scope, generation: generation)
        lock.lock()
        defer { lock.unlock() }

        var state = try load(account: account)
        let alreadyRemaining = remainingMs(state, at: sample)
        if alreadyRemaining > 0 {
            throw VaultAttemptLimiterError.locked(remainingMs: alreadyRemaining)
        }

        if state.failures < Int.max {
            state.failures += 1
        }
        let delay = lockDelayMs(for: state.failures)
        state.lockRemainingMs = delay
        if delay > 0 {
            state.anchorWallMs = sample.wallUtcMs
            state.anchorUptimeMs = sample.uptimeMs
            state.bootToken = sample.bootToken
        } else {
            state.anchorWallMs = nil
            state.anchorUptimeMs = nil
            state.bootToken = nil
        }
        try save(state, account: account)
        return AttemptOutcome(
            failureCount: state.failures,
            lockRemainingMs: delay
        )
    }

    func registerSuccess(scope: AttemptScope, generation: String) throws {
        let account = try accountName(scope: scope, generation: generation)
        lock.lock()
        defer { lock.unlock() }
        try VaultKeychain.delete(account: account)
    }

    private func accountName(scope: AttemptScope, generation: String) throws -> String {
        let trimmed = generation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 128 else {
            throw VaultAttemptLimiterError.invalidGeneration
        }
        return "attempt.\(scope.rawValue).\(trimmed)"
    }

    private func load(account: String) throws -> StoredAttemptState {
        guard let data = try VaultKeychain.read(account: account) else {
            return StoredAttemptState()
        }
        do {
            return try JSONDecoder().decode(StoredAttemptState.self, from: data)
        } catch {
            throw VaultAttemptLimiterError.corruptedState
        }
    }

    private func save(_ state: StoredAttemptState, account: String) throws {
        let data: Data
        do {
            data = try JSONEncoder().encode(state)
        } catch {
            throw VaultAttemptLimiterError.corruptedState
        }
        try VaultKeychain.set(data, account: account)
    }

    private func lockDelayMs(for failures: Int) -> Int64 {
        guard failures >= 5, failures <= 8 else {
            return 0
        }
        let index = min(max(failures - 5, 0), delayTableMs.count - 1)
        return delayTableMs[index]
    }

    private func remainingMs(_ state: StoredAttemptState, at sample: VaultClockSample) -> Int64 {
        guard state.failures >= 5,
              state.lockRemainingMs > 0,
              let anchorWall = state.anchorWallMs,
              let anchorUptime = state.anchorUptimeMs,
              let token = state.bootToken else {
            return 0
        }

        let total = state.lockRemainingMs
        let sameBoot = sample.bootToken == token && sample.uptimeMs >= anchorUptime
        if !sameBoot {
            return total
        }

        let (wallElapsed, wallOverflow) = sample.wallUtcMs.subtractingReportingOverflow(anchorWall)
        let (uptimeElapsed, uptimeOverflow) = sample.uptimeMs.subtractingReportingOverflow(anchorUptime)
        if wallOverflow || uptimeOverflow {
            return total
        }

        let monoRemaining = total - uptimeElapsed
        let wallRemaining = total - wallElapsed
        let monoClamped = max(0, min(total, monoRemaining))
        let wallClamped = max(0, min(total, wallRemaining))
        return min(total, max(monoClamped, wallClamped))
    }
}
