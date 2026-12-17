import Foundation
import Darwin
import Security

enum GuardPhase: String, Codable {
    case normal
    case pending
    case recoveryOpen
    case wiping
    case wiped
}

struct BootstrapClockSample: Equatable {
    let wallUtcMs: Int64
    let uptimeMs: Int64
    let bootToken: String
    let bootTokenReliable: Bool
}

enum BootstrapWipePolicy {
    static let maximumPendingMs: Int64 = 10_800_000
    static let rollbackToleranceMs: Int64 = 2_000
}

enum BootstrapGuardError: Error, Equatable {
    case invalidTransition
}

struct BootstrapWipeState: Codable, Equatable {
    var phase: GuardPhase
    var recoveryLaunches: Int
    var deadlineWallMs: Int64?
    var triggeredUptimeMs: Int64?
    var lastObservedWallMs: Int64?
    var bootToken: String?

    static let normal = BootstrapWipeState(
        phase: .normal,
        recoveryLaunches: 0,
        deadlineWallMs: nil,
        triggeredUptimeMs: nil,
        lastObservedWallMs: nil,
        bootToken: nil
    )

    static let wiped = BootstrapWipeState(
        phase: .wiped,
        recoveryLaunches: 0,
        deadlineWallMs: nil,
        triggeredUptimeMs: nil,
        lastObservedWallMs: nil,
        bootToken: nil
    )
}

enum VaultSystemBootstrapClock {
    static func current() -> BootstrapClockSample {
        let wallMs = Int64((Date().timeIntervalSince1970 * 1000).rounded(.down))
        let uptimeMs = Int64((ProcessInfo.processInfo.systemUptime * 1000).rounded(.down))
        if let token = bootSessionUUID() {
            return BootstrapClockSample(
                wallUtcMs: wallMs,
                uptimeMs: uptimeMs,
                bootToken: token,
                bootTokenReliable: true
            )
        }
        return BootstrapClockSample(
            wallUtcMs: wallMs,
            uptimeMs: uptimeMs,
            bootToken: "fallback-\(wallMs - uptimeMs)",
            bootTokenReliable: false
        )
    }

    private static func bootSessionUUID() -> String? {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0,
              size > 0 else {
            return nil
        }
        var buffer = [CChar](repeating: 0, count: size)
        var readSize = size
        let status = buffer.withUnsafeMutableBytes { raw -> Int32 in
            guard let base = raw.baseAddress else {
                return -1
            }
            return sysctlbyname("kern.bootsessionuuid", base, &readSize, nil, 0)
        }
        guard status == 0 else {
            return nil
        }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        guard let token = String(bytes: bytes, encoding: .utf8) else {
            return nil
        }
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

struct VaultSandboxEraser {
    let vaultRoot: URL
    let preservedStateAccount: String
    var additionalURLs: [URL] = []

    func erase() throws {
        try Self.deleteVaultKeychainItems(except: preservedStateAccount)
        let fm = FileManager.default
        for url in [vaultRoot] + additionalURLs {
            if fm.fileExists(atPath: url.path) {
                try fm.removeItem(at: url)
            }
        }
    }

    private static func deleteVaultKeychainItems(except preservedAccount: String) throws {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "private_vault.security",
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return
        }
        guard status == errSecSuccess else {
            throw VaultSecurityError.keychain(status)
        }
        guard let items = result as? [[String: Any]] else {
            throw VaultSecurityError.keychain(errSecDecode)
        }
        for attributes in items {
            guard let account = attributes[kSecAttrAccount as String] as? String,
                  account != preservedAccount else {
                continue
            }
            let deleteQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "private_vault.security",
                kSecAttrAccount as String: account
            ]
            let deleteStatus = SecItemDelete(deleteQuery as CFDictionary)
            guard deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound else {
                throw VaultSecurityError.keychain(deleteStatus)
            }
        }
    }
}

final class VaultBootstrapGuard {
    private let stateAccount: String
    private let clock: () -> BootstrapClockSample
    private let eraseHandler: () throws -> Void
    private let lock = NSLock()

    init(
        stateAccount: String = "vault.wipe-state.v1",
        clock: @escaping () -> BootstrapClockSample = VaultSystemBootstrapClock.current,
        eraseHandler: @escaping () throws -> Void
    ) {
        self.stateAccount = stateAccount
        self.clock = clock
        self.eraseHandler = eraseHandler
    }

    convenience init(
        vaultRoot: URL,
        stateAccount: String = "vault.wipe-state.v1",
        clock: @escaping () -> BootstrapClockSample = VaultSystemBootstrapClock.current,
        additionalURLs: [URL] = []
    ) {
        self.init(stateAccount: stateAccount, clock: clock) {
            let eraser = VaultSandboxEraser(
                vaultRoot: vaultRoot,
                preservedStateAccount: stateAccount,
                additionalURLs: additionalURLs
            )
            try eraser.erase()
        }
    }

    func currentPhase() throws -> GuardPhase {
        lock.lock()
        defer { lock.unlock() }
        return try loadOrFailClosed().phase
    }

    func trigger(sample supplied: BootstrapClockSample? = nil) throws {
        lock.lock()
        defer { lock.unlock() }
        var state = try loadOrFailClosed()
        guard state.phase == .normal else {
            throw BootstrapGuardError.invalidTransition
        }
        let sample = supplied ?? clock()
        state = BootstrapWipeState(
            phase: .pending,
            recoveryLaunches: 0,
            deadlineWallMs: sample.wallUtcMs + BootstrapWipePolicy.maximumPendingMs,
            triggeredUptimeMs: sample.uptimeMs,
            lastObservedWallMs: sample.wallUtcMs,
            bootToken: sample.bootToken
        )
        try save(state)
    }

    @discardableResult
    func onColdStart(sample supplied: BootstrapClockSample? = nil) throws -> GuardPhase {
        lock.lock()
        defer { lock.unlock() }
        let sample = supplied ?? clock()
        var state = try loadOrFailClosed()
        switch state.phase {
        case .normal, .wiped:
            return state.phase
        case .wiping:
            return try performWipe(&state)
        case .pending, .recoveryOpen:
            state = observe(state, sample: sample)
            if state.phase == .wiping {
                try save(state)
                return try performWipe(&state)
            }
            if state.phase == .recoveryOpen || state.recoveryLaunches >= 1 {
                state.phase = .wiping
                try save(state)
                return try performWipe(&state)
            }
            state.phase = .recoveryOpen
            state.recoveryLaunches = 1
            try save(state)
            return .recoveryOpen
        }
    }

    @discardableResult
    func onForegroundTick(sample supplied: BootstrapClockSample? = nil) throws -> GuardPhase {
        lock.lock()
        defer { lock.unlock() }
        let sample = supplied ?? clock()
        var state = try loadOrFailClosed()
        switch state.phase {
        case .normal, .wiped:
            return state.phase
        case .wiping:
            return try performWipe(&state)
        case .pending, .recoveryOpen:
            let observed = observe(state, sample: sample)
            if observed.phase == .wiping {
                var next = observed
                try save(next)
                return try performWipe(&next)
            }
            if observed != state {
                try save(observed)
            }
            return observed.phase
        }
    }

    func completeRecoveryCommit() throws {
        lock.lock()
        defer { lock.unlock() }
        var state = try loadOrFailClosed()
        guard state.phase == .recoveryOpen else {
            throw BootstrapGuardError.invalidTransition
        }
        state = observe(state, sample: clock())
        if state.phase == .wiping {
            try save(state)
            _ = try performWipe(&state)
            throw BootstrapGuardError.invalidTransition
        }
        try VaultKeychain.delete(account: stateAccount)
    }

    func beginNewVaultAfterWipe() throws {
        lock.lock()
        defer { lock.unlock() }
        let state = try loadOrFailClosed()
        guard state.phase == .wiped else {
            throw BootstrapGuardError.invalidTransition
        }
        try VaultKeychain.delete(account: stateAccount)
    }

    func wipeImmediately() throws {
        lock.lock()
        defer { lock.unlock() }
        var state = try loadOrFailClosed()
        state.phase = .wiping
        try save(state)
        _ = try performWipe(&state)
    }

    private func observe(
        _ original: BootstrapWipeState,
        sample: BootstrapClockSample
    ) -> BootstrapWipeState {
        guard original.phase == .pending || original.phase == .recoveryOpen else {
            return original
        }
        var state = original
        guard sample.bootTokenReliable,
              let deadline = state.deadlineWallMs,
              let triggeredUptime = state.triggeredUptimeMs,
              let lastWall = state.lastObservedWallMs,
              let token = state.bootToken,
              !token.isEmpty else {
            return wiping(state)
        }
        let rollback = sample.wallUtcMs + BootstrapWipePolicy.rollbackToleranceMs < lastWall
        let wrongBoot = sample.bootToken != token || sample.uptimeMs < triggeredUptime
        let expired = sample.wallUtcMs >= deadline ||
            sample.uptimeMs - triggeredUptime >= BootstrapWipePolicy.maximumPendingMs
        if rollback || wrongBoot || expired {
            return wiping(state)
        }
        if sample.wallUtcMs > lastWall {
            state.lastObservedWallMs = sample.wallUtcMs
        }
        return state
    }

    private func wiping(_ original: BootstrapWipeState) -> BootstrapWipeState {
        var state = original
        state.phase = .wiping
        return state
    }

    private func performWipe(_ state: inout BootstrapWipeState) throws -> GuardPhase {
        if state.phase != .wiping {
            state.phase = .wiping
            try save(state)
        }
        try eraseHandler()
        state = .wiped
        try save(state)
        return .wiped
    }

    private func loadOrFailClosed() throws -> BootstrapWipeState {
        guard let data = try VaultKeychain.read(account: stateAccount) else {
            return .normal
        }
        do {
            return try JSONDecoder().decode(BootstrapWipeState.self, from: data)
        } catch {
            let wipingState = BootstrapWipeState(
                phase: .wiping,
                recoveryLaunches: 0,
                deadlineWallMs: nil,
                triggeredUptimeMs: nil,
                lastObservedWallMs: nil,
                bootToken: nil
            )
            try save(wipingState)
            return wipingState
        }
    }

    private func save(_ state: BootstrapWipeState) throws {
        let data = try JSONEncoder().encode(state)
        try VaultKeychain.set(data, account: stateAccount)
    }
}
