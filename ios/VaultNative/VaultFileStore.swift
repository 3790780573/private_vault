import Foundation

enum VaultFileStoreError: Error {
    case invalidBlobId
    case blobNotFound
    case destinationExists
}

struct VaultStoredBlob: Equatable {
    let blobId: String
    let plaintextLength: UInt64
    let plaintextSHA256: Data
    let chunkCount: UInt64
    let headerDigest: Data
}

struct VaultFileStore {
    let root: URL

    init(root: URL) {
        self.root = root
    }

    private var blobsDirectory: URL {
        root.appendingPathComponent("blobs", isDirectory: true)
    }

    private var stagingDirectory: URL {
        root.appendingPathComponent("staging", isDirectory: true)
    }

    private var temporaryDirectory: URL {
        root.appendingPathComponent("tmp", isDirectory: true)
    }

    func storePlaintext(
        sourceURL: URL,
        blobId: String,
        dek: Data,
        vaultId: Data,
        fileId: Data,
        keyEpoch: UInt32,
        chunkSize: Int = VaultCryptoConstants.defaultFileChunkBytes
    ) throws -> VaultStoredBlob {
        guard validBlobId(blobId) else { throw VaultFileStoreError.invalidBlobId }
        let fm = FileManager.default
        try fm.createDirectory(at: blobsDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        let target = blobsDirectory.appendingPathComponent("\(blobId).pvblob")
        guard !fm.fileExists(atPath: target.path) else {
            throw VaultFileStoreError.destinationExists
        }
        let staged = stagingDirectory.appendingPathComponent("enc-\(UUID().uuidString).tmp")
        let result = try VaultFileCrypto.encryptFile(
            plaintextURL: sourceURL,
            outputURL: staged,
            dek: dek,
            vaultId: vaultId,
            fileId: fileId,
            keyEpoch: keyEpoch,
            chunkSize: chunkSize
        )
        do {
            try fm.moveItem(at: staged, to: target)
            protect(target)
            return VaultStoredBlob(
                blobId: blobId,
                plaintextLength: result.plaintextLength,
                plaintextSHA256: result.plaintextSHA256,
                chunkCount: result.chunkCount,
                headerDigest: result.headerDigest
            )
        } catch {
            try? fm.removeItem(at: staged)
            throw error
        }
    }

    func decryptToTemporary(
        blobId: String,
        dek: Data,
        vaultId: Data,
        expectedFileId: Data,
        expectedKeyEpoch: UInt32,
        expectedPlaintextSHA256: Data,
        fileExtension: String? = nil
    ) throws -> URL {
        guard validBlobId(blobId) else { throw VaultFileStoreError.invalidBlobId }
        let fm = FileManager.default
        let source = blobsDirectory.appendingPathComponent("\(blobId).pvblob")
        guard fm.fileExists(atPath: source.path) else {
            throw VaultFileStoreError.blobNotFound
        }
        try fm.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        let extensionSuffix = Self.safeExtension(fileExtension)
        let output = temporaryDirectory.appendingPathComponent(
            extensionSuffix.isEmpty ? "view-\(UUID().uuidString).tmp" : "view-\(UUID().uuidString).\(extensionSuffix)"
        )
        do {
            _ = try VaultFileCrypto.decryptFile(
                encryptedURL: source,
                outputURL: output,
                dek: dek,
                vaultId: vaultId,
                expectedFileId: expectedFileId,
                expectedKeyEpoch: expectedKeyEpoch,
                expectedPlaintextSHA256: expectedPlaintextSHA256
            )
            protect(output)
            return output
        } catch {
            try? fm.removeItem(at: output)
            throw error
        }
    }

    func removeBlob(_ blobId: String) throws {
        guard validBlobId(blobId) else { throw VaultFileStoreError.invalidBlobId }
        let fm = FileManager.default
        let target = blobsDirectory.appendingPathComponent("\(blobId).pvblob")
        if fm.fileExists(atPath: target.path) {
            try fm.removeItem(at: target)
        }
    }

    private static func safeExtension(_ raw: String?) -> String {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !trimmed.isEmpty, trimmed.count <= 8,
              trimmed.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) }) else {
            return ""
        }
        return trimmed
    }

    func purgeTemporaryFiles() throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: temporaryDirectory.path) {
            try fm.removeItem(at: temporaryDirectory)
        }
    }

    private func validBlobId(_ blobId: String) -> Bool {
        blobId.range(of: #"^[A-Za-z0-9_-]{1,128}$"#, options: .regularExpression) != nil
    }

    private func protect(_ url: URL) {
        let fm = FileManager.default
        try? fm.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: url.path
        )
        var target = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
    }
}
