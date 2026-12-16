import Foundation
import CryptoKit

enum VaultThumbnailStoreError: Error {
    case invalidBlobId
}

struct VaultThumbnailStore {
    let root: URL

    func createThumbnail(
        sourceURL: URL,
        uti: String,
        category: String,
        keyEpoch: UInt32,
        material: VaultKeyMaterial
    ) throws -> String? {
        let jpeg: Data
        do {
            jpeg = try VaultThumbnailGenerator.makeJPEG(sourceURL: sourceURL, uti: uti, category: category)
        } catch {
            return nil
        }
        let digest = Data(SHA256.hash(data: jpeg))
        let blobId = Self.hex(digest)
        let fm = FileManager.default
        let tempDirectory = root.appendingPathComponent("tmp", isDirectory: true)
        try fm.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        let temporary = tempDirectory.appendingPathComponent("thumb-\(UUID().uuidString).jpg")
        try jpeg.write(to: temporary, options: .atomic)
        try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: temporary.path)
        defer { try? fm.removeItem(at: temporary) }
        let store = VaultFileStore(root: root)
        do {
            _ = try store.storePlaintext(
                sourceURL: temporary,
                blobId: blobId,
                dek: material.dek,
                vaultId: material.vaultId,
                fileId: Data(digest.prefix(16)),
                keyEpoch: keyEpoch
            )
        } catch VaultFileStoreError.destinationExists {
            return blobId
        }
        return blobId
    }

    func loadJPEG(blobId: String, keyEpoch: UInt32, material: VaultKeyMaterial) throws -> Data {
        guard let digest = Self.hexData(blobId), digest.count == 32 else {
            throw VaultThumbnailStoreError.invalidBlobId
        }
        let store = VaultFileStore(root: root)
        let temporary = try store.decryptToTemporary(
            blobId: blobId,
            dek: material.dek,
            vaultId: material.vaultId,
            expectedFileId: Data(digest.prefix(16)),
            expectedKeyEpoch: keyEpoch,
            expectedPlaintextSHA256: digest
        )
        defer { try? FileManager.default.removeItem(at: temporary) }
        return try Data(contentsOf: temporary)
    }

    private static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    private static func hexData(_ value: String) -> Data? {
        guard value.count == 64 else { return nil }
        var data = Data(capacity: 32)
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
