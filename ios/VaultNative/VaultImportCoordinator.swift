import Foundation
import UniformTypeIdentifiers

enum VaultImportError: Error {
    case invalidInput
}

struct VaultImportedObject: Equatable {
    let itemId: String
    let fileId: Data
    let blobId: String
    let displayName: String
    let uti: String
    let sizeBytes: UInt64
    let plaintextSHA256: Data
    let keyEpoch: UInt32
    let importedAtUtcMs: Int64
    let thumbnailBlobId: String?
}

struct VaultImportCoordinator {
    let fileStore: VaultFileStore
    let thumbnailStore: VaultThumbnailStore

    init(root: URL) {
        fileStore = VaultFileStore(root: root)
        thumbnailStore = VaultThumbnailStore(root: root)
    }

    static func fileId(forItemId itemId: String) -> Data? {
        guard itemId.count == 32 else { return nil }
        let characters = Array(itemId)
        var data = Data(capacity: 16)
        for index in stride(from: 0, to: 32, by: 2) {
            guard let byte = UInt8(String(characters[index...index + 1]), radix: 16) else {
                return nil
            }
            data.append(byte)
        }
        return data
    }

    func importFile(
        sourceURL: URL,
        displayName: String,
        uti: String,
        material: VaultKeyMaterial,
        nowMs: Int64
    ) throws -> VaultImportedObject {
        guard nowMs >= 0, !displayName.isEmpty, !uti.isEmpty else {
            throw VaultImportError.invalidInput
        }
        let fileId = try VaultRandom.bytes(VaultCryptoConstants.idBytes)
        let itemId = fileId.map { String(format: "%02x", $0) }.joined()
        let blobId = "blob-\(itemId)"
        let stored = try fileStore.storePlaintext(
            sourceURL: sourceURL,
            blobId: blobId,
            dek: material.dek,
            vaultId: material.vaultId,
            fileId: fileId,
            keyEpoch: material.keyEpoch
        )
        let category: String
        if UTType(uti)?.conforms(to: .movie) == true {
            category = "video"
        } else if UTType(uti)?.conforms(to: .image) == true {
            category = "photo"
        } else {
            category = "file"
        }
        let thumbnailBlobId = (try? thumbnailStore.createThumbnail(
            sourceURL: sourceURL,
            uti: uti,
            category: category,
            keyEpoch: material.keyEpoch,
            material: material
        )) ?? nil
        return VaultImportedObject(
            itemId: itemId,
            fileId: fileId,
            blobId: blobId,
            displayName: displayName,
            uti: uti,
            sizeBytes: stored.plaintextLength,
            plaintextSHA256: stored.plaintextSHA256,
            keyEpoch: material.keyEpoch,
            importedAtUtcMs: nowMs,
            thumbnailBlobId: thumbnailBlobId
        )
    }
}
