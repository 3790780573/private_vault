import Foundation
import Flutter

final class VaultBlobChannel {
    private static var shared: VaultBlobChannel?
    private let channel: FlutterMethodChannel
    private let files: VaultFileStore
    private let thumbnails: VaultThumbnailStore

    static func register(messenger: FlutterBinaryMessenger) {
        shared = VaultBlobChannel(messenger: messenger)
    }

    private init(messenger: FlutterBinaryMessenger) {
        let fm = FileManager.default
        let base = (try? fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? fm.temporaryDirectory
        let root = base.appendingPathComponent("PrivateVault", isDirectory: true)
        files = VaultFileStore(root: root)
        thumbnails = VaultThumbnailStore(root: root)
        channel = FlutterMethodChannel(name: "private_vault/blobs", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            self?.handle(call, result)
        }
    }

    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        guard let material = VaultSessionStore.shared.currentMaterial() else {
            result(FlutterError(code: "not_unlocked", message: "Session is locked", details: nil))
            return
        }
        let args = (call.arguments as? [String: Any]) ?? [:]
        switch call.method {
        case "blobs.delete":
            guard let ids = args["blobIds"] as? [String] else {
                result(FlutterError(code: "bad_blob_request", message: "Invalid blob request", details: nil))
                return
            }
            var deleted = 0
            var failed = 0
            for id in ids {
                do {
                    try files.removeBlob(id)
                    deleted += 1
                } catch {
                    failed += 1
                }
            }
            result(["deleted": deleted, "failed": failed])
        case "thumbnail.load":
            guard let blobId = args["blobId"] as? String,
                  let epoch = args["keyEpoch"] as? NSNumber else {
                result(FlutterError(code: "bad_thumbnail_request", message: "Invalid thumbnail request", details: nil))
                return
            }
            do {
                let data = try thumbnails.loadJPEG(blobId: blobId, keyEpoch: epoch.uint32Value, material: material)
                result(FlutterStandardTypedData(bytes: data))
            } catch {
                result(FlutterError(code: "thumbnail_failed", message: "Thumbnail unavailable", details: nil))
            }
        case "thumbnails.backfill":
            do {
                result(["updated": try backfillThumbnails(material: material)])
            } catch {
                result(FlutterError(code: "thumbnail_backfill_failed", message: "Backfill failed", details: nil))
            }
        default:
            result(FlutterMethodNotImplemented)
        }
    }
    private func backfillThumbnails(material: VaultKeyMaterial) throws -> Int {
        let indexes = VaultEncryptedIndexStore(root: files.root)
        guard let data = try indexes.loadLibrary(material: material),
              var object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var items = object["items"] as? [[String: Any]] else { return 0 }
        let store = VaultThumbnailStore(root: files.root)
        let fm = FileManager.default
        var changed = 0
        for index in items.indices {
            if let existing = items[index]["thumbnail_blob_id"] as? String, !existing.isEmpty { continue }
            guard let itemId = items[index]["id"] as? String,
                  let fileId = VaultImportCoordinator.fileId(forItemId: itemId),
                  let blobId = items[index]["blob_id"] as? String,
                  let uti = items[index]["uti"] as? String,
                  let category = items[index]["category"] as? String,
                  let shaHex = items[index]["plaintext_sha256"] as? String,
                  let sha = Self.hexData(shaHex),
                  let epoch = items[index]["key_epoch"] as? NSNumber else { continue }
            guard let temporary = try? files.decryptToTemporary(
                blobId: blobId, dek: material.dek, vaultId: material.vaultId,
                expectedFileId: fileId, expectedKeyEpoch: epoch.uint32Value,
                expectedPlaintextSHA256: sha
            ) else { continue }
            if let thumbnail = try? store.createThumbnail(
                sourceURL: temporary, uti: uti, category: category,
                keyEpoch: epoch.uint32Value, material: material
            ) {
                items[index]["thumbnail_blob_id"] = thumbnail
                changed += 1
            }
            try? fm.removeItem(at: temporary)
        }
        if changed > 0 {
            object["items"] = items
            let updated = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            try indexes.saveLibrary(json: updated, material: material)
        }
        return changed
    }
    private static func hexData(_ hex: String) -> Data? {
        guard hex.count == 64 else { return nil }
        var data = Data(capacity: 32)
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
