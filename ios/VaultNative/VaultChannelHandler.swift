import Foundation
import Flutter
private enum VaultChannelFailure: Error { case badArguments, vaultUnavailable, notUnlocked }

final class VaultChannelHandler {
    private static var shared: VaultChannelHandler?
    private let channel: FlutterMethodChannel
    private let guardEngine: VaultBootstrapGuard
    private let vault: KeyVaultService?
    private let bootstrapStore: VaultBootstrapStore
    private var pendingMaterials: [UUID: VaultKeyMaterial] = [:]

    static func register(messenger: FlutterBinaryMessenger) {
        shared = VaultChannelHandler(messenger: messenger)
    }

    private init(messenger: FlutterBinaryMessenger) {
        let fm = FileManager.default
        let base = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? fm.temporaryDirectory
        let root = base.appendingPathComponent("PrivateVault", isDirectory: true)
        guardEngine = VaultBootstrapGuard(vaultRoot: root)
        bootstrapStore = VaultBootstrapStore(fileURL: root.appendingPathComponent("bootstrap.json")); vault = try? KeyVaultService(store: VaultBootstrapStore(fileURL: root.appendingPathComponent("bootstrap.json")))
        channel = FlutterMethodChannel(name: "private_vault/security", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
    }

    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        do {
            let args = (call.arguments as? [String: Any]) ?? [:]
            switch call.method {
            case "guard.phase":
                result(try guardEngine.currentPhase().rawValue)
            case "guard.foregroundTick":
                let phase: GuardPhase
                do { phase = try guardEngine.onForegroundTick() } catch { clearSensitiveState(); throw error }
                if phase != .normal { clearSensitiveState() }
                result(phase.rawValue)
            case "signature.read":
                let info = VaultProfileInspector.inspect()
                result(["expiresAtUtcMs": info.expiresAtUtcMs.map { $0 as Any } ?? NSNull(), "origin": info.origin.rawValue])
            case "security.state":
                let material = VaultSessionStore.shared.currentMaterial()
                let unlocked = material != nil
                result([
                    "unlocked": unlocked,
                    "trashUnlocked": VaultSessionStore.shared.currentTrashKey() != nil,
                    "encryptionReady": !(material?.dek.isEmpty ?? true),
                    "screenshotMonitoring": VaultScreenshotMonitor.shared.isMonitoring,
                    "screenCaptured": UIScreen.main.isCaptured
                ])
            case "attempt.unlockStatus":
                let status = try requireVault().unlockAttemptStatus(at: currentClock())
                result(["failureCount": NSNumber(value: status.failureCount), "lockRemainingMs": NSNumber(value: status.lockRemainingMs)])
            case "attempt.trashStatus":
                let status = try requireVault().trashAttemptStatus(at: currentClock())
                result(["failureCount": NSNumber(value: status.failureCount), "lockRemainingMs": NSNumber(value: status.lockRemainingMs)])
            case "vault.unlockMethod":
                result(try bootstrapStore.load()?.unlock.method.rawValue ?? "pin6")
            case "vault.create.begin":
                let info = try beginCreate(args)
                result(["planId": info.planId.uuidString, "recoveryKeyDisplay": info.recoveryKeyDisplay])
            case "vault.plan.confirmRecoveryKey":
                let id = try planId(args)
                pendingMaterials[id] = try requireVault().confirmRecoveryKey(planId: id, entered: try text(args, "entered"))
                result(nil)
            case "vault.plan.commit":
                let id = try planId(args)
                _ = try requireVault().commitPlan(planId: id)
                if let material = pendingMaterials.removeValue(forKey: id) { accept(material) }
                result(nil)
            case "vault.plan.discard":
                let id = try planId(args)
                try requireVault().discardPlan(planId: id)
                pendingMaterials.removeValue(forKey: id)
                result(nil)
            case "vault.unlock.secret":
                try unlock(args) { try $0.unlockWithUnlockSecret(secret: $1, at: $2) }
                result(nil)
            case "vault.unlock.master":
                try unlock(args) { try $0.unlockWithMasterPassword(password: $1, at: $2) }
                result(nil)
            case "vault.unlock.recovery":
                try unlock(args) { try $0.unlockWithRecoveryKey(recoveryKey: $1, at: $2) }
                result(nil)
            case "vault.unlock.trash":
                guard VaultSessionStore.shared.currentMaterial() != nil else { throw VaultChannelFailure.notUnlocked }
                VaultSessionStore.shared.setTrashKey(try requireVault().unlockTrash(pin: try text(args, "pin"), at: currentClock()))
                result(nil)
            case "guard.beginNewVault":
                try guardEngine.beginNewVaultAfterWipe()
                clearSensitiveState()
                result(nil)
            case "vault.clearAllData":
                guard VaultSessionStore.shared.currentMaterial() != nil else { throw VaultChannelFailure.notUnlocked }
                try wipeAllDataAndResetGuard()
                result(nil)
            case "session.lock":
                clearSensitiveState()
                result(nil)
            case "vault.emergencyWipe.trigger":
                guard try guardEngine.currentPhase() == .normal else { throw BootstrapGuardError.invalidTransition }
                let clock = VaultSystemBootstrapClock.current()
                _ = try requireVault().unlockWithMasterPassword(
                    password: try text(args, "masterPassword"),
                    at: VaultClockSample(wallUtcMs: clock.wallUtcMs, uptimeMs: clock.uptimeMs, bootToken: clock.bootToken)
                )
                try guardEngine.trigger(sample: clock)
                clearSensitiveState()
                result(nil)
            default:
                result(FlutterMethodNotImplemented)
            }
        } catch let limiterError as VaultAttemptLimiterError {
            if case .wipeRequired = limiterError {
                do {
                    try wipeAllDataAndResetGuard()
                    result(FlutterError(code: "vault_wiped", message: "连续验证失败，所有数据已清空", details: nil))
                } catch {
                    result(mapError(error))
                }
                return
            }
            result(mapError(limiterError))
        } catch {
            result(mapError(error))
        }
    }

    private func beginCreate(_ args: [String: Any]) throws -> VaultKeyPlanInfo {
        guard let raw = args["unlockMethod"] as? String,
              let method = VaultUnlockMethod(rawValue: raw),
              let created = args["createdAtUtcMs"] as? NSNumber else { throw VaultChannelFailure.badArguments }
        return try requireVault().beginCreate(VaultCreateRequest(
            masterPassword: try text(args, "masterPassword"),
            unlockSecret: try text(args, "unlockSecret"),
            unlockMethod: method,
            trashPIN: try text(args, "trashPin"),
            createdAtUtcMs: created.int64Value
        ))
    }

    private func unlock(_ args: [String: Any], _ operation: (KeyVaultService, String, VaultClockSample) throws -> VaultKeyMaterial) throws {
        guard let secret = (args["secret"] ?? args["password"] ?? args["recoveryKey"]) as? String else { throw VaultChannelFailure.badArguments }
        accept(try operation(requireVault(), secret, currentClock()))
    }

    private func accept(_ material: VaultKeyMaterial) {
        VaultSessionStore.shared.accept(material)
    }

    private func clearSensitiveState() {
        VaultSessionStore.shared.clear()
        pendingMaterials.removeAll()
    }

    private func wipeAllDataAndResetGuard() throws {
        clearSensitiveState()
        try guardEngine.wipeImmediately()
        try guardEngine.beginNewVaultAfterWipe()
    }

    private func requireVault() throws -> KeyVaultService {
        guard let vault = vault else { throw VaultChannelFailure.vaultUnavailable }
        return vault
    }

    private func text(_ args: [String: Any], _ key: String) throws -> String {
        guard let value = args[key] as? String else { throw VaultChannelFailure.badArguments }
        return value
    }

    private func planId(_ args: [String: Any]) throws -> UUID {
        guard let id = UUID(uuidString: try text(args, "planId")) else { throw VaultChannelFailure.badArguments }
        return id
    }

    private func currentClock() -> VaultClockSample {
        let clock = VaultSystemBootstrapClock.current()
        return VaultClockSample(wallUtcMs: clock.wallUtcMs, uptimeMs: clock.uptimeMs, bootToken: clock.bootToken)
    }

    private func mapError(_ error: Error) -> FlutterError {
        if let value = error as? KeyVaultError, case .invalidCredential(let remaining) = value {
            return FlutterError(code: "invalid_credential", message: "Invalid credentials", details: ["lockRemainingMs": remaining])
        }
        if let value = error as? VaultAttemptLimiterError, case .locked(let remaining) = value {
            return FlutterError(code: "locked", message: "Locked", details: ["lockRemainingMs": remaining])
        }
        if error is BootstrapGuardError {
            return FlutterError(code: "invalid_transition", message: "Invalid transition", details: nil)
        }
        return FlutterError(code: "security_error", message: "Operation failed", details: nil)
    }
}
