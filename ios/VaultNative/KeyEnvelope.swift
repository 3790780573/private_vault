import Foundation
import CryptoKit
import CommonCrypto
import Security

enum VaultRandom {
    static func bytes(_ count: Int) throws -> Data {
        guard count >= 0 else {
            throw VaultSecurityError.randomUnavailable
        }
        if count == 0 {
            return Data()
        }
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let base = buffer.baseAddress else {
                return errSecParam
            }
            return SecRandomCopyBytes(kSecRandomDefault, count, base)
        }
        guard status == errSecSuccess else {
            throw VaultSecurityError.randomUnavailable
        }
        return data
    }
}

enum VaultKDFAlgorithm: String, Codable {
    case pbkdf2HmacSha256 = "pbkdf2-hmac-sha256"
}

struct VaultKDFParameters: Codable, Equatable {
    let algorithm: VaultKDFAlgorithm
    let iterations: UInt32
    let salt: Data

    private enum CodingKeys: String, CodingKey {
        case algorithm, iterations, salt
    }

    init(
        algorithm: VaultKDFAlgorithm = .pbkdf2HmacSha256,
        iterations: UInt32 = VaultKDF.defaultIterations,
        salt: Data
    ) throws {
        guard iterations >= VaultKDF.minimumIterations,
              iterations <= VaultKDF.maximumIterations else {
            throw VaultSecurityError.invalidKDFParameters
        }
        guard salt.count >= VaultCryptoConstants.saltMinimumBytes,
              salt.count <= VaultCryptoConstants.saltMaximumBytes else {
            throw VaultSecurityError.invalidKDFParameters
        }
        self.algorithm = algorithm
        self.iterations = iterations
        self.salt = salt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            algorithm: try container.decode(VaultKDFAlgorithm.self, forKey: .algorithm),
            iterations: try container.decode(UInt32.self, forKey: .iterations),
            salt: try container.decode(Data.self, forKey: .salt)
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(algorithm, forKey: .algorithm)
        try container.encode(iterations, forKey: .iterations)
        try container.encode(salt, forKey: .salt)
    }

    func canonicalDigest() -> Data {
        var canonical = Data(algorithm.rawValue.utf8)
        canonical.append(0)
        canonical.pvAppendUInt32BE(iterations)
        canonical.pvAppendUInt32BE(UInt32(salt.count))
        canonical.append(salt)
        return Data(SHA256.hash(data: canonical))
    }
}

enum VaultKDF {
    static let defaultIterations: UInt32 = 600_000
    static let minimumIterations: UInt32 = 100_000
    static let maximumIterations: UInt32 = 5_000_000

    static func deriveKey(
        secret: Data,
        parameters: VaultKDFParameters
    ) throws -> Data {
        switch parameters.algorithm {
        case .pbkdf2HmacSha256:
            return try pbkdf2SHA256(
                secret: secret,
                salt: parameters.salt,
                iterations: parameters.iterations,
                outputLength: VaultCryptoConstants.keyBytes
            )
        }
    }

    static func deriveDeviceBoundKEK(
        secret: Data,
        parameters: VaultKDFParameters,
        deviceFactor: Data
    ) throws -> Data {
        guard deviceFactor.count == VaultCryptoConstants.keyBytes else {
            throw VaultSecurityError.invalidDeviceFactor
        }
        let base = try deriveKey(secret: secret, parameters: parameters)
        var input = base
        input.append(deviceFactor)
        return try hkdfSHA256(
            inputKeyMaterial: input,
            salt: parameters.salt,
            info: Data("pv-device-bound-kek-v1".utf8),
            outputByteCount: VaultCryptoConstants.keyBytes
        )
    }

    static func pbkdf2SHA256(
        secret: Data,
        salt: Data,
        iterations: UInt32,
        outputLength: Int = VaultCryptoConstants.keyBytes
    ) throws -> Data {
        guard !secret.isEmpty,
              !salt.isEmpty,
              iterations >= 1,
              outputLength >= 1,
              outputLength <= 64 else {
            throw VaultSecurityError.invalidKDFParameters
        }

        var derived = Data(count: outputLength)
        let status: Int32 = secret.withUnsafeBytes { secretBuffer -> Int32 in
            guard let password = secretBuffer.baseAddress?.assumingMemoryBound(to: Int8.self) else {
                return Int32(kCCParamError)
            }
            return salt.withUnsafeBytes { saltBuffer -> Int32 in
                guard let saltBytes = saltBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                    return Int32(kCCParamError)
                }
                return derived.withUnsafeMutableBytes { outputBuffer -> Int32 in
                    guard let output = outputBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                        return Int32(kCCParamError)
                    }
                    return CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        password,
                        secret.count,
                        saltBytes,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        iterations,
                        output,
                        outputLength
                    )
                }
            }
        }

        guard status == kCCSuccess else {
            throw VaultSecurityError.keyDerivationFailed
        }
        return derived
    }

    static func hkdfSHA256(
        inputKeyMaterial: Data,
        salt: Data,
        info: Data,
        outputByteCount: Int = VaultCryptoConstants.keyBytes
    ) throws -> Data {
        guard !inputKeyMaterial.isEmpty,
              outputByteCount >= 1,
              outputByteCount <= 255 * VaultCryptoConstants.keyBytes else {
            throw VaultSecurityError.invalidKDFParameters
        }
        let derived = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: inputKeyMaterial),
            salt: salt,
            info: info,
            outputByteCount: outputByteCount
        )
        return derived.withUnsafeBytes { Data($0) }
    }
}

enum VaultWrapRole: String {
    case masterToDEK = "master-to-dek"
    case masterToLibraryIndex = "master-to-library-index"
    case masterToTrashIndex = "master-to-trash-index"
    case recoveryToDEK = "recovery-to-dek"
    case recoveryToLibraryIndex = "recovery-to-library-index"
    case recoveryToTrashIndex = "recovery-to-trash-index"
    case libraryIndexToDEK = "library-index-to-dek"
    case unlockToLibraryIndex = "unlock-to-library-index"
    case trashToTrashIndex = "trash-to-trash-index"
    case dekToFileKey = "dek-to-file-key"
    case backupImportToBK = "backup-import-to-bk"
    case deviceToBK = "device-to-bk"
}

enum VaultAAD {
    static func wrap(
        role: VaultWrapRole,
        vaultId: Data,
        keyEpoch: UInt32,
        extra: Data = Data()
    ) throws -> Data {
        guard vaultId.count == VaultCryptoConstants.idBytes,
              keyEpoch > 0,
              extra.count <= Int(UInt32.max) else {
            throw VaultSecurityError.invalidParameters
        }

        let roleData = Data(role.rawValue.utf8)
        var output = Data("pv-wrap-aad-v1".utf8)
        output.pvAppendUInt32BE(UInt32(roleData.count))
        output.append(roleData)
        output.pvAppendUInt32BE(UInt32(vaultId.count))
        output.append(vaultId)
        output.pvAppendUInt32BE(keyEpoch)
        output.pvAppendUInt32BE(UInt32(extra.count))
        output.append(extra)
        return output
    }
}

enum VaultKeyEnvelope {
    static let wrappedKeyByteCount =
        VaultCryptoConstants.nonceBytes +
        VaultCryptoConstants.keyBytes +
        VaultCryptoConstants.tagBytes

    static func wrapKey(
        _ key: Data,
        using wrappingKey: Data,
        aad: Data
    ) throws -> Data {
        guard key.count == VaultCryptoConstants.keyBytes,
              wrappingKey.count == VaultCryptoConstants.keyBytes else {
            throw VaultSecurityError.invalidKeyLength
        }

        let nonceBytes = try VaultRandom.bytes(VaultCryptoConstants.nonceBytes)
        do {
            let nonce = try AES.GCM.Nonce(data: nonceBytes)
            let sealed = try AES.GCM.seal(
                key,
                using: SymmetricKey(data: wrappingKey),
                nonce: nonce,
                authenticating: aad
            )
            var output = Data()
            output.reserveCapacity(wrappedKeyByteCount)
            output.append(nonceBytes)
            output.append(sealed.ciphertext)
            output.append(sealed.tag)
            return output
        } catch {
            throw VaultSecurityError.authenticationFailed
        }
    }

    static func unwrapKey(
        _ wrapped: Data,
        using wrappingKey: Data,
        aad: Data
    ) throws -> Data {
        guard wrappingKey.count == VaultCryptoConstants.keyBytes else {
            throw VaultSecurityError.invalidKeyLength
        }
        guard wrapped.count == wrappedKeyByteCount else {
            throw VaultSecurityError.invalidWrappedKey
        }

        let nonceBytes = Data(wrapped.prefix(VaultCryptoConstants.nonceBytes))
        let rest = wrapped.dropFirst(VaultCryptoConstants.nonceBytes)
        let ciphertext = Data(rest.prefix(VaultCryptoConstants.keyBytes))
        let tag = Data(rest.suffix(VaultCryptoConstants.tagBytes))

        do {
            let nonce = try AES.GCM.Nonce(data: nonceBytes)
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
            let key = try AES.GCM.open(
                box,
                using: SymmetricKey(data: wrappingKey),
                authenticating: aad
            )
            guard key.count == VaultCryptoConstants.keyBytes else {
                throw VaultSecurityError.invalidWrappedKey
            }
            return Data(key)
        } catch let error as VaultSecurityError {
            throw error
        } catch {
            throw VaultSecurityError.authenticationFailed
        }
    }
}
