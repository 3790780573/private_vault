import Foundation

enum VaultRekeyMigrationError: Error {
    case malformed
    case missingBlob
}

struct VaultRekeyMigration {
    private struct Job {
        let blobId: String
        let fileId: Data
        let sha256: Data
        let epoch: UInt32
    }

    static func migrate(
        root: URL,
        old: VaultKeyMaterial,
        new: VaultKeyMaterial,
        commit: () throws -> Void
    ) throws {
        let fm = FileManager.default
        let indexes = VaultEncryptedIndexStore(root: root)
        let files = VaultFileStore(root: root)
        let staging = root.appendingPathComponent("rekey-stage-\(UUID().uuidString)", isDirectory: true)
        let backup = root.appendingPathComponent("rekey-backup-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        guard let libraryData = try indexes.loadLibrary(material: old),
              var libraryObject = try JSONSerialization.jsonObject(with: libraryData) as? [String: Any],
              var libraryItems = libraryObject["items"] as? [[String: Any]] else {
            throw VaultRekeyMigrationError.malformed
        }
        var jobs = [String: Job]()
        try collectJobs(items: libraryItems, into: &jobs)

        var trashObject: [String: Any]?
        if let trashData = try indexes.loadTrash(material: old),
           var object = try JSONSerialization.jsonObject(with: trashData) as? [String: Any],
           var entries = object["items"] as? [[String: Any]] {
            for index in entries.indices {
                guard var item = entries[index]["item"] as? [String: Any] else {
                    throw VaultRekeyMigrationError.malformed
                }
                try collectJobs(items: [item], into: &jobs)
                item["key_epoch"] = NSNumber(value: new.keyEpoch)
                entries[index]["item"] = item
            }
            object["items"] = entries
            trashObject = object
        }
        for index in libraryItems.indices {
            libraryItems[index]["key_epoch"] = NSNumber(value: new.keyEpoch)
        }
        libraryObject["key_epoch"] = NSNumber(value: new.keyEpoch)
        libraryObject["items"] = libraryItems

        let stagingIndexes = VaultEncryptedIndexStore(root: staging)
        let updatedLibrary = try JSONSerialization.data(withJSONObject: libraryObject, options: [.sortedKeys])
        try stagingIndexes.saveLibrary(json: updatedLibrary, material: new)
        if let trashObject = trashObject {
            let updatedTrash = try JSONSerialization.data(withJSONObject: trashObject, options: [.sortedKeys])
            try stagingIndexes.saveTrash(json: updatedTrash, material: new)
        }
        let stagingBlobs = staging.appendingPathComponent("blobs", isDirectory: true)
        try fm.createDirectory(at: stagingBlobs, withIntermediateDirectories: true)
        for job in jobs.values {
            let temporary = try files.decryptToTemporary(
                blobId: job.blobId,
                dek: old.dek,
                vaultId: old.vaultId,
                expectedFileId: job.fileId,
                expectedKeyEpoch: job.epoch,
                expectedPlaintextSHA256: job.sha256
            )
            defer { try? fm.removeItem(at: temporary) }
            _ = try VaultFileCrypto.encryptFile(
                plaintextURL: temporary,
                outputURL: stagingBlobs.appendingPathComponent("\(job.blobId).pvblob"),
                dek: new.dek,
                vaultId: new.vaultId,
                fileId: job.fileId,
                keyEpoch: new.keyEpoch
            )
        }

        let backupIndexes = backup.appendingPathComponent("indexes", isDirectory: true)
        let backupBlobs = backup.appendingPathComponent("blobs", isDirectory: true)
        try fm.createDirectory(at: backupIndexes, withIntermediateDirectories: true)
        try fm.createDirectory(at: backupBlobs, withIntermediateDirectories: true)
        do {
            let liveIndexes = root.appendingPathComponent("indexes", isDirectory: true)
            for name in ["library.pvx", "trash.pvx"] {
                let staged = staging.appendingPathComponent("indexes/\(name)")
                guard fm.fileExists(atPath: staged.path) else { continue }
                let live = liveIndexes.appendingPathComponent(name)
                if fm.fileExists(atPath: live.path) {
                    try fm.moveItem(at: live, to: backupIndexes.appendingPathComponent(name))
                }
                try fm.moveItem(at: staged, to: live)
            }
            let liveBlobs = root.appendingPathComponent("blobs", isDirectory: true)
            for job in jobs.values {
                let live = liveBlobs.appendingPathComponent("\(job.blobId).pvblob")
                let staged = stagingBlobs.appendingPathComponent("\(job.blobId).pvblob")
                guard fm.fileExists(atPath: live.path) else { throw VaultRekeyMigrationError.missingBlob }
                try fm.moveItem(at: live, to: backupBlobs.appendingPathComponent("\(job.blobId).pvblob"))
                try fm.moveItem(at: staged, to: live)
            }
            try commit()
            try? fm.removeItem(at: backup)
        } catch {
            let liveIndexes = root.appendingPathComponent("indexes", isDirectory: true)
            for name in ["library.pvx", "trash.pvx"] {
                let saved = backupIndexes.appendingPathComponent(name)
                guard fm.fileExists(atPath: saved.path) else { continue }
                let live = liveIndexes.appendingPathComponent(name)
                try? fm.removeItem(at: live)
                try? fm.moveItem(at: saved, to: live)
            }
            let liveBlobs = root.appendingPathComponent("blobs", isDirectory: true)
            for job in jobs.values {
                let saved = backupBlobs.appendingPathComponent("\(job.blobId).pvblob")
                guard fm.fileExists(atPath: saved.path) else { continue }
                let live = liveBlobs.appendingPathComponent("\(job.blobId).pvblob")
                try? fm.removeItem(at: live)
                try? fm.moveItem(at: saved, to: live)
            }
            try? fm.removeItem(at: backup)
            throw error
        }
        try? fm.removeItem(at: root.appendingPathComponent("backups/auto", isDirectory: true))
    }

    private static func collectJobs(items: [[String: Any]], into jobs: inout [String: Job]) throws {
        for item in items {
            guard let itemId = item["id"] as? String,
                  let itemFileId = VaultImportCoordinator.fileId(forItemId: itemId),
                  let blobId = item["blob_id"] as? String,
                  let shaHex = item["plaintext_sha256"] as? String,
                  let sha = hexData(shaHex),
                  let number = item["key_epoch"] as? NSNumber else {
                throw VaultRekeyMigrationError.malformed
            }
            jobs[blobId] = Job(blobId: blobId, fileId: itemFileId, sha256: sha, epoch: number.uint32Value)
            if let thumbnail = item["thumbnail_blob_id"] as? String, let digest = hexData(thumbnail) {
                jobs[thumbnail] = Job(blobId: thumbnail, fileId: Data(digest.prefix(16)), sha256: digest, epoch: number.uint32Value)
            }
        }
    }

    private static func hexData(_ value: String) -> Data? {
        guard value.count % 2 == 0 else { return nil }
        var data = Data(capacity: value.count / 2)
        var index = value.startIndex
        while index < value.endIndex {
            let next = value.index(index, offsetBy: 2)
            guard let byte = UInt8(String(value[index..<next]), radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }
}
