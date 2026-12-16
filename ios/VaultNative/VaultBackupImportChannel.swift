import Foundation
import Flutter
import UIKit

private enum VaultBackupImportFailure: Error {
    case invalidArguments
    case invalidPath
    case pickerUnavailable
    case pickerBusy
}

final class VaultBackupImportChannel {
    private static var shared: VaultBackupImportChannel?
    private let channel: FlutterMethodChannel
    private let root: URL
    private var picker: VaultDocumentPicker?
    private var pendingPick: FlutterResult?

    static func register(messenger: FlutterBinaryMessenger) {
        shared = VaultBackupImportChannel(messenger: messenger)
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
        channel = FlutterMethodChannel(name: "private_vault/backup_import", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            self?.handle(call, result)
        }
    }

    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        do {
            let args = (call.arguments as? [String: Any]) ?? [:]
            switch call.method {
            case "backup.pick":
                try beginPick(result)
            case "backup.inspect":
                result(try inspect(args))
            default:
                result(FlutterMethodNotImplemented)
            }
        } catch let error as VaultBackupImportFailure {
            let code = switch error {
            case .invalidArguments: "backup_bad_arguments"
            case .invalidPath: "backup_invalid_path"
            case .pickerUnavailable: "backup_picker_unavailable"
            case .pickerBusy: "backup_picker_busy"
            }
            result(FlutterError(code: code, message: "Backup import unavailable", details: nil))
        } catch {
            result(FlutterError(code: "backup_failed", message: "Backup operation failed", details: nil))
        }
    }

    private func beginPick(_ result: @escaping FlutterResult) throws {
        guard pendingPick == nil else { throw VaultBackupImportFailure.pickerBusy }
        guard let presenter = topViewController() else { throw VaultBackupImportFailure.pickerUnavailable }
        try? FileManager.default.removeItem(at: root.appendingPathComponent("staging/restore", isDirectory: true))
        let picker = VaultDocumentPicker(
            stagingDirectory: root.appendingPathComponent("staging/restore", isDirectory: true)
        )
        self.picker = picker
        pendingPick = result
        picker.onPicked = { [weak self] files in
            guard let self = self else { return }
            let completion = self.pendingPick
            self.pendingPick = nil
            self.picker = nil
            guard files.count == 1, let file = files.first else {
                for file in files { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
                completion?(nil)
                return
            }
            completion?(["path": file.url.path, "name": file.originalName])
        }
        picker.onFailed = { [weak self] _ in
            guard let self = self else { return }
            let completion = self.pendingPick
            self.pendingPick = nil
            self.picker = nil
            completion?(FlutterError(code: "backup_pick_failed", message: "Backup picker failed", details: nil))
        }
        presenter.present(picker.makeController(), animated: true)
    }

    private func inspect(_ args: [String: Any]) throws -> [String: Any] {
        guard let path = args["path"] as? String,
              let masterPassword = args["masterPassword"] as? String,
              let recoveryKey = args["recoveryKey"] as? String else {
            throw VaultBackupImportFailure.invalidArguments
        }
        let restoreRoot = root.appendingPathComponent("staging/restore", isDirectory: true).standardizedFileURL
        let backupURL = URL(fileURLWithPath: path).standardizedFileURL
        guard backupURL.path.hasPrefix(restoreRoot.path + "/"),
              FileManager.default.fileExists(atPath: backupURL.path) else {
            throw VaultBackupImportFailure.invalidPath
        }
        do {
            let opened = try VaultBackupEngine.openBackup(
                backupURL: backupURL,
                masterPassword: masterPassword,
                recoveryKey: recoveryKey
            )
            defer {
                try? FileManager.default.removeItem(at: opened.stagingDirectory)
            }
            let total = opened.files.reduce(UInt64(0)) { $0 + $1.length }
            let metadataObject = (try? JSONSerialization.jsonObject(with: opened.metadataJSON)) as? [String: Any]
            let trashItems = ((metadataObject?["trash"] as? [String: Any])?["items"] as? [[String: Any]])?.count ?? 0
            return [
                "fileCount": NSNumber(value: opened.files.count),
                "totalBytes": NSNumber(value: total),
                "createdAtUtcMs": NSNumber(value: opened.createdAtUtcMs),
                "keyEpoch": NSNumber(value: opened.keyEpoch),
                "trashItemCount": NSNumber(value: trashItems)
            ]
        } catch {
            throw error
        }
    }

    private func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}
