import Foundation
import Flutter

private enum VaultBackupChannelFailure: Error {
    case noLibraryData
    case invalidLibraryData
}

final class VaultBackupChannel {
    private static var shared: VaultBackupChannel?
    private let channel: FlutterMethodChannel
    private let root: URL
    private let indexes: VaultEncryptedIndexStore
    private let files: VaultFileStore
    private let bootstrapStore: VaultBootstrapStore

    static func register(messenger: FlutterBinaryMessenger) {
        shared = VaultBackupChannel(messenger: messenger)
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
        indexes = VaultEncryptedIndexStore(root: root)
        files = VaultFileStore(root: root)
        bootstrapStore = VaultBootstrapStore(fileURL: root.appendingPathComponent("bootstrap.json"))
        channel = FlutterMethodChannel(name: "private_vault/backup", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            self?.handle(call, result)
        }
    }

    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        guard call.method == "backup.create" else {
            result(FlutterMethodNotImplemented)
            return
        }
        guard let material = VaultSessionStore.shared.currentMaterial() else {
            result(FlutterError(code: "not_unlocked", message: "Session is locked", details: nil))
            return
        }
        VaultProgressOverlay.shared.show(text: "正在生成备份…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                let value = try self.createBackup(material: material)
                DispatchQueue.main.async {
                    VaultProgressOverlay.shared.hide()
                    result(value)
                }
            } catch {
                DispatchQueue.main.async {
                    VaultProgressOverlay.shared.hide()
                    result(FlutterError(code: "backup_failed", message: "Backup failed", details: nil))
                }
            }
        }
    }

    private func createBackup(material: VaultKeyMaterial) throws -> [String: Any] {
        guard let libraryData = try indexes.loadLibrary(material: material) else {
            throw VaultBackupChannelFailure.noLibraryData
        }
        guard var rootObject = try JSONSerialization.jsonObject(with: libraryData) as? [String: Any],
              var items = rootObject["items"] as? [[String: Any]] else {
            throw VaultBackupChannelFailure.invalidLibraryData
        }
        if let trashData = try? indexes.loadTrash(material: material),
           let trashObject = try? JSONSerialization.jsonObject(with: trashData) as? [String: Any] {
            rootObject["trash"] = trashObject
            if let entries = trashObject["items"] as? [[String: Any]] {
                items.append(contentsOf: entries.compactMap { $0["item"] as? [String: Any] })
            }
        }
        let metadata = try JSONSerialization.data(withJSONObject: rootObject, options: [.sortedKeys])
        var temps = [URL]()
        defer { for url in temps { try? FileManager.default.removeItem(at: url) } }
        var inputs = [VaultBackupFileInput]()
        var damagedItems = [[String: Any]]()
        for (index, item) in items.enumerated() {
            let itemId = item["id"] as? String ?? "unknown-\(index)"
            let itemName = item["display_name"] as? String ?? itemId
            do {
                guard let fileId = VaultImportCoordinator.fileId(forItemId: itemId),
                      let blobId = item["blob_id"] as? String,
                      let shaHex = item["plaintext_sha256"] as? String,
                      let sha = Self.hexData(shaHex),
                      let epoch = item["key_epoch"] as? NSNumber else {
                    throw VaultBackupChannelFailure.invalidLibraryData
                }
                let temporary = try files.decryptToTemporary(
                    blobId: blobId,
                    dek: material.dek,
                    vaultId: material.vaultId,
                    expectedFileId: fileId,
                    expectedKeyEpoch: epoch.uint32Value,
                    expectedPlaintextSHA256: sha
                )
                temps.append(temporary)
                inputs.append(VaultBackupFileInput(id: itemId, sourceURL: temporary))
            } catch {
                damagedItems.append([
                    "id": itemId,
                    "name": itemName,
                    "reason": "missing_or_corrupt_blob"
                ])
            }
            let percent = min(95, Int((Double(index + 1) / Double(max(1, items.count))) * 100))
            VaultProgressOverlay.shared.update(percent: percent)
        }
        let nowMs = Int64((Date().timeIntervalSince1970 * 1000).rounded(.down))
        let service = try KeyVaultService(store: bootstrapStore)
        let config = try service.backupExportConfig()
        let backupKey = try service.backupOperatorKeyForDevice()
        let backupDirectory = VaultBackupPolicy.autoBackupDirectory(vaultRoot: root)
        try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
        let output = VaultBackupPolicy.autoBackupURL(vaultRoot: root, createdAtUtcMs: nowMs)
        let summary = try VaultBackupEngine.createBackup(
            config: config,
            backupKey: backupKey,
            metadataJSON: metadata,
            files: inputs,
            createdAtUtcMs: nowMs,
            outputURL: output
        )
        VaultProgressOverlay.shared.update(percent: 100)
        let old = try FileManager.default.contentsOfDirectory(at: backupDirectory, includingPropertiesForKeys: nil)
        for url in old where url.path != output.path { try? FileManager.default.removeItem(at: url) }
        return [
            "path": output.path,
            "fileCount": summary.fileCount,
            "totalDataBytes": NSNumber(value: summary.totalDataBytes),
            "damagedItems": damagedItems
        ]
    }

    private static func hexData(_ hex: String) -> Data? {
        guard hex.count % 2 == 0 else { return nil }
        var data = Data(capacity: hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(String(hex[index..<next]), radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }
}
