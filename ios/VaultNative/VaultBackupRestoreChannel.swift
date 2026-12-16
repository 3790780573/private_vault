import Foundation
import Flutter

private enum VaultBackupRestoreFailure: Error {
    case invalidArguments
    case invalidPath
    case invalidMetadata
}

final class VaultBackupRestoreChannel {
    private static var shared: VaultBackupRestoreChannel?
    private let channel: FlutterMethodChannel
    private let root: URL

    static func register(messenger: FlutterBinaryMessenger) {
        shared = VaultBackupRestoreChannel(messenger: messenger)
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
        channel = FlutterMethodChannel(name: "private_vault/backup_restore", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            self?.handle(call, result)
        }
    }

    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        guard call.method == "backup.restore" else {
            result(FlutterMethodNotImplemented)
            return
        }
        guard let material = VaultSessionStore.shared.currentMaterial() else {
            result(FlutterError(code: "not_unlocked", message: "Session is locked", details: nil))
            return
        }
        do {
            result(try restore(call.arguments, material: material))
        } catch let error as VaultBackupRestoreFailure {
            let code = error == .invalidPath ? "backup_invalid_path" : "backup_bad_arguments"
            result(FlutterError(code: code, message: "Invalid backup restore request", details: nil))
        } catch {
            result(FlutterError(code: "backup_restore_failed", message: "Backup restore failed", details: nil))
        }
    }

    private func restore(_ arguments: Any?, material: VaultKeyMaterial) throws -> [[String: Any]] {
        guard let args = arguments as? [String: Any],
              let path = args["path"] as? String,
              let masterPassword = args["masterPassword"] as? String,
              let recoveryKey = args["recoveryKey"] as? String else {
            throw VaultBackupRestoreFailure.invalidArguments
        }
        let restoreRoot = root.appendingPathComponent("staging/restore", isDirectory: true).standardizedFileURL
        let backupURL = URL(fileURLWithPath: path).standardizedFileURL
        guard backupURL.path.hasPrefix(restoreRoot.path + "/"),
              FileManager.default.fileExists(atPath: backupURL.path) else {
            throw VaultBackupRestoreFailure.invalidPath
        }
        let opened = try VaultBackupEngine.openBackup(
            backupURL: backupURL,
            masterPassword: masterPassword,
            recoveryKey: recoveryKey
        )
        defer { try? FileManager.default.removeItem(at: opened.stagingDirectory) }
        guard let metadata = try JSONSerialization.jsonObject(with: opened.metadataJSON) as? [String: Any],
              let items = metadata["items"] as? [[String: Any]] else {
            throw VaultBackupRestoreFailure.invalidMetadata
        }
        var metadataById = [String: [String: Any]]()
        for item in items {
            guard let id = item["id"] as? String else { continue }
            metadataById[id] = item
        }
        var trashDeletedById = [String: Int64]()
        if let trash = metadata["trash"] as? [String: Any],
           let entries = trash["items"] as? [[String: Any]] {
            for entry in entries {
                guard let item = entry["item"] as? [String: Any],
                      let id = item["id"] as? String else { continue }
                metadataById[id] = item
                if let deleted = entry["deleted_at_ms"] as? NSNumber {
                    trashDeletedById[id] = deleted.int64Value
                }
            }
        }
        var folderNames = [String: String]()
        if let folders = metadata["folders"] as? [[String: Any]] {
            for folder in folders {
                if let id = folder["id"] as? String, let name = folder["name"] as? String {
                    folderNames[id] = name
                }
            }
        }
        var jobs = [(VaultRestoredFile, String, String, String, String, Int64?)]()
        for file in opened.files {
            guard let item = metadataById[file.id],
                  let name = item["display_name"] as? String,
                  let uti = item["uti"] as? String,
                  let category = item["category"] as? String else {
                throw VaultBackupRestoreFailure.invalidMetadata
            }
            let folderName = (item["folder_id"] as? String).flatMap { folderNames[$0] } ?? ""
            jobs.append((file, name, uti, category, folderName, trashDeletedById[file.id]))
        }
        let coordinator = VaultImportCoordinator(root: root)
        let nowMs = Int64((Date().timeIntervalSince1970 * 1000).rounded(.down))
        var restored = [[String: Any]]()
        for job in jobs {
            let imported = try coordinator.importFile(
                sourceURL: job.0.url,
                displayName: job.1,
                uti: job.2,
                material: material,
                nowMs: nowMs
            )
            var payload = Self.payload(imported, category: job.3)
            payload["sourceFolderName"] = job.4.isEmpty ? NSNull() : job.4
            payload["restoredToTrash"] = job.5 != nil
            payload["deletedAtUtcMs"] = job.5.map { NSNumber(value: $0) } ?? NSNull()
            restored.append(payload)
        }
        try? FileManager.default.removeItem(at: backupURL.deletingLastPathComponent())
        return restored
    }

    private static func payload(_ imported: VaultImportedObject, category: String) -> [String: Any] {
        let digest = imported.plaintextSHA256.map { String(format: "%02x", $0) }.joined()
        return [
            "id": imported.itemId,
            "category": category,
            "blobId": imported.blobId,
            "displayName": imported.displayName,
            "uti": imported.uti,
            "sizeBytes": NSNumber(value: imported.sizeBytes),
            "plaintextSha256": digest,
            "keyEpoch": NSNumber(value: imported.keyEpoch),
            "importedAtUtcMs": NSNumber(value: imported.importedAtUtcMs),
            "thumbnailBlobId": imported.thumbnailBlobId ?? NSNull()
        ]
    }
}
