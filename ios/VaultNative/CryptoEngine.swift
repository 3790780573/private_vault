import Foundation
import CryptoKit
import Security

enum VaultSecurityError: Error, Equatable {
    case randomUnavailable
    case invalidParameters
    case invalidKeyLength
    case invalidKDFParameters
    case unsupportedKDF
    case keyDerivationFailed
    case authenticationFailed
    case invalidWrappedKey
    case unsupportedContainerVersion
    case malformedHeader
    case unexpectedEOF
    case keyEpochMismatch
    case fileIdMismatch
    case digestMismatch
    case ioFailure
    case keychain(OSStatus)
    case invalidDeviceFactor
}

enum VaultCryptoConstants {
    static let keyBytes = 32
    static let nonceBytes = 12
    static let tagBytes = 16
    static let idBytes = 16
    static let saltMinimumBytes = 16
    static let saltMaximumBytes = 64
    static let defaultFileChunkBytes = 1024 * 1024
    static let maximumFileChunkBytes = 8 * 1024 * 1024
}

extension Data {
    mutating func pvAppendUInt16BE(_ value: UInt16) {
        append(UInt8(truncatingIfNeeded: value >> 8))
        append(UInt8(truncatingIfNeeded: value))
    }

    mutating func pvAppendUInt32BE(_ value: UInt32) {
        append(UInt8(truncatingIfNeeded: value >> 24))
        append(UInt8(truncatingIfNeeded: value >> 16))
        append(UInt8(truncatingIfNeeded: value >> 8))
        append(UInt8(truncatingIfNeeded: value))
    }

    mutating func pvAppendUInt64BE(_ value: UInt64) {
        append(UInt8(truncatingIfNeeded: value >> 56))
        append(UInt8(truncatingIfNeeded: value >> 48))
        append(UInt8(truncatingIfNeeded: value >> 40))
        append(UInt8(truncatingIfNeeded: value >> 32))
        append(UInt8(truncatingIfNeeded: value >> 24))
        append(UInt8(truncatingIfNeeded: value >> 16))
        append(UInt8(truncatingIfNeeded: value >> 8))
        append(UInt8(truncatingIfNeeded: value))
    }
}

struct VaultBlobHeader: Equatable {
    let version: UInt16
    let keyEpoch: UInt32
    let fileId: Data
    let chunkSize: UInt32
    let chunkCount: UInt64
    let plaintextLength: UInt64
    let wrappedFEK: Data
    let headerDigest: Data
}

struct VaultEncryptedFileResult: Equatable {
    let plaintextLength: UInt64
    let plaintextSHA256: Data
    let chunkCount: UInt64
    let headerDigest: Data
}

private struct PVByteReader {
    private let data: Data
    private var offset = 0

    init(_ data: Data) {
        self.data = data
    }

    var remaining: Int { data.count - offset }

    mutating func read(_ count: Int) throws -> Data {
        guard count >= 0, count <= remaining else {
            throw VaultSecurityError.malformedHeader
        }
        let start = data.index(data.startIndex, offsetBy: offset)
        let end = data.index(start, offsetBy: count)
        offset += count
        return Data(data[start..<end])
    }

    mutating func readUnsigned<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
        let bytes = try read(MemoryLayout<T>.size)
        var value: T = 0
        for byte in bytes {
            value = (value << 8) | T(truncatingIfNeeded: byte)
        }
        return value
    }
}

enum VaultFileCrypto {
    private static let blobMagic = Data("PVBLOB01".utf8)
    private static let headerFixedPrefixLength = 52

    static func encryptFile(
        plaintextURL: URL,
        outputURL: URL,
        dek: Data,
        vaultId: Data,
        fileId: Data,
        keyEpoch: UInt32,
        chunkSize: Int = VaultCryptoConstants.defaultFileChunkBytes
    ) throws -> VaultEncryptedFileResult {
        try validateBaseArguments(
            dek: dek,
            vaultId: vaultId,
            fileId: fileId,
            keyEpoch: keyEpoch,
            chunkSize: chunkSize
        )

        let fm = FileManager.default
        guard fm.fileExists(atPath: plaintextURL.path),
              !fm.fileExists(atPath: outputURL.path) else {
            throw VaultSecurityError.ioFailure
        }

        let plaintextLength = try fileSize(at: plaintextURL)
        let chunkSize64 = UInt64(chunkSize)
        let chunkCount = plaintextLength == 0
            ? 0
            : (plaintextLength - 1) / chunkSize64 + 1

        let fek = try VaultRandom.bytes(VaultCryptoConstants.keyBytes)
        let fekAAD = try VaultAAD.wrap(
            role: .dekToFileKey,
            vaultId: vaultId,
            keyEpoch: keyEpoch,
            extra: fileId
        )
        let wrappedFEK = try VaultKeyEnvelope.wrapKey(fek, using: dek, aad: fekAAD)
        guard wrappedFEK.count == VaultKeyEnvelope.wrappedKeyByteCount else {
            throw VaultSecurityError.invalidWrappedKey
        }

        var prefix = Data()
        prefix.append(blobMagic)
        prefix.pvAppendUInt16BE(1)
        prefix.pvAppendUInt32BE(keyEpoch)
        prefix.append(fileId)
        prefix.pvAppendUInt32BE(UInt32(chunkSize))
        prefix.pvAppendUInt64BE(chunkCount)
        prefix.pvAppendUInt64BE(plaintextLength)
        prefix.pvAppendUInt16BE(UInt16(wrappedFEK.count))
        prefix.append(wrappedFEK)

        let headerDigest = Data(SHA256.hash(data: prefix))

        guard fm.createFile(atPath: outputURL.path, contents: nil, attributes: nil) else {
            throw VaultSecurityError.ioFailure
        }
        guard let output = try? FileHandle(forWritingTo: outputURL) else {
            try? fm.removeItem(at: outputURL)
            throw VaultSecurityError.ioFailure
        }

        var outputClosed = false
        var completed = false
        defer {
            if !outputClosed { try? output.close() }
            if !completed { try? fm.removeItem(at: outputURL) }
        }

        try output.write(contentsOf: prefix)
        try output.write(contentsOf: headerDigest)

        let input = try FileHandle(forReadingFrom: plaintextURL)
        defer { try? input.close() }

        var hasher = SHA256()
        var remaining = plaintextLength
        var index: UInt64 = 0

        while index < chunkCount {
            let expected = Int(min(chunkSize64, remaining))
            let plain = try readExactly(input, count: expected)
            hasher.update(data: plain)
            let sealed = try sealChunk(
                plaintext: plain,
                fek: fek,
                headerDigest: headerDigest,
                index: index,
                total: chunkCount
            )
            try output.write(contentsOf: sealed)
            remaining -= UInt64(plain.count)
            index += 1
        }

        guard remaining == 0 else {
            throw VaultSecurityError.unexpectedEOF
        }

        let digest = Data(hasher.finalize())
        try output.synchronize()
        try output.close()
        outputClosed = true
        completed = true

        return VaultEncryptedFileResult(
            plaintextLength: plaintextLength,
            plaintextSHA256: digest,
            chunkCount: chunkCount,
            headerDigest: headerDigest
        )
    }

    static func decryptFile(
        encryptedURL: URL,
        outputURL: URL,
        dek: Data,
        vaultId: Data,
        expectedFileId: Data,
        expectedKeyEpoch: UInt32,
        expectedPlaintextSHA256: Data
    ) throws -> VaultEncryptedFileResult {
        guard dek.count == VaultCryptoConstants.keyBytes,
              vaultId.count == VaultCryptoConstants.idBytes,
              expectedFileId.count == VaultCryptoConstants.idBytes,
              expectedKeyEpoch > 0,
              expectedPlaintextSHA256.count == 32 else {
            throw VaultSecurityError.invalidParameters
        }

        let fm = FileManager.default
        guard fm.fileExists(atPath: encryptedURL.path),
              !fm.fileExists(atPath: outputURL.path) else {
            throw VaultSecurityError.ioFailure
        }

        let input = try FileHandle(forReadingFrom: encryptedURL)
        defer { try? input.close() }

        let header = try readHeader(from: input, totalFileSize: try fileSize(at: encryptedURL))
        guard header.keyEpoch == expectedKeyEpoch else {
            throw VaultSecurityError.keyEpochMismatch
        }
        guard header.fileId == expectedFileId else {
            throw VaultSecurityError.fileIdMismatch
        }

        let fekAAD = try VaultAAD.wrap(
            role: .dekToFileKey,
            vaultId: vaultId,
            keyEpoch: header.keyEpoch,
            extra: header.fileId
        )
        let fek = try VaultKeyEnvelope.unwrapKey(header.wrappedFEK, using: dek, aad: fekAAD)

        guard fm.createFile(atPath: outputURL.path, contents: nil, attributes: nil) else {
            throw VaultSecurityError.ioFailure
        }
        guard let output = try? FileHandle(forWritingTo: outputURL) else {
            try? fm.removeItem(at: outputURL)
            throw VaultSecurityError.ioFailure
        }

        var outputClosed = false
        var completed = false
        defer {
            if !outputClosed { try? output.close() }
            if !completed { try? fm.removeItem(at: outputURL) }
        }

        var hasher = SHA256()
        var remaining = header.plaintextLength
        var index: UInt64 = 0

        while index < header.chunkCount {
            let plainLength = min(UInt64(header.chunkSize), remaining)
            let sealedLength = Int(plainLength) + VaultCryptoConstants.tagBytes
            let sealed = try readExactly(input, count: sealedLength)
            let plain = try openChunk(
                sealed: sealed,
                fek: fek,
                headerDigest: header.headerDigest,
                index: index,
                total: header.chunkCount
            )
            guard UInt64(plain.count) == plainLength else {
                throw VaultSecurityError.authenticationFailed
            }
            try output.write(contentsOf: plain)
            hasher.update(data: plain)
            remaining -= UInt64(plain.count)
            index += 1
        }

        guard remaining == 0 else {
            throw VaultSecurityError.unexpectedEOF
        }

        let digest = Data(hasher.finalize())
        guard constantTimeEquals(digest, expectedPlaintextSHA256) else {
            throw VaultSecurityError.digestMismatch
        }

        try output.synchronize()
        try output.close()
        outputClosed = true
        completed = true

        return VaultEncryptedFileResult(
            plaintextLength: header.plaintextLength,
            plaintextSHA256: digest,
            chunkCount: header.chunkCount,
            headerDigest: header.headerDigest
        )
    }

    private static func validateBaseArguments(
        dek: Data,
        vaultId: Data,
        fileId: Data,
        keyEpoch: UInt32,
        chunkSize: Int
    ) throws {
        guard dek.count == VaultCryptoConstants.keyBytes,
              vaultId.count == VaultCryptoConstants.idBytes,
              fileId.count == VaultCryptoConstants.idBytes,
              keyEpoch > 0,
              chunkSize >= 1,
              chunkSize <= VaultCryptoConstants.maximumFileChunkBytes else {
            throw VaultSecurityError.invalidParameters
        }
    }

    private static func sealChunk(
        plaintext: Data,
        fek: Data,
        headerDigest: Data,
        index: UInt64,
        total: UInt64
    ) throws -> Data {
        guard total > 0, index < total,
              fek.count == VaultCryptoConstants.keyBytes,
              headerDigest.count == 32 else {
            throw VaultSecurityError.invalidParameters
        }

        var nonceBytes = Data([0, 0, 0, 0])
        nonceBytes.pvAppendUInt64BE(index)

        let nonce: AES.GCM.Nonce
        do {
            nonce = try AES.GCM.Nonce(data: nonceBytes)
        } catch {
            throw VaultSecurityError.invalidParameters
        }

        let aad = chunkAAD(headerDigest: headerDigest, index: index, total: total)

        do {
            let sealed = try AES.GCM.seal(
                plaintext,
                using: SymmetricKey(data: fek),
                nonce: nonce,
                authenticating: aad
            )
            var output = Data()
            output.reserveCapacity(sealed.ciphertext.count + sealed.tag.count)
            output.append(sealed.ciphertext)
            output.append(sealed.tag)
            return output
        } catch {
            throw VaultSecurityError.authenticationFailed
        }
    }

    private static func openChunk(
        sealed: Data,
        fek: Data,
        headerDigest: Data,
        index: UInt64,
        total: UInt64
    ) throws -> Data {
        guard sealed.count >= VaultCryptoConstants.tagBytes,
              total > 0, index < total,
              fek.count == VaultCryptoConstants.keyBytes,
              headerDigest.count == 32 else {
            throw VaultSecurityError.authenticationFailed
        }

        var nonceBytes = Data([0, 0, 0, 0])
        nonceBytes.pvAppendUInt64BE(index)

        let ciphertext = Data(sealed.prefix(sealed.count - VaultCryptoConstants.tagBytes))
        let tag = Data(sealed.suffix(VaultCryptoConstants.tagBytes))
        let aad = chunkAAD(headerDigest: headerDigest, index: index, total: total)

        do {
            let nonce = try AES.GCM.Nonce(data: nonceBytes)
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
            return try AES.GCM.open(box, using: SymmetricKey(data: fek), authenticating: aad)
        } catch {
            throw VaultSecurityError.authenticationFailed
        }
    }

    private static func chunkAAD(
        headerDigest: Data,
        index: UInt64,
        total: UInt64
    ) -> Data {
        var aad = Data("pv-chunk-v1".utf8)
        aad.append(headerDigest)
        aad.pvAppendUInt64BE(index)
        aad.pvAppendUInt64BE(total)
        aad.append(index == total - 1 ? 1 : 0)
        return aad
    }

    private static func readHeader(
        from handle: FileHandle,
        totalFileSize: UInt64
    ) throws -> VaultBlobHeader {
        let fixed = try readExactly(handle, count: headerFixedPrefixLength)
        var reader = PVByteReader(fixed)

        let magic = try reader.read(8)
        guard magic == blobMagic else {
            throw VaultSecurityError.malformedHeader
        }

        let version = try reader.readUnsigned(UInt16.self)
        guard version == 1 else {
            throw VaultSecurityError.unsupportedContainerVersion
        }

        let keyEpoch = try reader.readUnsigned(UInt32.self)
        let fileId = try reader.read(VaultCryptoConstants.idBytes)
        let chunkSize = try reader.readUnsigned(UInt32.self)
        let chunkCount = try reader.readUnsigned(UInt64.self)
        let plaintextLength = try reader.readUnsigned(UInt64.self)
        let wrappedLength = Int(try reader.readUnsigned(UInt16.self))

        guard wrappedLength == VaultKeyEnvelope.wrappedKeyByteCount else {
            throw VaultSecurityError.malformedHeader
        }

        let wrappedFEK = try readExactly(handle, count: wrappedLength)
        let headerDigest = try readExactly(handle, count: 32)

        var authenticatedHeader = Data()
        authenticatedHeader.append(fixed)
        authenticatedHeader.append(wrappedFEK)
        let computedDigest = Data(SHA256.hash(data: authenticatedHeader))
        guard constantTimeEquals(computedDigest, headerDigest) else {
            throw VaultSecurityError.digestMismatch
        }

        let header = VaultBlobHeader(
            version: version,
            keyEpoch: keyEpoch,
            fileId: fileId,
            chunkSize: chunkSize,
            chunkCount: chunkCount,
            plaintextLength: plaintextLength,
            wrappedFEK: wrappedFEK,
            headerDigest: headerDigest
        )
        try validateLayout(header, totalFileSize: totalFileSize)
        return header
    }

    private static func validateLayout(
        _ header: VaultBlobHeader,
        totalFileSize: UInt64
    ) throws {
        guard header.version == 1 else {
            throw VaultSecurityError.unsupportedContainerVersion
        }
        guard header.keyEpoch > 0,
              header.fileId.count == VaultCryptoConstants.idBytes,
              header.wrappedFEK.count == VaultKeyEnvelope.wrappedKeyByteCount else {
            throw VaultSecurityError.malformedHeader
        }
        guard header.chunkSize >= 1,
              header.chunkSize <= UInt32(VaultCryptoConstants.maximumFileChunkBytes) else {
            throw VaultSecurityError.malformedHeader
        }

        let expectedChunkCount = header.plaintextLength == 0
            ? 0
            : (header.plaintextLength - 1) / UInt64(header.chunkSize) + 1
        guard header.chunkCount == expectedChunkCount else {
            throw VaultSecurityError.malformedHeader
        }

        let (tagBytes, overflow1) = header.chunkCount.multipliedReportingOverflow(
            by: UInt64(VaultCryptoConstants.tagBytes)
        )
        let (cipherBody, overflow2) = header.plaintextLength.addingReportingOverflow(tagBytes)
        let headerLength = UInt64(headerFixedPrefixLength + header.wrappedFEK.count + 32)
        let (expectedFileSize, overflow3) = cipherBody.addingReportingOverflow(headerLength)
        guard !overflow1, !overflow2, !overflow3, expectedFileSize == totalFileSize else {
            throw VaultSecurityError.malformedHeader
        }
    }

    private static func readExactly(_ handle: FileHandle, count: Int) throws -> Data {
        guard count >= 0 else {
            throw VaultSecurityError.ioFailure
        }
        if count == 0 {
            return Data()
        }
        var result = Data()
        result.reserveCapacity(count)
        while result.count < count {
            let part = try handle.read(upToCount: count - result.count)
            guard let part = part, !part.isEmpty else {
                throw VaultSecurityError.unexpectedEOF
            }
            result.append(part)
        }
        return result
    }

    private static func fileSize(at url: URL) throws -> UInt64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = attributes[.size] as? NSNumber else {
            throw VaultSecurityError.ioFailure
        }
        return size.uint64Value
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
