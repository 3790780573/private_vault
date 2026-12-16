import XCTest
import CryptoKit
@testable import Runner

final class CryptoFoundationTests: XCTestCase {
    func testPBKDF2SHA256KnownVectors() throws {
        let first = try VaultKDF.pbkdf2SHA256(
            secret: Data("password".utf8),
            salt: Data("salt".utf8),
            iterations: 1,
            outputLength: 32
        )
        XCTAssertEqual(first.hexString, "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b")

        let second = try VaultKDF.pbkdf2SHA256(
            secret: Data("password".utf8),
            salt: Data("salt".utf8),
            iterations: 2,
            outputLength: 32
        )
        XCTAssertEqual(second.hexString, "ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43")
    }

    func testKDFParametersRejectWeakConfiguration() {
        XCTAssertThrowsError(try VaultKDFParameters(iterations: 99_999, salt: Data(repeating: 1, count: 16)))
        XCTAssertThrowsError(try VaultKDFParameters(iterations: 600_000, salt: Data(repeating: 1, count: 8)))
        XCTAssertThrowsError(try VaultKDF.pbkdf2SHA256(
            secret: Data("password".utf8),
            salt: Data("salt".utf8),
            iterations: 0,
            outputLength: 32
        ))
    }

    func testKeyWrapRoundTripAndTamperRejection() throws {
        let key = Data(repeating: 0x11, count: 32)
        let wrappingKey = Data(repeating: 0x22, count: 32)
        let wrongKey = Data(repeating: 0x23, count: 32)
        let vaultId = Data(repeating: 0x33, count: 16)
        let fileId = Data(repeating: 0x44, count: 16)
        let aad = try VaultAAD.wrap(role: .dekToFileKey, vaultId: vaultId, keyEpoch: 1, extra: fileId)

        let wrapped = try VaultKeyEnvelope.wrapKey(key, using: wrappingKey, aad: aad)
        XCTAssertEqual(wrapped.count, VaultKeyEnvelope.wrappedKeyByteCount)
        XCTAssertEqual(try VaultKeyEnvelope.unwrapKey(wrapped, using: wrappingKey, aad: aad), key)

        var tampered = wrapped
        let last = tampered.count - 1
        tampered[last] = tampered[last] ^ 0x01
        XCTAssertThrowsError(try VaultKeyEnvelope.unwrapKey(tampered, using: wrappingKey, aad: aad)) { error in
            XCTAssertEqual(error as? VaultSecurityError, .authenticationFailed)
        }
        XCTAssertThrowsError(try VaultKeyEnvelope.unwrapKey(wrapped, using: wrongKey, aad: aad)) { error in
            XCTAssertEqual(error as? VaultSecurityError, .authenticationFailed)
        }
    }

    func testChunkedFileRoundTripAndTamperRejection() throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory
            .appendingPathComponent("pv-crypto-tests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }

        var bytes = [UInt8]()
        for index in 0..<100 {
            bytes.append(UInt8((index * 37 + 11) % 251))
        }
        let plainData = Data(bytes)
        let plainURL = directory.appendingPathComponent("plain.bin")
        let encryptedURL = directory.appendingPathComponent("staged.pvblob")
        let decryptedURL = directory.appendingPathComponent("decrypted.bin")
        try plainData.write(to: plainURL)

        let dek = Data((0..<32).map { UInt8($0) })
        let vaultId = Data((0..<16).map { UInt8($0 + 1) })
        let fileId = Data((0..<16).map { UInt8($0 + 40) })
        let expectedHash = Data(SHA256.hash(data: plainData))

        let encrypted = try VaultFileCrypto.encryptFile(
            plaintextURL: plainURL,
            outputURL: encryptedURL,
            dek: dek,
            vaultId: vaultId,
            fileId: fileId,
            keyEpoch: 1,
            chunkSize: 17
        )
        XCTAssertEqual(encrypted.chunkCount, 6)
        XCTAssertEqual(encrypted.plaintextLength, 100)
        XCTAssertEqual(encrypted.plaintextSHA256, expectedHash)

        let decrypted = try VaultFileCrypto.decryptFile(
            encryptedURL: encryptedURL,
            outputURL: decryptedURL,
            dek: dek,
            vaultId: vaultId,
            expectedFileId: fileId,
            expectedKeyEpoch: 1,
            expectedPlaintextSHA256: expectedHash
        )
        XCTAssertEqual(decrypted.plaintextSHA256, expectedHash)
        XCTAssertEqual(try Data(contentsOf: decryptedURL), plainData)

        var tampered = try Data(contentsOf: encryptedURL)
        let tamperIndex = tampered.count - 20
        tampered[tamperIndex] = tampered[tamperIndex] ^ 0x01
        let tamperedURL = directory.appendingPathComponent("tampered.pvblob")
        let tamperedOutput = directory.appendingPathComponent("tampered-output.bin")
        try tampered.write(to: tamperedURL)
        XCTAssertThrowsError(try VaultFileCrypto.decryptFile(
            encryptedURL: tamperedURL,
            outputURL: tamperedOutput,
            dek: dek,
            vaultId: vaultId,
            expectedFileId: fileId,
            expectedKeyEpoch: 1,
            expectedPlaintextSHA256: expectedHash
        )) { error in
            XCTAssertEqual(error as? VaultSecurityError, .authenticationFailed)
        }
        XCTAssertFalse(fm.fileExists(atPath: tamperedOutput.path))

        let wrongHashOutput = directory.appendingPathComponent("wrong-hash-output.bin")
        var wrongHash = expectedHash
        wrongHash[0] = wrongHash[0] ^ 0xFF
        XCTAssertThrowsError(try VaultFileCrypto.decryptFile(
            encryptedURL: encryptedURL,
            outputURL: wrongHashOutput,
            dek: dek,
            vaultId: vaultId,
            expectedFileId: fileId,
            expectedKeyEpoch: 1,
            expectedPlaintextSHA256: wrongHash
        )) { error in
            XCTAssertEqual(error as? VaultSecurityError, .digestMismatch)
        }
        XCTAssertFalse(fm.fileExists(atPath: wrongHashOutput.path))
    }

    func testAttemptLimiterPersistsAndIncreasesDelay() throws {
        let limiter = VaultAttemptLimiter()
        let scope = AttemptScope.unlock
        let generation = "test-\(UUID().uuidString)"
        let baseWall: Int64 = 1_800_000_000_000
        let baseUptime: Int64 = 50_000
        let boot = "test-boot-A"

        func sample(_ wall: Int64, _ uptime: Int64) -> VaultClockSample {
            VaultClockSample(wallUtcMs: wall, uptimeMs: uptime, bootToken: boot)
        }

        try? limiter.registerSuccess(scope: scope, generation: generation)
        defer { try? limiter.registerSuccess(scope: scope, generation: generation) }

        let start = sample(baseWall, baseUptime)
        for expected in 1...4 {
            let outcome = try limiter.registerFailure(scope: scope, generation: generation, at: start)
            XCTAssertEqual(outcome.failureCount, expected)
            XCTAssertEqual(outcome.lockRemainingMs, 0)
        }

        let fifth = try limiter.registerFailure(scope: scope, generation: generation, at: start)
        XCTAssertEqual(fifth.failureCount, 5)
        XCTAssertEqual(fifth.lockRemainingMs, 30_000)

        XCTAssertThrowsError(try limiter.checkAllowed(scope: scope, generation: generation, at: start)) { error in
            if let limiterError = error as? VaultAttemptLimiterError,
               case let .locked(remaining) = limiterError {
                XCTAssertEqual(remaining, 30_000)
            } else {
                XCTFail("Expected locked error")
            }
        }

        let almost = sample(baseWall + 29_999, baseUptime + 29_999)
        XCTAssertThrowsError(try limiter.checkAllowed(scope: scope, generation: generation, at: almost))

        let expired = sample(baseWall + 30_000, baseUptime + 30_000)
        XCTAssertNoThrow(try limiter.checkAllowed(scope: scope, generation: generation, at: expired))

        let sixth = try limiter.registerFailure(scope: scope, generation: generation, at: expired)
        XCTAssertEqual(sixth.failureCount, 6)
        XCTAssertEqual(sixth.lockRemainingMs, 60_000)

        let relaunched = VaultAttemptLimiter()
        let rollback = sample(expired.wallUtcMs - 900_000, expired.uptimeMs + 1_000)
        let rolledBackStatus = try relaunched.status(scope: scope, generation: generation, at: rollback)
        XCTAssertEqual(rolledBackStatus.failureCount, 6)
        XCTAssertEqual(rolledBackStatus.lockRemainingMs, 60_000)

        let later = sample(expired.wallUtcMs + 59_000, expired.uptimeMs + 59_000)
        XCTAssertEqual(
            try relaunched.status(scope: scope, generation: generation, at: later).lockRemainingMs,
            1_000
        )

        let newBoot = VaultClockSample(
            wallUtcMs: expired.wallUtcMs + 59_000,
            uptimeMs: 10,
            bootToken: "test-boot-B"
        )
        XCTAssertEqual(
            try relaunched.status(scope: scope, generation: generation, at: newBoot).lockRemainingMs,
            60_000
        )
    }
}

private extension Data {
    var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}
