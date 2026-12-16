import Foundation
import CryptoKit

enum VaultIndexKind: String {
    case library = "library"
    case trash = "trash"
}

enum VaultIndexStoreError: Error {
    case missingKey
    case malformed
    case unsupportedVersion
    case keyEpochMismatch
    case integrityFailure
    case writeFailed
}

struct VaultEncryptedIndexStore {
    let root: URL
    private static let magic = Data("PVINDEX1".utf8)
    private static let version: UInt16 = 1
    private static let headerBytes = 26
    private static let nonceBytes = VaultCryptoConstants.nonceBytes
    private static let tagBytes = VaultCryptoConstants.tagBytes

    init(root: URL) {
        self.root = root
    }

    func loadLibrary(material: VaultKeyMaterial) throws -> Data? {
        try load(kind: .library, key: material.libraryIndexKey, material: material)
    }

    func saveLibrary(json: Data, material: VaultKeyMaterial) throws {
        try save(json: json, kind: .library, key: material.libraryIndexKey, material: material)
    }

    func loadTrash(material: VaultKeyMaterial) throws -> Data? {
        guard let key = material.trashIndexKey else { throw VaultIndexStoreError.missingKey }
        return try load(kind: .trash, key: key, material: material)
    }

    func saveTrash(json: Data, material: VaultKeyMaterial) throws {
        guard let key = material.trashIndexKey else { throw VaultIndexStoreError.missingKey }
        try save(json: json, kind: .trash, key: key, material: material)
    }

    private func fileURL(for kind: VaultIndexKind) -> URL {
        root.appendingPathComponent("indexes", isDirectory: true)
            .appendingPathComponent("\(kind.rawValue).pvx")
    }

    private func load(
        kind: VaultIndexKind,
        key: Data,
        material: VaultKeyMaterial
    ) throws -> Data? {
        let fm = FileManager.default
        let url = fileURL(for: kind)
        guard fm.fileExists(atPath: url.path) else { return nil }
        let file = try Data(contentsOf: url)
        guard file.count >= Self.headerBytes + Self.tagBytes else {
            throw VaultIndexStoreError.malformed
        }
        guard Data(file.prefix(8)) == Self.magic else {
            throw VaultIndexStoreError.malformed
        }
        let fileVersion = UInt16(file[8]) << 8 | UInt16(file[9])
        guard fileVersion == Self.version else {
            throw VaultIndexStoreError.unsupportedVersion
        }
        let epoch = UInt32(file[10]) << 24 | UInt32(file[11]) << 16 |
            UInt32(file[12]) << 8 | UInt32(file[13])
        guard epoch == material.keyEpoch else {
            throw VaultIndexStoreError.keyEpochMismatch
        }
        let nonceData = file.subdata(in: 14..<26)
        let ciphertext = file.subdata(in: 26..<(file.count - Self.tagBytes))
        let tag = file.suffix(Self.tagBytes)
        let aad = aad(kind: kind, material: material)
        do {
            let nonce = try AES.GCM.Nonce(data: nonceData)
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
            return try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: aad)
        } catch {
            throw VaultIndexStoreError.integrityFailure
        }
    }

    private func save(
        json: Data,
        kind: VaultIndexKind,
        key: Data,
        material: VaultKeyMaterial
    ) throws {
        guard key.count == VaultCryptoConstants.keyBytes else {
            throw VaultIndexStoreError.missingKey
        }
        let nonceData = try VaultRandom.bytes(Self.nonceBytes)
        let aad = aad(kind: kind, material: material)
        let sealed: AES.GCM.SealedBox
        do {
            let nonce = try AES.GCM.Nonce(data: nonceData)
            sealed = try AES.GCM.seal(
                json,
                using: SymmetricKey(data: key),
                nonce: nonce,
                authenticating: aad
            )
        } catch {
            throw VaultIndexStoreError.integrityFailure
        }
        var file = Data()
        file.append(Self.magic)
        file.pvAppendUInt16BE(Self.version)
        file.pvAppendUInt32BE(material.keyEpoch)
        file.append(nonceData)
        file.append(sealed.ciphertext)
        file.append(sealed.tag)
        let fm = FileManager.default
        let url = fileURL(for: kind)
        do {
            try fm.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try file.write(to: url, options: .atomic)
            try? fm.setAttributes(
                [.protectionKey: FileProtectionType.complete],
                ofItemAtPath: url.path
            )
            var target = url
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? target.setResourceValues(values)
        } catch {
            throw VaultIndexStoreError.writeFailed
        }
    }

    private func aad(kind: VaultIndexKind, material: VaultKeyMaterial) -> Data {
        var aad = Data("pv-index-aad-v1".utf8)
        aad.append(Data(kind.rawValue.utf8))
        aad.append(material.vaultId)
        aad.pvAppendUInt32BE(material.keyEpoch)
        return aad
    }
}
