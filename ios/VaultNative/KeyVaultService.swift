import Foundation

enum VaultUnlockMethod: String, Codable {
    case pin6
    case pattern
}

struct VaultKeyMaterial: Equatable {
    let vaultId: Data
    let keyEpoch: UInt32
    let dek: Data
    let libraryIndexKey: Data
    let trashIndexKey: Data?
}

struct VaultMasterSlot: Codable, Equatable {
    let kdf: VaultKDFParameters
    let generation: String
    let wrappedDEK: Data
    let wrappedLibraryIndex: Data
    let wrappedTrashIndex: Data
}

struct VaultRecoverySlot: Codable, Equatable {
    let kdf: VaultKDFParameters
    let generation: String
    let wrappedDEK: Data
    let wrappedLibraryIndex: Data
    let wrappedTrashIndex: Data
}

struct VaultUnlockSlot: Codable, Equatable {
    let method: VaultUnlockMethod
    let kdf: VaultKDFParameters
    let generation: String
    let wrappedLibraryIndex: Data
}

struct VaultTrashSlot: Codable, Equatable {
    let kdf: VaultKDFParameters
    let generation: String
    let wrappedTrashIndex: Data
}

struct VaultBackupSlot: Codable, Equatable {
    let importSalt: Data
    let wrappedBKImport: Data
    let wrappedBKDevice: Data
}

struct VaultBackupExportConfig: Equatable {
    let vaultId: Data
    let keyEpoch: UInt32
    let masterKDF: VaultKDFParameters
    let recoveryKDF: VaultKDFParameters
    let importSalt: Data
    let wrappedBKImport: Data
}

struct VaultBootstrap: Codable, Equatable {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let vaultId: Data
    let createdAtUtcMs: Int64
    let keyEpoch: UInt32
    let revision: UInt64
    let libraryIndexWrapsDEK: Data
    let master: VaultMasterSlot
    let recovery: VaultRecoverySlot
    let unlock: VaultUnlockSlot
    let trash: VaultTrashSlot
    let backup: VaultBackupSlot

    func validate() throws {
        guard schemaVersion == VaultBootstrap.currentSchemaVersion,
              vaultId.count == VaultCryptoConstants.idBytes,
              createdAtUtcMs >= 0,
              keyEpoch > 0,
              revision > 0 else {
            throw KeyVaultError.corruptedVault
        }
        let expected = VaultKeyEnvelope.wrappedKeyByteCount
        let wrappedValues = [
            libraryIndexWrapsDEK,
            master.wrappedDEK, master.wrappedLibraryIndex, master.wrappedTrashIndex,
            recovery.wrappedDEK, recovery.wrappedLibraryIndex, recovery.wrappedTrashIndex,
            unlock.wrappedLibraryIndex, trash.wrappedTrashIndex,
            backup.wrappedBKImport, backup.wrappedBKDevice
        ]
        guard wrappedValues.allSatisfy({ $0.count == expected }) else {
            throw KeyVaultError.corruptedVault
        }
        let generations = [
            master.generation, recovery.generation, unlock.generation, trash.generation
        ]
        guard generations.allSatisfy({ !$0.isEmpty && $0.count <= 128 }),
              backup.importSalt.count == 16 else {
            throw KeyVaultError.corruptedVault
        }
    }
}

enum KeyVaultError: Error, Equatable {
    case vaultAlreadyExists
    case vaultNotFound
    case invalidInput
    case invalidCredential(lockRemainingMs: Int64)
    case recoveryKeyConfirmationMismatch
    case planNotFound
    case planNotConfirmed
    case stalePlan
    case corruptedVault
    case storageFailure
    case passwordReused
}

struct VaultCreateRequest {
    let masterPassword: String
    let unlockSecret: String
    let unlockMethod: VaultUnlockMethod
    let trashPIN: String
    let createdAtUtcMs: Int64
}

struct VaultKeyPlanInfo: Equatable {
    let planId: UUID
    let recoveryKeyDisplay: String
}

private enum VaultPlanKind {
    case create
    case fullRotation
}

private struct PendingVaultPlan {
    let kind: VaultPlanKind
    let bootstrap: VaultBootstrap
    let material: VaultKeyMaterial
    let recoveryKey: VaultRecoveryKey
    let baseRevision: UInt64?
    var confirmed: Bool
}

struct VaultBootstrapStore {
    let fileURL: URL

    func exists() -> Bool {
        FileManager.default.fileExists(atPath: fileURL.path)
    }

    func load() throws -> VaultBootstrap? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else {
            return nil
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let bootstrap = try JSONDecoder().decode(VaultBootstrap.self, from: data)
            try bootstrap.validate()
            return bootstrap
        } catch let error as KeyVaultError {
            throw error
        } catch {
            throw KeyVaultError.corruptedVault
        }
    }

    func save(_ bootstrap: VaultBootstrap) throws {
        try bootstrap.validate()
        let fm = FileManager.default
        do {
            try fm.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: nil
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(bootstrap)
            try data.write(to: fileURL, options: .atomic)
            try? fm.setAttributes(
                [.protectionKey: FileProtectionType.complete],
                ofItemAtPath: fileURL.path
            )
            var target = fileURL
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? target.setResourceValues(values)
        } catch {
            throw KeyVaultError.storageFailure
        }
    }
}

final class KeyVaultService {
    private let store: VaultBootstrapStore
    private let limiter: VaultAttemptLimiter
    private let iterations: UInt32
    private let lock = NSLock()
    private var plans: [UUID: PendingVaultPlan] = [:]

    init(
        store: VaultBootstrapStore,
        limiter: VaultAttemptLimiter = VaultAttemptLimiter(),
        iterations: UInt32 = VaultKDF.defaultIterations
    ) throws {
        guard iterations >= VaultKDF.minimumIterations,
              iterations <= VaultKDF.maximumIterations else {
            throw KeyVaultError.invalidInput
        }
        self.store = store
        self.limiter = limiter
        self.iterations = iterations
    }

    var vaultExists: Bool {
        store.exists()
    }

    func beginCreate(_ request: VaultCreateRequest) throws -> VaultKeyPlanInfo {
        lock.lock()
        defer { lock.unlock() }
        guard !store.exists() else {
            throw KeyVaultError.vaultAlreadyExists
        }
        guard request.createdAtUtcMs >= 0 else {
            throw KeyVaultError.invalidInput
        }
        let built = try buildKeys(
            existing: nil,
            masterPassword: request.masterPassword,
            unlockSecret: request.unlockSecret,
            unlockMethod: request.unlockMethod,
            trashPIN: request.trashPIN,
            nowUtcMs: request.createdAtUtcMs
        )
        let planId = UUID()
        plans[planId] = PendingVaultPlan(
            kind: .create,
            bootstrap: built.bootstrap,
            material: built.material,
            recoveryKey: built.recoveryKey,
            baseRevision: nil,
            confirmed: false
        )
        return VaultKeyPlanInfo(
            planId: planId,
            recoveryKeyDisplay: built.recoveryKey.display
        )
    }

    func confirmRecoveryKey(planId: UUID, entered: String) throws -> VaultKeyMaterial {
        lock.lock()
        defer { lock.unlock() }
        guard var plan = plans[planId] else {
            throw KeyVaultError.planNotFound
        }
        guard let parsed = VaultRecoveryKeyCodec.parse(entered),
              parsed.compact == plan.recoveryKey.compact else {
            throw KeyVaultError.recoveryKeyConfirmationMismatch
        }
        plan.confirmed = true
        plans[planId] = plan
        return plan.material
    }

    func commitPlan(planId: UUID) throws -> VaultBootstrap {
        lock.lock()
        defer { lock.unlock() }
        guard let plan = plans[planId] else {
            throw KeyVaultError.planNotFound
        }
        guard plan.confirmed else {
            throw KeyVaultError.planNotConfirmed
        }
        switch plan.kind {
        case .create:
            guard !store.exists() else {
                throw KeyVaultError.vaultAlreadyExists
            }
        case .fullRotation:
            guard let current = try store.load() else {
                throw KeyVaultError.vaultNotFound
            }
            guard current.vaultId == plan.bootstrap.vaultId,
                  current.revision == plan.baseRevision,
                  current.keyEpoch < UInt32.max,
                  plan.bootstrap.keyEpoch == current.keyEpoch + 1 else {
                throw KeyVaultError.stalePlan
            }
        }
        try store.save(plan.bootstrap)
        plans.removeValue(forKey: planId)
        return plan.bootstrap
    }

    func discardPlan(planId: UUID) {
        lock.lock()
        defer { lock.unlock() }
        plans.removeValue(forKey: planId)
    }

    func unlockWithUnlockSecret(
        secret: String,
        at sample: VaultClockSample
    ) throws -> VaultKeyMaterial {
        lock.lock()
        defer { lock.unlock() }
        let bootstrap = try requireBootstrap()
        return try verifyUnlockSecret(secret, bootstrap: bootstrap, at: sample)
    }

    func unlockWithMasterPassword(
        password: String,
        at sample: VaultClockSample
    ) throws -> VaultKeyMaterial {
        lock.lock()
        defer { lock.unlock() }
        let bootstrap = try requireBootstrap()
        return try verifyMasterPassword(password, bootstrap: bootstrap, at: sample)
    }

    func unlockWithRecoveryKey(
        recoveryKey: String,
        at sample: VaultClockSample
    ) throws -> VaultKeyMaterial {
        lock.lock()
        defer { lock.unlock() }
        let bootstrap = try requireBootstrap()
        return try verifyRecoveryKey(recoveryKey, bootstrap: bootstrap, at: sample)
    }

    func unlockTrash(
        pin: String,
        at sample: VaultClockSample
    ) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        let bootstrap = try requireBootstrap()
        let scope = AttemptScope.trash
        let generation = bootstrap.trash.generation
        try limiter.checkAllowed(scope: scope, generation: generation, at: sample)
        guard let pinData = Self.sixDigitData(pin) else {
            try rejected(scope: scope, generation: generation, at: sample)
        }
        do {
            let deviceFactor = try VaultDeviceFactorStore.loadOrCreate()
            let kek = try VaultKDF.deriveDeviceBoundKEK(
                secret: pinData,
                parameters: bootstrap.trash.kdf,
                deviceFactor: deviceFactor
            )
            let aad = try VaultAAD.wrap(
                role: .trashToTrashIndex,
                vaultId: bootstrap.vaultId,
                keyEpoch: bootstrap.keyEpoch,
                extra: bootstrap.trash.kdf.canonicalDigest()
            )
            let key = try VaultKeyEnvelope.unwrapKey(
                bootstrap.trash.wrappedTrashIndex,
                using: kek,
                aad: aad
            )
            try limiter.registerSuccess(scope: scope, generation: generation)
            return key
        } catch let error as VaultSecurityError
            where error == .authenticationFailed || error == .invalidWrappedKey {
            try rejected(scope: scope, generation: generation, at: sample)
        }
    }

    func unlockAttemptStatus(at sample: VaultClockSample) throws -> AttemptOutcome {
        lock.lock()
        defer { lock.unlock() }
        let bootstrap = try requireBootstrap()
        return try limiter.status(scope: .unlock, generation: bootstrap.unlock.generation, at: sample)
    }

    func trashAttemptStatus(at sample: VaultClockSample) throws -> AttemptOutcome {
        lock.lock()
        defer { lock.unlock() }
        let bootstrap = try requireBootstrap()
        return try limiter.status(scope: .trash, generation: bootstrap.trash.generation, at: sample)
    }

    func verifyResetMasterPassword(_ password: String, at sample: VaultClockSample) throws {
        lock.lock()
        defer { lock.unlock() }
        let bootstrap = try requireBootstrap()
        _ = try verifyMasterPassword(password, bootstrap: bootstrap, at: sample)
    }

    func verifyResetRecoveryKey(_ recoveryKey: String, at sample: VaultClockSample) throws {
        lock.lock()
        defer { lock.unlock() }
        let bootstrap = try requireBootstrap()
        _ = try verifyRecoveryKey(recoveryKey, bootstrap: bootstrap, at: sample)
    }

    func backupExportConfig() throws -> VaultBackupExportConfig {
        lock.lock()
        defer { lock.unlock() }
        let bootstrap = try requireBootstrap()
        return VaultBackupExportConfig(
            vaultId: bootstrap.vaultId,
            keyEpoch: bootstrap.keyEpoch,
            masterKDF: bootstrap.master.kdf,
            recoveryKDF: bootstrap.recovery.kdf,
            importSalt: bootstrap.backup.importSalt,
            wrappedBKImport: bootstrap.backup.wrappedBKImport
        )
    }

    func backupOperatorKeyForDevice() throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        let bootstrap = try requireBootstrap()
        let deviceFactor = try VaultDeviceFactorStore.loadOrCreate()
        let wrappingKey = try VaultKDF.hkdfSHA256(
            inputKeyMaterial: deviceFactor,
            salt: bootstrap.backup.importSalt,
            info: Data("pv-bk-device-wrap-v1".utf8),
            outputByteCount: VaultCryptoConstants.keyBytes
        )
        let aad = try VaultAAD.wrap(
            role: .deviceToBK,
            vaultId: bootstrap.vaultId,
            keyEpoch: bootstrap.keyEpoch,
            extra: bootstrap.backup.importSalt
        )
        return try VaultKeyEnvelope.unwrapKey(
            bootstrap.backup.wrappedBKDevice,
            using: wrappingKey,
            aad: aad
        )
    }

    func beginFullRotation(
        currentMasterPassword: String,
        newMasterPassword: String,
        newUnlockSecret: String,
        newUnlockMethod: VaultUnlockMethod,
        newTrashPIN: String,
        at sample: VaultClockSample
    ) throws -> VaultKeyPlanInfo {
        lock.lock()
        defer { lock.unlock() }
        let existing = try requireBootstrap()
        _ = try verifyMasterPassword(currentMasterPassword, bootstrap: existing, at: sample)
        guard newMasterPassword != currentMasterPassword else {
            throw KeyVaultError.passwordReused
        }
        try ensureNewCredentialsAreDistinct(
            existing: existing,
            newMasterPassword: newMasterPassword,
            newUnlockSecret: newUnlockSecret,
            newTrashPIN: newTrashPIN,
            checkMasterPassword: false
        )
        return try makeRotationPlan(
            existing: existing,
            newMasterPassword: newMasterPassword,
            newUnlockSecret: newUnlockSecret,
            newUnlockMethod: newUnlockMethod,
            newTrashPIN: newTrashPIN,
            nowUtcMs: Int64(Date().timeIntervalSince1970 * 1000)
        )
    }

    func beginFullRotationUsingRecoveryKey(
        currentRecoveryKey: String,
        newMasterPassword: String,
        newUnlockSecret: String,
        newUnlockMethod: VaultUnlockMethod,
        newTrashPIN: String,
        at sample: VaultClockSample
    ) throws -> VaultKeyPlanInfo {
        lock.lock()
        defer { lock.unlock() }
        let existing = try requireBootstrap()
        _ = try verifyRecoveryKey(currentRecoveryKey, bootstrap: existing, at: sample)
        try ensureNewCredentialsAreDistinct(
            existing: existing,
            newMasterPassword: newMasterPassword,
            newUnlockSecret: newUnlockSecret,
            newTrashPIN: newTrashPIN,
            checkMasterPassword: true
        )
        return try makeRotationPlan(
            existing: existing,
            newMasterPassword: newMasterPassword,
            newUnlockSecret: newUnlockSecret,
            newUnlockMethod: newUnlockMethod,
            newTrashPIN: newTrashPIN,
            nowUtcMs: Int64(Date().timeIntervalSince1970 * 1000)
        )
    }

    private func ensureNewCredentialsAreDistinct(
        existing: VaultBootstrap,
        newMasterPassword: String,
        newUnlockSecret: String,
        newTrashPIN: String,
        checkMasterPassword: Bool
    ) throws {
        guard newUnlockSecret != newTrashPIN,
              newMasterPassword != newUnlockSecret,
              newMasterPassword != newTrashPIN else {
            throw KeyVaultError.passwordReused
        }
        if checkMasterPassword && masterPasswordMatches(newMasterPassword, bootstrap: existing) {
            throw KeyVaultError.passwordReused
        }
        if unlockSecretMatches(newUnlockSecret, bootstrap: existing) {
            throw KeyVaultError.passwordReused
        }
        if trashPINMatches(newTrashPIN, bootstrap: existing) {
            throw KeyVaultError.passwordReused
        }
    }

    private func masterPasswordMatches(_ password: String, bootstrap: VaultBootstrap) -> Bool {
        guard let secret = Self.masterPasswordData(password) else { return false }
        do {
            let kek = try VaultKDF.deriveKey(secret: secret, parameters: bootstrap.master.kdf)
            _ = try VaultKeyEnvelope.unwrapKey(
                bootstrap.master.wrappedLibraryIndex,
                using: kek,
                aad: try VaultAAD.wrap(
                    role: .masterToLibraryIndex,
                    vaultId: bootstrap.vaultId,
                    keyEpoch: bootstrap.keyEpoch,
                    extra: bootstrap.master.kdf.canonicalDigest()
                )
            )
            return true
        } catch {
            return false
        }
    }

    private func unlockSecretMatches(_ secret: String, bootstrap: VaultBootstrap) -> Bool {
        guard let secretData = Self.unlockSecretData(secret, method: bootstrap.unlock.method) else {
            return false
        }
        do {
            let deviceFactor = try VaultDeviceFactorStore.loadOrCreate()
            let kek = try VaultKDF.deriveDeviceBoundKEK(
                secret: secretData,
                parameters: bootstrap.unlock.kdf,
                deviceFactor: deviceFactor
            )
            _ = try VaultKeyEnvelope.unwrapKey(
                bootstrap.unlock.wrappedLibraryIndex,
                using: kek,
                aad: try VaultAAD.wrap(
                    role: .unlockToLibraryIndex,
                    vaultId: bootstrap.vaultId,
                    keyEpoch: bootstrap.keyEpoch,
                    extra: bootstrap.unlock.kdf.canonicalDigest()
                )
            )
            return true
        } catch {
            return false
        }
    }

    private func trashPINMatches(_ pin: String, bootstrap: VaultBootstrap) -> Bool {
        guard let pinData = Self.sixDigitData(pin) else { return false }
        do {
            let deviceFactor = try VaultDeviceFactorStore.loadOrCreate()
            let kek = try VaultKDF.deriveDeviceBoundKEK(
                secret: pinData,
                parameters: bootstrap.trash.kdf,
                deviceFactor: deviceFactor
            )
            _ = try VaultKeyEnvelope.unwrapKey(
                bootstrap.trash.wrappedTrashIndex,
                using: kek,
                aad: try VaultAAD.wrap(
                    role: .trashToTrashIndex,
                    vaultId: bootstrap.vaultId,
                    keyEpoch: bootstrap.keyEpoch,
                    extra: bootstrap.trash.kdf.canonicalDigest()
                )
            )
            return true
        } catch {
            return false
        }
    }

    private func makeRotationPlan(
        existing: VaultBootstrap,
        newMasterPassword: String,
        newUnlockSecret: String,
        newUnlockMethod: VaultUnlockMethod,
        newTrashPIN: String,
        nowUtcMs: Int64
    ) throws -> VaultKeyPlanInfo {
        guard existing.keyEpoch < UInt32.max, existing.revision < UInt64.max else {
            throw KeyVaultError.invalidInput
        }
        let built = try buildKeys(
            existing: existing,
            masterPassword: newMasterPassword,
            unlockSecret: newUnlockSecret,
            unlockMethod: newUnlockMethod,
            trashPIN: newTrashPIN,
            nowUtcMs: nowUtcMs
        )
        let planId = UUID()
        plans[planId] = PendingVaultPlan(
            kind: .fullRotation,
            bootstrap: built.bootstrap,
            material: built.material,
            recoveryKey: built.recoveryKey,
            baseRevision: existing.revision,
            confirmed: false
        )
        return VaultKeyPlanInfo(
            planId: planId,
            recoveryKeyDisplay: built.recoveryKey.display
        )
    }

    private func verifyMasterPassword(
        _ password: String,
        bootstrap: VaultBootstrap,
        at sample: VaultClockSample
    ) throws -> VaultKeyMaterial {
        let scope = AttemptScope.masterPassword
        let generation = bootstrap.master.generation
        try limiter.checkAllowed(scope: scope, generation: generation, at: sample)
        guard let secret = Self.masterPasswordData(password) else {
            try rejected(scope: scope, generation: generation, at: sample)
        }
        do {
            let kek = try VaultKDF.deriveKey(secret: secret, parameters: bootstrap.master.kdf)
            let extra = bootstrap.master.kdf.canonicalDigest()
            let libraryKey = try VaultKeyEnvelope.unwrapKey(
                bootstrap.master.wrappedLibraryIndex,
                using: kek,
                aad: try VaultAAD.wrap(
                    role: .masterToLibraryIndex,
                    vaultId: bootstrap.vaultId,
                    keyEpoch: bootstrap.keyEpoch,
                    extra: extra
                )
            )
            let dek = try VaultKeyEnvelope.unwrapKey(
                bootstrap.master.wrappedDEK,
                using: kek,
                aad: try VaultAAD.wrap(
                    role: .masterToDEK,
                    vaultId: bootstrap.vaultId,
                    keyEpoch: bootstrap.keyEpoch,
                    extra: extra
                )
            )
            let trashKey = try VaultKeyEnvelope.unwrapKey(
                bootstrap.master.wrappedTrashIndex,
                using: kek,
                aad: try VaultAAD.wrap(
                    role: .masterToTrashIndex,
                    vaultId: bootstrap.vaultId,
                    keyEpoch: bootstrap.keyEpoch,
                    extra: extra
                )
            )
            try limiter.registerSuccess(scope: scope, generation: generation)
            return VaultKeyMaterial(
                vaultId: bootstrap.vaultId,
                keyEpoch: bootstrap.keyEpoch,
                dek: dek,
                libraryIndexKey: libraryKey,
                trashIndexKey: trashKey
            )
        } catch let error as VaultSecurityError
            where error == .authenticationFailed || error == .invalidWrappedKey {
            try rejected(scope: scope, generation: generation, at: sample)
        }
    }

    private func verifyRecoveryKey(
        _ recoveryKey: String,
        bootstrap: VaultBootstrap,
        at sample: VaultClockSample
    ) throws -> VaultKeyMaterial {
        let scope = AttemptScope.recoveryKey
        let generation = bootstrap.recovery.generation
        try limiter.checkAllowed(scope: scope, generation: generation, at: sample)
        guard let parsed = VaultRecoveryKeyCodec.parse(recoveryKey) else {
            try rejected(scope: scope, generation: generation, at: sample)
        }
        do {
            let kek = try VaultKDF.deriveKey(
                secret: parsed.secretBytes,
                parameters: bootstrap.recovery.kdf
            )
            let extra = bootstrap.recovery.kdf.canonicalDigest()
            let libraryKey = try VaultKeyEnvelope.unwrapKey(
                bootstrap.recovery.wrappedLibraryIndex,
                using: kek,
                aad: try VaultAAD.wrap(
                    role: .recoveryToLibraryIndex,
                    vaultId: bootstrap.vaultId,
                    keyEpoch: bootstrap.keyEpoch,
                    extra: extra
                )
            )
            let dek = try VaultKeyEnvelope.unwrapKey(
                bootstrap.recovery.wrappedDEK,
                using: kek,
                aad: try VaultAAD.wrap(
                    role: .recoveryToDEK,
                    vaultId: bootstrap.vaultId,
                    keyEpoch: bootstrap.keyEpoch,
                    extra: extra
                )
            )
            let trashKey = try VaultKeyEnvelope.unwrapKey(
                bootstrap.recovery.wrappedTrashIndex,
                using: kek,
                aad: try VaultAAD.wrap(
                    role: .recoveryToTrashIndex,
                    vaultId: bootstrap.vaultId,
                    keyEpoch: bootstrap.keyEpoch,
                    extra: extra
                )
            )
            try limiter.registerSuccess(scope: scope, generation: generation)
            return VaultKeyMaterial(
                vaultId: bootstrap.vaultId,
                keyEpoch: bootstrap.keyEpoch,
                dek: dek,
                libraryIndexKey: libraryKey,
                trashIndexKey: trashKey
            )
        } catch let error as VaultSecurityError
            where error == .authenticationFailed || error == .invalidWrappedKey {
            try rejected(scope: scope, generation: generation, at: sample)
        }
    }

    private func verifyUnlockSecret(
        _ secret: String,
        bootstrap: VaultBootstrap,
        at sample: VaultClockSample
    ) throws -> VaultKeyMaterial {
        let scope = AttemptScope.unlock
        let generation = bootstrap.unlock.generation
        try limiter.checkAllowed(scope: scope, generation: generation, at: sample)
        guard let secretData = Self.unlockSecretData(secret, method: bootstrap.unlock.method) else {
            try rejected(scope: scope, generation: generation, at: sample)
        }
        do {
            let deviceFactor = try VaultDeviceFactorStore.loadOrCreate()
            let kek = try VaultKDF.deriveDeviceBoundKEK(
                secret: secretData,
                parameters: bootstrap.unlock.kdf,
                deviceFactor: deviceFactor
            )
            let libraryKey = try VaultKeyEnvelope.unwrapKey(
                bootstrap.unlock.wrappedLibraryIndex,
                using: kek,
                aad: try VaultAAD.wrap(
                    role: .unlockToLibraryIndex,
                    vaultId: bootstrap.vaultId,
                    keyEpoch: bootstrap.keyEpoch,
                    extra: bootstrap.unlock.kdf.canonicalDigest()
                )
            )
            let dek = try VaultKeyEnvelope.unwrapKey(
                bootstrap.libraryIndexWrapsDEK,
                using: libraryKey,
                aad: try VaultAAD.wrap(
                    role: .libraryIndexToDEK,
                    vaultId: bootstrap.vaultId,
                    keyEpoch: bootstrap.keyEpoch
                )
            )
            try limiter.registerSuccess(scope: scope, generation: generation)
            return VaultKeyMaterial(
                vaultId: bootstrap.vaultId,
                keyEpoch: bootstrap.keyEpoch,
                dek: dek,
                libraryIndexKey: libraryKey,
                trashIndexKey: nil
            )
        } catch let error as VaultSecurityError
            where error == .authenticationFailed || error == .invalidWrappedKey {
            try rejected(scope: scope, generation: generation, at: sample)
        }
    }

    private func buildKeys(
        existing: VaultBootstrap?,
        masterPassword: String,
        unlockSecret: String,
        unlockMethod: VaultUnlockMethod,
        trashPIN: String,
        nowUtcMs: Int64
    ) throws -> (bootstrap: VaultBootstrap, material: VaultKeyMaterial, recoveryKey: VaultRecoveryKey) {
        guard let masterData = Self.masterPasswordData(masterPassword),
              let unlockData = Self.unlockSecretData(unlockSecret, method: unlockMethod),
              let trashData = Self.sixDigitData(trashPIN),
              nowUtcMs >= 0 else {
            throw KeyVaultError.invalidInput
        }

        let vaultId: Data
        let keyEpoch: UInt32
        let revision: UInt64
        let createdAtUtcMs: Int64
        if let existing = existing {
            guard existing.keyEpoch < UInt32.max, existing.revision < UInt64.max else {
                throw KeyVaultError.invalidInput
            }
            vaultId = existing.vaultId
            keyEpoch = existing.keyEpoch + 1
            revision = existing.revision + 1
            createdAtUtcMs = existing.createdAtUtcMs
        } else {
            vaultId = try VaultRandom.bytes(VaultCryptoConstants.idBytes)
            keyEpoch = 1
            revision = 1
            createdAtUtcMs = nowUtcMs
        }

        let dek = try VaultRandom.bytes(VaultCryptoConstants.keyBytes)
        let libraryKey = try VaultRandom.bytes(VaultCryptoConstants.keyBytes)
        let trashKey = try VaultRandom.bytes(VaultCryptoConstants.keyBytes)
        let recoveryKey = try VaultRecoveryKeyCodec.generate()

        let masterKDF = try VaultKDFParameters(
            iterations: iterations,
            salt: try VaultRandom.bytes(16)
        )
        let recoveryKDF = try VaultKDFParameters(
            iterations: iterations,
            salt: try VaultRandom.bytes(16)
        )
        let unlockKDF = try VaultKDFParameters(
            iterations: iterations,
            salt: try VaultRandom.bytes(16)
        )
        let trashKDF = try VaultKDFParameters(
            iterations: iterations,
            salt: try VaultRandom.bytes(16)
        )

        let deviceFactor = try VaultDeviceFactorStore.loadOrCreate()
        let masterKEK = try VaultKDF.deriveKey(secret: masterData, parameters: masterKDF)
        let recoveryKEK = try VaultKDF.deriveKey(
            secret: recoveryKey.secretBytes,
            parameters: recoveryKDF
        )
        let unlockKEK = try VaultKDF.deriveDeviceBoundKEK(
            secret: unlockData,
            parameters: unlockKDF,
            deviceFactor: deviceFactor
        )
        let trashKEK = try VaultKDF.deriveDeviceBoundKEK(
            secret: trashData,
            parameters: trashKDF,
            deviceFactor: deviceFactor
        )

        let backupKey = try VaultRandom.bytes(VaultCryptoConstants.keyBytes)
        let importSalt = try VaultRandom.bytes(16)
        var importMaterial = masterKEK
        importMaterial.append(recoveryKEK)
        let importKEK = try VaultKDF.hkdfSHA256(
            inputKeyMaterial: importMaterial,
            salt: importSalt,
            info: Data("pv-backup-import-v1".utf8),
            outputByteCount: VaultCryptoConstants.keyBytes
        )
        var importAADExtra = masterKDF.canonicalDigest()
        importAADExtra.append(recoveryKDF.canonicalDigest())
        let wrappedBKImport = try VaultKeyEnvelope.wrapKey(
            backupKey,
            using: importKEK,
            aad: try VaultAAD.wrap(
                role: .backupImportToBK,
                vaultId: vaultId,
                keyEpoch: keyEpoch,
                extra: importAADExtra
            )
        )
        let backupDeviceKEK = try VaultKDF.hkdfSHA256(
            inputKeyMaterial: deviceFactor,
            salt: importSalt,
            info: Data("pv-bk-device-wrap-v1".utf8),
            outputByteCount: VaultCryptoConstants.keyBytes
        )
        let wrappedBKDevice = try VaultKeyEnvelope.wrapKey(
            backupKey,
            using: backupDeviceKEK,
            aad: try VaultAAD.wrap(
                role: .deviceToBK,
                vaultId: vaultId,
                keyEpoch: keyEpoch,
                extra: importSalt
            )
        )
        let backupSlot = VaultBackupSlot(
            importSalt: importSalt,
            wrappedBKImport: wrappedBKImport,
            wrappedBKDevice: wrappedBKDevice
        )

        let libraryIndexWrapsDEK = try VaultKeyEnvelope.wrapKey(
            dek,
            using: libraryKey,
            aad: try VaultAAD.wrap(
                role: .libraryIndexToDEK,
                vaultId: vaultId,
                keyEpoch: keyEpoch
            )
        )

        let masterSlot = VaultMasterSlot(
            kdf: masterKDF,
            generation: try Self.newGeneration(),
            wrappedDEK: try wrapCredential(dek, kek: masterKEK, role: .masterToDEK, vaultId: vaultId, keyEpoch: keyEpoch, parameters: masterKDF),
            wrappedLibraryIndex: try wrapCredential(libraryKey, kek: masterKEK, role: .masterToLibraryIndex, vaultId: vaultId, keyEpoch: keyEpoch, parameters: masterKDF),
            wrappedTrashIndex: try wrapCredential(trashKey, kek: masterKEK, role: .masterToTrashIndex, vaultId: vaultId, keyEpoch: keyEpoch, parameters: masterKDF)
        )
        let recoverySlot = VaultRecoverySlot(
            kdf: recoveryKDF,
            generation: try Self.newGeneration(),
            wrappedDEK: try wrapCredential(dek, kek: recoveryKEK, role: .recoveryToDEK, vaultId: vaultId, keyEpoch: keyEpoch, parameters: recoveryKDF),
            wrappedLibraryIndex: try wrapCredential(libraryKey, kek: recoveryKEK, role: .recoveryToLibraryIndex, vaultId: vaultId, keyEpoch: keyEpoch, parameters: recoveryKDF),
            wrappedTrashIndex: try wrapCredential(trashKey, kek: recoveryKEK, role: .recoveryToTrashIndex, vaultId: vaultId, keyEpoch: keyEpoch, parameters: recoveryKDF)
        )
        let unlockSlot = VaultUnlockSlot(
            method: unlockMethod,
            kdf: unlockKDF,
            generation: try Self.newGeneration(),
            wrappedLibraryIndex: try wrapCredential(libraryKey, kek: unlockKEK, role: .unlockToLibraryIndex, vaultId: vaultId, keyEpoch: keyEpoch, parameters: unlockKDF)
        )
        let trashSlot = VaultTrashSlot(
            kdf: trashKDF,
            generation: try Self.newGeneration(),
            wrappedTrashIndex: try wrapCredential(trashKey, kek: trashKEK, role: .trashToTrashIndex, vaultId: vaultId, keyEpoch: keyEpoch, parameters: trashKDF)
        )

        let bootstrap = VaultBootstrap(
            schemaVersion: VaultBootstrap.currentSchemaVersion,
            vaultId: vaultId,
            createdAtUtcMs: createdAtUtcMs,
            keyEpoch: keyEpoch,
            revision: revision,
            libraryIndexWrapsDEK: libraryIndexWrapsDEK,
            master: masterSlot,
            recovery: recoverySlot,
            unlock: unlockSlot,
            trash: trashSlot,
            backup: backupSlot
        )
        try bootstrap.validate()
        let material = VaultKeyMaterial(
            vaultId: vaultId,
            keyEpoch: keyEpoch,
            dek: dek,
            libraryIndexKey: libraryKey,
            trashIndexKey: trashKey
        )
        return (bootstrap, material, recoveryKey)
    }

    private func wrapCredential(
        _ target: Data,
        kek: Data,
        role: VaultWrapRole,
        vaultId: Data,
        keyEpoch: UInt32,
        parameters: VaultKDFParameters
    ) throws -> Data {
        let aad = try VaultAAD.wrap(
            role: role,
            vaultId: vaultId,
            keyEpoch: keyEpoch,
            extra: parameters.canonicalDigest()
        )
        return try VaultKeyEnvelope.wrapKey(target, using: kek, aad: aad)
    }

    private func requireBootstrap() throws -> VaultBootstrap {
        guard let bootstrap = try store.load() else {
            throw KeyVaultError.vaultNotFound
        }
        return bootstrap
    }

    private func rejected(
        scope: AttemptScope,
        generation: String,
        at sample: VaultClockSample
    ) throws -> Never {
        let outcome = try limiter.registerFailure(
            scope: scope,
            generation: generation,
            at: sample
        )
        if outcome.failureCount >= 9 {
            throw VaultAttemptLimiterError.wipeRequired
        }
        throw KeyVaultError.invalidCredential(lockRemainingMs: outcome.lockRemainingMs)
    }

    private static func newGeneration() throws -> String {
        try VaultRandom.bytes(16).map { String(format: "%02x", $0) }.joined()
    }

    private static func masterPasswordData(_ password: String) -> Data? {
        let normalized = password.precomposedStringWithCanonicalMapping
        guard normalized.trimmingCharacters(in: .whitespacesAndNewlines).count >= 8 else {
            return nil
        }
        return Data(normalized.utf8)
    }

    private static func sixDigitData(_ pin: String) -> Data? {
        let bytes = Array(pin.utf8)
        guard bytes.count == 6, bytes.allSatisfy({ $0 >= 48 && $0 <= 57 }) else {
            return nil
        }
        return Data(bytes)
    }

    private static func unlockSecretData(
        _ secret: String,
        method: VaultUnlockMethod
    ) -> Data? {
        switch method {
        case .pin6:
            return sixDigitData(secret)
        case .pattern:
            let parts = secret.split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count >= 4, parts.count <= 9 else {
                return nil
            }
            var seen = Set<Int>()
            for part in parts {
                guard part.count == 1, let value = Int(part), (0...8).contains(value) else {
                    return nil
                }
                guard seen.insert(value).inserted else {
                    return nil
                }
            }
            return Data(parts.joined(separator: "-").utf8)
        }
    }
}
