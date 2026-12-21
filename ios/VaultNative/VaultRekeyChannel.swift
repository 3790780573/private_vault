import Foundation
import Flutter

private enum VaultRekeyFailure: Error {
    case badArguments
    case notUnlocked
    case noPlan
    case notConfirmed
}

final class VaultRekeyChannel {
    private struct RotationState {
        let oldMaterial: VaultKeyMaterial
        var newMaterial: VaultKeyMaterial?
    }

    private static var shared: VaultRekeyChannel?
    private let channel: FlutterMethodChannel
    private let root: URL
    private let service: KeyVaultService?
    private var pending: [UUID: RotationState] = [:]

    static func register(messenger: FlutterBinaryMessenger) {
        shared = VaultRekeyChannel(messenger: messenger)
    }

    private init(messenger: FlutterBinaryMessenger) {
        let fm = FileManager.default
        let base = (try? fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? fm.temporaryDirectory
        root = base.appendingPathComponent("PrivateVault", isDirectory: true)
        let store = VaultBootstrapStore(fileURL: root.appendingPathComponent("bootstrap.json"))
        service = try? KeyVaultService(store: store)
        channel = FlutterMethodChannel(name: "private_vault/rekey", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            self?.handle(call, result)
        }
    }

    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        guard let service = service else {
            result(FlutterError(code: "rekey_unavailable", message: "Vault unavailable", details: nil))
            return
        }
        do {
            let args = (call.arguments as? [String: Any]) ?? [:]
            switch call.method {
            case "rekey.verifyIdentity":
                let master = try text(args, "masterPassword")
                let recovery = try text(args, "recoveryKey")
                do {
                    try service.verifyResetMasterPassword(master, at: currentClock())
                } catch let error as KeyVaultError {
                    if case .invalidCredential(let remaining) = error {
                        result(FlutterError(code: "invalid_master_password", message: "主密码错误", details: ["lockRemainingMs": remaining]))
                        return
                    }
                    throw error
                }
                do {
                    try service.verifyResetRecoveryKey(recovery, at: currentClock())
                } catch let error as KeyVaultError {
                    if case .invalidCredential(let remaining) = error {
                        result(FlutterError(code: "invalid_recovery_key", message: "恢复密钥错误", details: ["lockRemainingMs": remaining]))
                        return
                    }
                    throw error
                }
                result(nil)
            case "rekey.begin":
                result(try begin(args, service: service))
            case "rekey.confirm":
                let id = try planId(args)
                guard var state = pending[id] else { throw VaultRekeyFailure.noPlan }
                let material = try service.confirmRecoveryKey(
                    planId: id,
                    entered: try text(args, "entered")
                )
                state.newMaterial = material
                pending[id] = state
                result(nil)
            case "rekey.commit":
                let id = try planId(args)
                VaultProgressOverlay.shared.show(text: "正在重建密钥…")
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    guard let self = self else { return }
                    do {
                        try self.commit(id, service: service)
                        DispatchQueue.main.async {
                            VaultProgressOverlay.shared.hide()
                            result(nil)
                        }
                    } catch {
                        DispatchQueue.main.async {
                            VaultProgressOverlay.shared.hide()
                            result(self.mapError(error))
                        }
                    }
                }
            case "rekey.discard":
                let id = try planId(args)
                service.discardPlan(planId: id)
                pending.removeValue(forKey: id)
                result(nil)
            default:
                result(FlutterMethodNotImplemented)
            }
        } catch let limiterError as VaultAttemptLimiterError {
            if case .wipeRequired = limiterError {
                result(wipeAfterTooManyAttempts())
                return
            }
            result(mapError(limiterError))
        } catch {
            result(mapError(error))
        }
    }

    private func begin(_ args: [String: Any], service: KeyVaultService) throws -> [String: Any] {
        guard let proof = args["proof"] as? String,
              let currentSecret = args["currentSecret"] as? String,
              let newMaster = args["newMasterPassword"] as? String,
              let newUnlock = args["newUnlockSecret"] as? String,
              let methodRaw = args["newUnlockMethod"] as? String,
              let method = VaultUnlockMethod(rawValue: methodRaw),
              let newTrash = args["newTrashPin"] as? String,
              let oldTrash = args["oldTrashPin"] as? String else {
            throw VaultRekeyFailure.badArguments
        }
        let clock = currentClock()
        let current: VaultKeyMaterial
        if let existing = VaultSessionStore.shared.currentMaterial() {
            current = existing
        } else if proof == "recovery" {
            current = try service.unlockWithRecoveryKey(recoveryKey: currentSecret, at: clock)
        } else {
            throw VaultRekeyFailure.notUnlocked
        }
        let trashKey: Data
        if let existingTrashKey = current.trashIndexKey {
            trashKey = existingTrashKey
        } else {
            trashKey = try service.unlockTrash(pin: oldTrash, at: clock)
        }
        let oldMaterial = VaultKeyMaterial(
            vaultId: current.vaultId,
            keyEpoch: current.keyEpoch,
            dek: current.dek,
            libraryIndexKey: current.libraryIndexKey,
            trashIndexKey: trashKey
        )
        let info: VaultKeyPlanInfo
        if proof == "recovery" {
            info = try service.beginFullRotationUsingRecoveryKey(
                currentRecoveryKey: currentSecret,
                newMasterPassword: newMaster,
                newUnlockSecret: newUnlock,
                newUnlockMethod: method,
                newTrashPIN: newTrash,
                at: clock
            )
        } else {
            info = try service.beginFullRotation(
                currentMasterPassword: currentSecret,
                newMasterPassword: newMaster,
                newUnlockSecret: newUnlock,
                newUnlockMethod: method,
                newTrashPIN: newTrash,
                at: clock
            )
        }
        pending[info.planId] = RotationState(oldMaterial: oldMaterial, newMaterial: nil)
        return ["planId": info.planId.uuidString, "recoveryKeyDisplay": info.recoveryKeyDisplay]
    }

    private func commit(_ id: UUID, service: KeyVaultService) throws {
        guard let state = pending[id] else { throw VaultRekeyFailure.noPlan }
        guard let newMaterial = state.newMaterial else { throw VaultRekeyFailure.notConfirmed }
        let guardEngine = VaultBootstrapGuard(vaultRoot: root)
        let needsRecoveryCommit = try guardEngine.currentPhase() == .recoveryOpen
        try VaultRekeyMigration.migrate(
            root: root,
            old: state.oldMaterial,
            new: newMaterial
        ) {
            if needsRecoveryCommit {
                try guardEngine.completeRecoveryCommit()
            }
            _ = try service.commitPlan(planId: id)
        }
        VaultSessionStore.shared.accept(newMaterial)
        pending.removeValue(forKey: id)
    }

    private func text(_ args: [String: Any], _ key: String) throws -> String {
        guard let value = args[key] as? String else { throw VaultRekeyFailure.badArguments }
        return value
    }

    private func planId(_ args: [String: Any]) throws -> UUID {
        guard let value = args["planId"] as? String,
              let id = UUID(uuidString: value) else {
            throw VaultRekeyFailure.badArguments
        }
        return id
    }

    private func wipeAfterTooManyAttempts() -> FlutterError {
        pending.removeAll()
        VaultSessionStore.shared.clear()
        do {
            let engine = VaultBootstrapGuard(vaultRoot: root)
            try engine.wipeImmediately()
            try engine.beginNewVaultAfterWipe()
            return FlutterError(code: "vault_wiped", message: "连续验证失败，所有数据已清空", details: nil)
        } catch {
            return FlutterError(code: "wipe_failed", message: "Wipe failed", details: nil)
        }
    }

    private func currentClock() -> VaultClockSample {
        let clock = VaultSystemBootstrapClock.current()
        return VaultClockSample(wallUtcMs: clock.wallUtcMs, uptimeMs: clock.uptimeMs, bootToken: clock.bootToken)
    }

    private func mapError(_ error: Error) -> FlutterError {
        if let failure = error as? VaultRekeyFailure {
            let code: String
            switch failure {
            case .badArguments: code = "rekey_bad_arguments"
            case .notUnlocked: code = "not_unlocked"
            case .noPlan: code = "rekey_plan_missing"
            case .notConfirmed: code = "rekey_plan_not_confirmed"
            }
            return FlutterError(code: code, message: "Rekey unavailable", details: nil)
        }
        if let value = error as? KeyVaultError, case .invalidCredential(let remaining) = value {
            return FlutterError(code: "invalid_credential", message: "Invalid credentials", details: ["lockRemainingMs": remaining])
        }
        if let value = error as? VaultAttemptLimiterError, case .locked(let remaining) = value {
            return FlutterError(code: "locked", message: "Locked", details: ["lockRemainingMs": remaining])
        }
        if let value = error as? KeyVaultError, case .recoveryKeyConfirmationMismatch = value {
            return FlutterError(code: "recovery_key_mismatch", message: "Recovery key mismatch", details: nil)
        }
        if let value = error as? KeyVaultError, case .stalePlan = value {
            return FlutterError(code: "rekey_stale_plan", message: "Stale plan", details: nil)
        }
        if let value = error as? KeyVaultError, case .passwordReused = value {
            return FlutterError(code: "password_reused", message: "新密码不能与当前密码相同或重复", details: nil)
        }
        return FlutterError(code: "rekey_failed", message: "Rekey failed", details: nil)
    }
}
