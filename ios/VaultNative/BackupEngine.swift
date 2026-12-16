import Foundation
import CryptoKit

enum VaultBackupError: Error, Equatable {
    case invalidInput
    case alreadyExists
    case malformed
    case unsupportedVersion
    case invalidCredentials
    case integrityFailure
    case resourceFailure
}

struct VaultBackupFileInput {
    let id: String
    let sourceURL: URL
}

struct VaultBackupSummary: Equatable {
    let backupId: Data
    let fileCount: Int
    let totalDataBytes: UInt64
}

struct VaultRestoredFile {
    let id: String
    let url: URL
    let length: UInt64
    let sha256: Data
}

struct VaultOpenedBackup {
    let backupId: Data
    let vaultId: Data
    let keyEpoch: UInt32
    let createdAtUtcMs: Int64
    let metadataJSON: Data
    let files: [VaultRestoredFile]
    let stagingDirectory: URL
}

private struct VaultBackupManifestFile: Codable {
    let id: String
    let offset: UInt64
    let length: UInt64
    let sha256: Data
}

private struct VaultBackupManifest: Codable {
    let schemaVersion: Int
    let backupId: Data
    let vaultId: Data
    let createdAtUtcMs: Int64
    let metadataJSON: Data
    let files: [VaultBackupManifestFile]
}

private struct VaultBackupHeaderCore: Codable {
    let formatVersion: Int
    let backupId: Data
    let vaultId: Data
    let keyEpoch: UInt32
    let chunkSize: UInt32
    let manifestCipherLength: UInt32
    let dataPlaintextLength: UInt64
    let dataChunkCount: UInt32
    let noncePrefix: Data
    let masterKDF: VaultKDFParameters
    let recoveryKDF: VaultKDFParameters
    let importSalt: Data
    let wrappedBKImport: Data
}

private struct VaultBackupHeader: Codable {
    let core: VaultBackupHeaderCore
    let wrappedBEK: Data
    let bodySHA256: Data
}

enum VaultBackupEngine {
    private static let magic = Data("PVBKP001".utf8)
    private static let formatVersion = 1
    private static let manifestSchemaVersion = 1
    private static let outerPrefixLength = 14
    private static let maximumHeaderBytes = 16 * 1024 * 1024
    private static let maximumManifestBytes = 64 * 1024 * 1024
    private static let maximumStoredFiles = 100_000
    private static let streamReadBytes = 256 * 1024

    static func createBackup(
        config: VaultBackupExportConfig,
        backupKey: Data,
        metadataJSON: Data,
        files: [VaultBackupFileInput],
        createdAtUtcMs: Int64,
        outputURL: URL,
        chunkSize: Int = VaultCryptoConstants.defaultFileChunkBytes
    ) throws -> VaultBackupSummary {
        guard config.vaultId.count == VaultCryptoConstants.idBytes,
              config.keyEpoch > 0,
              config.importSalt.count == 16,
              config.wrappedBKImport.count == VaultKeyEnvelope.wrappedKeyByteCount,
              backupKey.count == VaultCryptoConstants.keyBytes,
              chunkSize >= 1,
              chunkSize <= VaultCryptoConstants.maximumFileChunkBytes,
              createdAtUtcMs >= 0,
              files.count <= maximumStoredFiles else {
            throw VaultBackupError.invalidInput
        }

        let fm = FileManager.default
        guard !fm.fileExists(atPath: outputURL.path) else {
            throw VaultBackupError.alreadyExists
        }

        var ids = Set<String>()
        var lengths = [UInt64]()
        var manifestFiles = [VaultBackupManifestFile]()
        var runningOffset: UInt64 = 0

        for file in files {
            guard !file.id.isEmpty,
                  file.id.count <= 256,
                  ids.insert(file.id).inserted,
                  fm.fileExists(atPath: file.sourceURL.path) else {
                throw VaultBackupError.invalidInput
            }
            let facts = try hashFile(file.sourceURL)
            let (nextOffset, overflow) = runningOffset.addingReportingOverflow(facts.length)
            guard !overflow else {
                throw VaultBackupError.invalidInput
            }
            manifestFiles.append(VaultBackupManifestFile(
                id: file.id,
                offset: runningOffset,
                length: facts.length,
                sha256: facts.sha256
            ))
            lengths.append(facts.length)
            runningOffset = nextOffset
        }

        let chunkSize64 = UInt64(chunkSize)
        let chunkCount64 = runningOffset == 0 ? 0 : (runningOffset - 1) / chunkSize64 + 1
        guard chunkCount64 <= UInt64(UInt32.max - 1) else {
            throw VaultBackupError.invalidInput
        }
        let dataChunkCount = UInt32(chunkCount64)

        let backupId = try VaultRandom.bytes(16)
        let bek = try VaultRandom.bytes(VaultCryptoConstants.keyBytes)
        let noncePrefix = try VaultRandom.bytes(8)
        let manifest = VaultBackupManifest(
            schemaVersion: manifestSchemaVersion,
            backupId: backupId,
            vaultId: config.vaultId,
            createdAtUtcMs: createdAtUtcMs,
            metadataJSON: metadataJSON,
            files: manifestFiles
        )
        let manifestPlain = try canonicalJSON(manifest)
        guard manifestPlain.count <= maximumManifestBytes,
              manifestPlain.count + VaultCryptoConstants.tagBytes <= Int(UInt32.max) else {
            throw VaultBackupError.invalidInput
        }

        let core = VaultBackupHeaderCore(
            formatVersion: formatVersion,
            backupId: backupId,
            vaultId: config.vaultId,
            keyEpoch: config.keyEpoch,
            chunkSize: UInt32(chunkSize),
            manifestCipherLength: UInt32(manifestPlain.count + VaultCryptoConstants.tagBytes),
            dataPlaintextLength: runningOffset,
            dataChunkCount: dataChunkCount,
            noncePrefix: noncePrefix,
            masterKDF: config.masterKDF,
            recoveryKDF: config.recoveryKDF,
            importSalt: config.importSalt,
            wrappedBKImport: config.wrappedBKImport
        )
        let coreJSON = try canonicalJSON(core)
        let coreDigest = Data(SHA256.hash(data: coreJSON))
        let bekWrapAAD = try bekWrapAAD(coreDigest: coreDigest)
        let wrappedBEK = try VaultKeyEnvelope.wrapKey(
            bek,
            using: backupKey,
            aad: bekWrapAAD
        )

        let placeholderHeader = VaultBackupHeader(
            core: core,
            wrappedBEK: wrappedBEK,
            bodySHA256: Data(repeating: 0, count: 32)
        )
        let placeholderHeaderData = try canonicalJSON(placeholderHeader)
        guard placeholderHeaderData.count > 0,
              placeholderHeaderData.count <= maximumHeaderBytes,
              placeholderHeaderData.count <= Int(UInt32.max) else {
            throw VaultBackupError.invalidInput
        }

        let manifestFrame = try sealFrame(
            plaintext: manifestPlain,
            bek: bek,
            noncePrefix: noncePrefix,
            counter: 0,
            isFinal: false,
            coreDigest: coreDigest,
            wrappedBEK: wrappedBEK
        )
        guard manifestFrame.count == Int(core.manifestCipherLength) else {
            throw VaultBackupError.resourceFailure
        }

        guard fm.createFile(atPath: outputURL.path, contents: nil, attributes: nil),
              let output = try? FileHandle(forWritingTo: outputURL) else {
            try? fm.removeItem(at: outputURL)
            throw VaultBackupError.resourceFailure
        }

        var closed = false
        var completed = false
        defer {
            if !closed { try? output.close() }
            if !completed { try? fm.removeItem(at: outputURL) }
        }

        var prefix = Data()
        prefix.append(magic)
        prefix.pvAppendUInt16BE(UInt16(formatVersion))
        prefix.pvAppendUInt32BE(UInt32(placeholderHeaderData.count))
        try output.write(contentsOf: prefix)
        try output.write(contentsOf: placeholderHeaderData)

        var bodyHasher = SHA256()
        bodyHasher.update(data: manifestFrame)
        try output.write(contentsOf: manifestFrame)

        try writeEncryptedDataFrames(
            output: output,
            files: files,
            lengths: lengths,
            chunkSize: chunkSize,
            dataChunkCount: dataChunkCount,
            bek: bek,
            noncePrefix: noncePrefix,
            coreDigest: coreDigest,
            wrappedBEK: wrappedBEK,
            bodyHasher: &bodyHasher
        )

        let bodyDigest = Data(bodyHasher.finalize())
        let finalHeader = VaultBackupHeader(
            core: core,
            wrappedBEK: wrappedBEK,
            bodySHA256: bodyDigest
        )
        let finalHeaderData = try canonicalJSON(finalHeader)
        guard finalHeaderData.count == placeholderHeaderData.count else {
            throw VaultBackupError.resourceFailure
        }

        try output.seek(toOffset: UInt64(outerPrefixLength))
        try output.write(contentsOf: finalHeaderData)
        try output.synchronize()
        try output.close()
        closed = true
        completed = true

        try? fm.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: outputURL.path
        )
        var target = outputURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)

        return VaultBackupSummary(
            backupId: backupId,
            fileCount: files.count,
            totalDataBytes: runningOffset
        )
    }

    static func openBackup(
        backupURL: URL,
        masterPassword: String,
        recoveryKey: String
    ) throws -> VaultOpenedBackup {
        let fm = FileManager.default
        guard fm.fileExists(atPath: backupURL.path) else {
            throw VaultBackupError.invalidInput
        }

        let input = try FileHandle(forReadingFrom: backupURL)
        defer { try? input.close() }

        let prefix = try readExactly(input, count: outerPrefixLength)
        guard Data(prefix.prefix(8)) == magic else {
            throw VaultBackupError.malformed
        }
        let version = readUInt16BE(prefix, at: 8)
        guard version == formatVersion else {
            throw VaultBackupError.unsupportedVersion
        }
        let headerLength = Int(readUInt32BE(prefix, at: 10))
        guard headerLength > 0, headerLength <= maximumHeaderBytes else {
            throw VaultBackupError.malformed
        }

        let headerData = try readExactly(input, count: headerLength)
        let header: VaultBackupHeader
        do {
            header = try JSONDecoder().decode(VaultBackupHeader.self, from: headerData)
        } catch {
            throw VaultBackupError.malformed
        }
        let fileSize = try fileSize(backupURL)
        try validateHeader(header, headerLength: headerLength, fileSize: fileSize)

        let core = header.core
        let coreJSON = try canonicalJSON(core)
        let coreDigest = Data(SHA256.hash(data: coreJSON))

        guard let masterSecret = masterSecretData(masterPassword),
              let parsedRecovery = VaultRecoveryKeyCodec.parse(recoveryKey) else {
            throw VaultBackupError.invalidCredentials
        }

        let masterKEK = try VaultKDF.deriveKey(
            secret: masterSecret,
            parameters: core.masterKDF
        )
        let recoveryKEK = try VaultKDF.deriveKey(
            secret: parsedRecovery.secretBytes,
            parameters: core.recoveryKDF
        )
        var importMaterial = masterKEK
        importMaterial.append(recoveryKEK)
        let importKEK = try VaultKDF.hkdfSHA256(
            inputKeyMaterial: importMaterial,
            salt: core.importSalt,
            info: Data("pv-backup-import-v1".utf8),
            outputByteCount: VaultCryptoConstants.keyBytes
        )
        var importExtra = core.masterKDF.canonicalDigest()
        importExtra.append(core.recoveryKDF.canonicalDigest())

        let backupKey: Data
        do {
            backupKey = try VaultKeyEnvelope.unwrapKey(
                core.wrappedBKImport,
                using: importKEK,
                aad: try VaultAAD.wrap(
                    role: .backupImportToBK,
                    vaultId: core.vaultId,
                    keyEpoch: core.keyEpoch,
                    extra: importExtra
                )
            )
        } catch let error as VaultSecurityError
            where error == .authenticationFailed || error == .invalidWrappedKey {
            throw VaultBackupError.invalidCredentials
        }

        let bek: Data
        do {
            bek = try VaultKeyEnvelope.unwrapKey(
                header.wrappedBEK,
                using: backupKey,
                aad: try bekWrapAAD(coreDigest: coreDigest)
            )
        } catch {
            throw VaultBackupError.integrityFailure
        }

        let manifestFrame = try readExactly(input, count: Int(core.manifestCipherLength))
        var bodyHasher = SHA256()
        bodyHasher.update(data: manifestFrame)
        let manifestPlain = try openFrame(
            sealed: manifestFrame,
            bek: bek,
            noncePrefix: core.noncePrefix,
            counter: 0,
            isFinal: false,
            coreDigest: coreDigest,
            wrappedBEK: header.wrappedBEK
        )
        guard manifestPlain.count <= maximumManifestBytes else {
            throw VaultBackupError.malformed
        }

        let manifest: VaultBackupManifest
        do {
            manifest = try JSONDecoder().decode(VaultBackupManifest.self, from: manifestPlain)
        } catch {
            throw VaultBackupError.malformed
        }
        try validateManifest(manifest, core: core)

        let staging = fm.temporaryDirectory
            .appendingPathComponent("pv-restore-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            var outputURLs = [URL]()
            outputURLs.reserveCapacity(manifest.files.count)
            for index in 0..<manifest.files.count {
                let url = staging.appendingPathComponent("payload-\(index).bin")
                guard fm.createFile(atPath: url.path, contents: nil, attributes: nil) else {
                    throw VaultBackupError.resourceFailure
                }
                outputURLs.append(url)
                if manifest.files[index].length == 0 {
                    let emptyDigest = Data(SHA256.hash(data: Data()))
                    guard emptyDigest == manifest.files[index].sha256 else {
                        throw VaultBackupError.integrityFailure
                    }
                }
            }

            var fileIndex = 0
            while fileIndex < manifest.files.count && manifest.files[fileIndex].length == 0 {
                fileIndex += 1
            }
            var currentHandle: FileHandle?
            var remainingInFile: UInt64 = fileIndex < manifest.files.count
                ? manifest.files[fileIndex].length
                : 0
            var fileHasher = SHA256()
            defer { try? currentHandle?.close() }

            var totalRemaining = core.dataPlaintextLength
            for chunkIndex in 0..<core.dataChunkCount {
                let plainLength = min(UInt64(core.chunkSize), totalRemaining)
                let sealedLength = Int(plainLength) + VaultCryptoConstants.tagBytes
                let sealed = try readExactly(input, count: sealedLength)
                bodyHasher.update(data: sealed)
                let plain = try openFrame(
                    sealed: sealed,
                    bek: bek,
                    noncePrefix: core.noncePrefix,
                    counter: chunkIndex + 1,
                    isFinal: chunkIndex == core.dataChunkCount - 1,
                    coreDigest: coreDigest,
                    wrappedBEK: header.wrappedBEK
                )
                guard UInt64(plain.count) == plainLength else {
                    throw VaultBackupError.integrityFailure
                }

                var offset = 0
                while offset < plain.count {
                    while currentHandle == nil {
                        while fileIndex < manifest.files.count &&
                            manifest.files[fileIndex].length == 0 {
                            fileIndex += 1
                        }
                        guard fileIndex < manifest.files.count else {
                            throw VaultBackupError.malformed
                        }
                        currentHandle = try FileHandle(forWritingTo: outputURLs[fileIndex])
                        remainingInFile = manifest.files[fileIndex].length
                        fileHasher = SHA256()
                    }

                    let take = Int(min(remainingInFile, UInt64(plain.count - offset)))
                    let part = plain.subdata(in: offset..<(offset + take))
                    try currentHandle?.write(contentsOf: part)
                    fileHasher.update(data: part)
                    offset += take
                    remainingInFile -= UInt64(take)
                    totalRemaining -= UInt64(take)

                    if remainingInFile == 0 {
                        let fileDigest = Data(fileHasher.finalize())
                        guard fileDigest == manifest.files[fileIndex].sha256 else {
                            throw VaultBackupError.integrityFailure
                        }
                        try? currentHandle?.close()
                        currentHandle = nil
                        fileIndex += 1
                    }
                }
            }

            guard totalRemaining == 0 else {
                throw VaultBackupError.malformed
            }
            try? currentHandle?.close()
            currentHandle = nil
            while fileIndex < manifest.files.count && manifest.files[fileIndex].length == 0 {
                fileIndex += 1
            }
            guard fileIndex == manifest.files.count else {
                throw VaultBackupError.malformed
            }

            let bodyDigest = Data(bodyHasher.finalize())
            guard constantTimeEquals(bodyDigest, header.bodySHA256) else {
                throw VaultBackupError.integrityFailure
            }

            var restoredFiles = [VaultRestoredFile]()
            restoredFiles.reserveCapacity(manifest.files.count)
            for index in 0..<manifest.files.count {
                let entry = manifest.files[index]
                restoredFiles.append(VaultRestoredFile(
                    id: entry.id,
                    url: outputURLs[index],
                    length: entry.length,
                    sha256: entry.sha256
                ))
            }

            var directory = staging
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? directory.setResourceValues(values)
            for url in outputURLs {
                try? fm.setAttributes(
                    [.protectionKey: FileProtectionType.complete],
                    ofItemAtPath: url.path
                )
            }

            return VaultOpenedBackup(
                backupId: core.backupId,
                vaultId: core.vaultId,
                keyEpoch: core.keyEpoch,
                createdAtUtcMs: manifest.createdAtUtcMs,
                metadataJSON: manifest.metadataJSON,
                files: restoredFiles,
                stagingDirectory: staging
            )
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
    }

    private static func writeEncryptedDataFrames(
        output: FileHandle,
        files: [VaultBackupFileInput],
        lengths: [UInt64],
        chunkSize: Int,
        dataChunkCount: UInt32,
        bek: Data,
        noncePrefix: Data,
        coreDigest: Data,
        wrappedBEK: Data,
        bodyHasher: inout SHA256
    ) throws {
        var fileIndex = 0
        var consumed: UInt64 = 0
        var handle: FileHandle?
        defer { try? handle?.close() }

        for chunkIndex in 0..<dataChunkCount {
            var chunk = Data()
            chunk.reserveCapacity(chunkSize)

            while chunk.count < chunkSize {
                while fileIndex < files.count && lengths[fileIndex] == 0 {
                    fileIndex += 1
                }
                if fileIndex >= files.count {
                    break
                }
                if consumed == lengths[fileIndex] {
                    try? handle?.close()
                    handle = nil
                    consumed = 0
                    fileIndex += 1
                    continue
                }
                if handle == nil {
                    handle = try FileHandle(forReadingFrom: files[fileIndex].sourceURL)
                }
                let remaining = lengths[fileIndex] - consumed
                let want = Int(min(UInt64(chunkSize - chunk.count), remaining))
                let part = try readExactly(handle!, count: want)
                chunk.append(part)
                consumed += UInt64(part.count)
            }

            guard !chunk.isEmpty else {
                throw VaultBackupError.resourceFailure
            }
            let sealed = try sealFrame(
                plaintext: chunk,
                bek: bek,
                noncePrefix: noncePrefix,
                counter: chunkIndex + 1,
                isFinal: chunkIndex == dataChunkCount - 1,
                coreDigest: coreDigest,
                wrappedBEK: wrappedBEK
            )
            bodyHasher.update(data: sealed)
            try output.write(contentsOf: sealed)
        }

        try? handle?.close()
        handle = nil
        if fileIndex < files.count && consumed > 0 && consumed == lengths[fileIndex] {
            fileIndex += 1
            consumed = 0
        }
        while fileIndex < files.count && lengths[fileIndex] == 0 {
            fileIndex += 1
        }
        guard fileIndex == files.count, consumed == 0 else {
            throw VaultBackupError.resourceFailure
        }
    }

    private static func sealFrame(
        plaintext: Data,
        bek: Data,
        noncePrefix: Data,
        counter: UInt32,
        isFinal: Bool,
        coreDigest: Data,
        wrappedBEK: Data
    ) throws -> Data {
        guard bek.count == VaultCryptoConstants.keyBytes,
              noncePrefix.count == 8,
              coreDigest.count == 32,
              wrappedBEK.count == VaultKeyEnvelope.wrappedKeyByteCount else {
            throw VaultBackupError.invalidInput
        }
        let nonceData = frameNonce(noncePrefix: noncePrefix, counter: counter)
        let aad = frameAAD(
            coreDigest: coreDigest,
            wrappedBEK: wrappedBEK,
            counter: counter,
            isFinal: isFinal
        )
        do {
            let nonce = try AES.GCM.Nonce(data: nonceData)
            let sealed = try AES.GCM.seal(
                plaintext,
                using: SymmetricKey(data: bek),
                nonce: nonce,
                authenticating: aad
            )
            var result = Data()
            result.reserveCapacity(sealed.ciphertext.count + sealed.tag.count)
            result.append(sealed.ciphertext)
            result.append(sealed.tag)
            return result
        } catch {
            throw VaultBackupError.integrityFailure
        }
    }

    private static func openFrame(
        sealed: Data,
        bek: Data,
        noncePrefix: Data,
        counter: UInt32,
        isFinal: Bool,
        coreDigest: Data,
        wrappedBEK: Data
    ) throws -> Data {
        guard sealed.count >= VaultCryptoConstants.tagBytes else {
            throw VaultBackupError.integrityFailure
        }
        let ciphertext = Data(sealed.prefix(sealed.count - VaultCryptoConstants.tagBytes))
        let tag = Data(sealed.suffix(VaultCryptoConstants.tagBytes))
        let nonceData = frameNonce(noncePrefix: noncePrefix, counter: counter)
        let aad = frameAAD(
            coreDigest: coreDigest,
            wrappedBEK: wrappedBEK,
            counter: counter,
            isFinal: isFinal
        )
        do {
            let nonce = try AES.GCM.Nonce(data: nonceData)
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
            return try AES.GCM.open(
                box,
                using: SymmetricKey(data: bek),
                authenticating: aad
            )
        } catch {
            throw VaultBackupError.integrityFailure
        }
    }

    private static func frameNonce(noncePrefix: Data, counter: UInt32) -> Data {
        var nonce = noncePrefix
        nonce.pvAppendUInt32BE(counter)
        return nonce
    }

    private static func frameAAD(
        coreDigest: Data,
        wrappedBEK: Data,
        counter: UInt32,
        isFinal: Bool
    ) -> Data {
        var aad = Data("pv-backup-frame-v1".utf8)
        aad.append(coreDigest)
        aad.append(wrappedBEK)
        aad.pvAppendUInt32BE(counter)
        aad.append(isFinal ? 1 : 0)
        return aad
    }

    private static func bekWrapAAD(coreDigest: Data) throws -> Data {
        guard coreDigest.count == 32 else {
            throw VaultBackupError.invalidInput
        }
        var aad = Data("pv-backup-bek-wrap-v1".utf8)
        aad.append(coreDigest)
        return aad
    }

    private static func validateHeader(
        _ header: VaultBackupHeader,
        headerLength: Int,
        fileSize: UInt64
    ) throws {
        let core = header.core
        guard core.formatVersion == formatVersion else {
            throw VaultBackupError.unsupportedVersion
        }
        guard core.backupId.count == 16,
              core.vaultId.count == VaultCryptoConstants.idBytes,
              core.keyEpoch > 0,
              core.chunkSize >= 1,
              core.chunkSize <= UInt32(VaultCryptoConstants.maximumFileChunkBytes),
              core.noncePrefix.count == 8,
              core.importSalt.count == 16,
              core.wrappedBKImport.count == VaultKeyEnvelope.wrappedKeyByteCount,
              header.wrappedBEK.count == VaultKeyEnvelope.wrappedKeyByteCount,
              header.bodySHA256.count == 32 else {
            throw VaultBackupError.malformed
        }

        guard core.manifestCipherLength >= UInt32(VaultCryptoConstants.tagBytes) else {
            throw VaultBackupError.malformed
        }
        let manifestPlainBytes = Int(core.manifestCipherLength) - VaultCryptoConstants.tagBytes
        guard manifestPlainBytes <= maximumManifestBytes else {
            throw VaultBackupError.malformed
        }

        let expectedChunks = core.dataPlaintextLength == 0
            ? 0
            : (core.dataPlaintextLength - 1) / UInt64(core.chunkSize) + 1
        guard expectedChunks == UInt64(core.dataChunkCount),
              core.dataChunkCount <= UInt32.max - 1 else {
            throw VaultBackupError.malformed
        }

        let (tagBytes, overflow1) = UInt64(core.dataChunkCount)
            .multipliedReportingOverflow(by: UInt64(VaultCryptoConstants.tagBytes))
        let (bodyBytes, overflow2) = core.dataPlaintextLength.addingReportingOverflow(tagBytes)
        let (withManifest, overflow3) = bodyBytes.addingReportingOverflow(
            UInt64(core.manifestCipherLength)
        )
        let (withPrefix, overflow4) = withManifest.addingReportingOverflow(
            UInt64(outerPrefixLength + headerLength)
        )
        guard !overflow1, !overflow2, !overflow3, !overflow4,
              withPrefix == fileSize else {
            throw VaultBackupError.malformed
        }
    }

    private static func validateManifest(
        _ manifest: VaultBackupManifest,
        core: VaultBackupHeaderCore
    ) throws {
        guard manifest.schemaVersion == manifestSchemaVersion,
              manifest.backupId == core.backupId,
              manifest.vaultId == core.vaultId,
              manifest.createdAtUtcMs >= 0,
              manifest.files.count <= maximumStoredFiles else {
            throw VaultBackupError.malformed
        }

        var ids = Set<String>()
        var expectedOffset: UInt64 = 0
        for entry in manifest.files {
            guard !entry.id.isEmpty,
                  entry.id.count <= 256,
                  ids.insert(entry.id).inserted,
                  entry.offset == expectedOffset,
                  entry.sha256.count == 32 else {
                throw VaultBackupError.malformed
            }
            let (nextOffset, overflow) = expectedOffset.addingReportingOverflow(entry.length)
            guard !overflow else {
                throw VaultBackupError.malformed
            }
            expectedOffset = nextOffset
        }
        guard expectedOffset == core.dataPlaintextLength else {
            throw VaultBackupError.malformed
        }
    }

    private static func canonicalJSON<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }

    private static func masterSecretData(_ password: String) -> Data? {
        let normalized = password.precomposedStringWithCanonicalMapping
        guard !normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return Data(normalized.utf8)
    }

    private static func hashFile(_ url: URL) throws -> (length: UInt64, sha256: Data) {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        var length: UInt64 = 0
        while true {
            let part = try handle.read(upToCount: streamReadBytes)
            guard let part = part, !part.isEmpty else {
                break
            }
            hasher.update(data: part)
            length += UInt64(part.count)
        }
        return (length, Data(hasher.finalize()))
    }

    private static func readExactly(_ handle: FileHandle, count: Int) throws -> Data {
        guard count >= 0 else {
            throw VaultBackupError.malformed
        }
        if count == 0 {
            return Data()
        }
        var data = Data()
        data.reserveCapacity(count)
        while data.count < count {
            let part = try handle.read(upToCount: count - data.count)
            guard let part = part, !part.isEmpty else {
                throw VaultBackupError.malformed
            }
            data.append(part)
        }
        return data
    }

    private static func fileSize(_ url: URL) throws -> UInt64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = attributes[.size] as? NSNumber else {
            throw VaultBackupError.resourceFailure
        }
        return size.uint64Value
    }

    private static func readUInt16BE(_ data: Data, at offset: Int) -> UInt16 {
        (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
    }

    private static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24) |
            (UInt32(data[offset + 1]) << 16) |
            (UInt32(data[offset + 2]) << 8) |
            UInt32(data[offset + 3])
    }

    private static func constantTimeEquals(_ left: Data, _ right: Data) -> Bool {
        guard left.count == right.count else {
            return false
        }
        var difference: UInt8 = 0
        for index in 0..<left.count {
            difference |= left[index] ^ right[index]
        }
        return difference == 0
    }
}
