import XCTest
import CryptoKit
import Foundation
@testable import Runner

final class BackupEngineTests: XCTestCase {
    private var directory: URL!
    private let sample = VaultClockSample(
        wallUtcMs: 1_900_000_000_000,
        uptimeMs: 70_000,
        bootToken: "backup-test-boot"
    )

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("pv-backup-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeService() throws -> KeyVaultService {
        let store = VaultBootstrapStore(
            fileURL: directory.appendingPathComponent("bootstrap.json")
        )
        return try KeyVaultService(store: store, iterations: 100_000)
    }

    private func createVault(
        service: KeyVaultService,
        master: String = "Backup-Master-2026",
        unlock: String = "246810",
        trash: String = "135790"
    ) throws -> (recoveryDisplay: String, recoveryKey: VaultRecoveryKey) {
        let info = try service.beginCreate(VaultCreateRequest(
            masterPassword: master,
            unlockSecret: unlock,
            unlockMethod: .pin6,
            trashPIN: trash,
            createdAtUtcMs: sample.wallUtcMs
        ))
        _ = try service.confirmRecoveryKey(planId: info.planId, entered: info.recoveryKeyDisplay)
        _ = try service.commitPlan(planId: info.planId)
        return (info.recoveryKeyDisplay, try XCTUnwrap(VaultRecoveryKeyCodec.parse(info.recoveryKeyDisplay)))
    }

    private func makePayloadFiles() throws -> [VaultBackupFileInput] {
        var mainBytes = [UInt8]()
        for index in 0..<2_500 {
            mainBytes.append(UInt8((index * 31 + 7) % 251))
        }
        let mainURL = directory.appendingPathComponent("payload-main.bin")
        let emptyURL = directory.appendingPathComponent("payload-empty.bin")
        let tailURL = directory.appendingPathComponent("payload-tail.bin")
        try Data(mainBytes).write(to: mainURL)
        try Data().write(to: emptyURL)
        try Data("tail-payload-数据".utf8).write(to: tailURL)
        return [
            VaultBackupFileInput(id: "photo-a", sourceURL: mainURL),
            VaultBackupFileInput(id: "empty-b", sourceURL: emptyURL),
            VaultBackupFileInput(id: "file-c", sourceURL: tailURL)
        ]
    }

    func testBackupRequiresBothCredentialsAndRestoresPayloadByteForByte() throws {
        let service = try makeService()
        let credentials = try createVault(service: service)
        let config = try service.backupExportConfig()
        let backupKey = try service.backupOperatorKeyForDevice()
        let inputs = try makePayloadFiles()
        let metadata = Data("{\"marker\":\"PV-PLAINTEXT-METADATA-MARKER\",\"folders\":[\"照片\"]}".utf8)
        let backupURL = directory.appendingPathComponent("first.vaultbackup")

        let summary = try VaultBackupEngine.createBackup(
            config: config,
            backupKey: backupKey,
            metadataJSON: metadata,
            files: inputs,
            createdAtUtcMs: 1_900_000_000_123,
            outputURL: backupURL,
            chunkSize: 1024
        )
        XCTAssertEqual(summary.fileCount, 3)
        var expectedTotal: UInt64 = 0
        for input in inputs {
            expectedTotal += UInt64(try Data(contentsOf: input.sourceURL).count)
        }
        XCTAssertEqual(summary.totalDataBytes, expectedTotal)
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupURL.path))

        let encryptedBytes = try Data(contentsOf: backupURL)
        XCTAssertNil(encryptedBytes.range(of: Data("PV-PLAINTEXT-METADATA-MARKER".utf8)))

        let opened = try VaultBackupEngine.openBackup(
            backupURL: backupURL,
            masterPassword: "Backup-Master-2026",
            recoveryKey: credentials.recoveryDisplay
        )
        defer { try? FileManager.default.removeItem(at: opened.stagingDirectory) }

        XCTAssertEqual(opened.backupId, summary.backupId)
        XCTAssertEqual(opened.vaultId, config.vaultId)
        XCTAssertEqual(opened.keyEpoch, config.keyEpoch)
        XCTAssertEqual(opened.createdAtUtcMs, 1_900_000_000_123)
        XCTAssertEqual(opened.metadataJSON, metadata)
        XCTAssertEqual(opened.files.map { $0.id }, ["photo-a", "empty-b", "file-c"])
        for index in 0..<inputs.count {
            let original = try Data(contentsOf: inputs[index].sourceURL)
            let restored = opened.files[index]
            XCTAssertEqual(try Data(contentsOf: restored.url), original)
            XCTAssertEqual(restored.length, UInt64(original.count))
            XCTAssertEqual(restored.sha256, Data(SHA256.hash(data: original)))
        }

        let wrongRecovery = try VaultRecoveryKeyCodec.generate().display
        XCTAssertThrowsError(try VaultBackupEngine.openBackup(
            backupURL: backupURL,
            masterPassword: "Wrong-Master-2026",
            recoveryKey: credentials.recoveryDisplay
        )) { error in
            XCTAssertEqual(error as? VaultBackupError, .invalidCredentials)
        }
        XCTAssertThrowsError(try VaultBackupEngine.openBackup(
            backupURL: backupURL,
            masterPassword: "Backup-Master-2026",
            recoveryKey: wrongRecovery
        )) { error in
            XCTAssertEqual(error as? VaultBackupError, .invalidCredentials)
        }
        XCTAssertThrowsError(try VaultBackupEngine.openBackup(
            backupURL: backupURL,
            masterPassword: "Backup-Master-2026",
            recoveryKey: ""
        )) { error in
            XCTAssertEqual(error as? VaultBackupError, .invalidCredentials)
        }
    }

    func testTamperedBackupIsRejectedAndStagingIsRemoved() throws {
        let service = try makeService()
        let credentials = try createVault(service: service)
        let config = try service.backupExportConfig()
        let backupKey = try service.backupOperatorKeyForDevice()
        let inputs = try makePayloadFiles()
        let backupURL = directory.appendingPathComponent("original.vaultbackup")
        _ = try VaultBackupEngine.createBackup(
            config: config,
            backupKey: backupKey,
            metadataJSON: Data("{}".utf8),
            files: inputs,
            createdAtUtcMs: 1_900_000_000_000,
            outputURL: backupURL,
            chunkSize: 1024
        )

        var tampered = try Data(contentsOf: backupURL)
        let index = tampered.count - 20
        tampered[index] = tampered[index] ^ 0x01
        let tamperedURL = directory.appendingPathComponent("tampered.vaultbackup")
        try tampered.write(to: tamperedURL)

        let temporary = FileManager.default.temporaryDirectory
        let restoreDirectoriesBefore = Set(
            try FileManager.default.contentsOfDirectory(at: temporary, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("pv-restore-") }
                .map { $0.lastPathComponent }
        )
        XCTAssertThrowsError(try VaultBackupEngine.openBackup(
            backupURL: tamperedURL,
            masterPassword: "Backup-Master-2026",
            recoveryKey: credentials.recoveryDisplay
        )) { error in
            XCTAssertEqual(error as? VaultBackupError, .integrityFailure)
        }

        let restoreDirectoriesAfter = Set(
            try FileManager.default.contentsOfDirectory(at: temporary, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("pv-restore-") }
                .map { $0.lastPathComponent }
        )
        XCTAssertEqual(restoreDirectoriesAfter, restoreDirectoriesBefore)
    }

    func testOldBackupStaysIndependentAndNewBackupUsesNewCredentialsAfterRotation() throws {
        let service = try makeService()
        let oldCredentials = try createVault(service: service)
        let oldConfig = try service.backupExportConfig()
        let oldBackupKey = try service.backupOperatorKeyForDevice()
        let inputs = try makePayloadFiles()
        let oldBackupURL = directory.appendingPathComponent("old.vaultbackup")
        _ = try VaultBackupEngine.createBackup(
            config: oldConfig,
            backupKey: oldBackupKey,
            metadataJSON: Data("{\"epoch\":\"old\"}".utf8),
            files: inputs,
            createdAtUtcMs: 1_900_000_000_000,
            outputURL: oldBackupURL,
            chunkSize: 1024
        )

        let plan = try service.beginFullRotation(
            currentMasterPassword: "Backup-Master-2026",
            newMasterPassword: "Rotated-Master-2027",
            newUnlockSecret: "112233",
            newUnlockMethod: .pin6,
            newTrashPIN: "445566",
            at: sample
        )
        _ = try service.confirmRecoveryKey(planId: plan.planId, entered: plan.recoveryKeyDisplay)
        let evidence = try service.commitPlan(planId: plan.planId)
        XCTAssertEqual(evidence.keyEpoch, oldConfig.keyEpoch + 1)

        let openedOld = try VaultBackupEngine.openBackup(
            backupURL: oldBackupURL,
            masterPassword: "Backup-Master-2026",
            recoveryKey: oldCredentials.recoveryDisplay
        )
        XCTAssertEqual(openedOld.metadataJSON, Data("{\"epoch\":\"old\"}".utf8))
        try? FileManager.default.removeItem(at: openedOld.stagingDirectory)

        XCTAssertThrowsError(try VaultBackupEngine.openBackup(
            backupURL: oldBackupURL,
            masterPassword: "Rotated-Master-2027",
            recoveryKey: plan.recoveryKeyDisplay
        )) { error in
            XCTAssertEqual(error as? VaultBackupError, .invalidCredentials)
        }

        let newConfig = try service.backupExportConfig()
        let newBackupKey = try service.backupOperatorKeyForDevice()
        XCTAssertNotEqual(newBackupKey, oldBackupKey)
        XCTAssertEqual(newConfig.keyEpoch, evidence.keyEpoch)
        let newBackupURL = directory.appendingPathComponent("new.vaultbackup")
        _ = try VaultBackupEngine.createBackup(
            config: newConfig,
            backupKey: newBackupKey,
            metadataJSON: Data("{\"epoch\":\"new\"}".utf8),
            files: inputs,
            createdAtUtcMs: 1_900_000_100_000,
            outputURL: newBackupURL,
            chunkSize: 1024
        )

        let openedNew = try VaultBackupEngine.openBackup(
            backupURL: newBackupURL,
            masterPassword: "Rotated-Master-2027",
            recoveryKey: plan.recoveryKeyDisplay
        )
        defer { try? FileManager.default.removeItem(at: openedNew.stagingDirectory) }
        XCTAssertEqual(openedNew.keyEpoch, evidence.keyEpoch)
        XCTAssertEqual(openedNew.metadataJSON, Data("{\"epoch\":\"new\"}".utf8))
        XCTAssertEqual(try Data(contentsOf: openedNew.files[0].url), try Data(contentsOf: inputs[0].sourceURL))

        XCTAssertThrowsError(try VaultBackupEngine.openBackup(
            backupURL: newBackupURL,
            masterPassword: "Backup-Master-2026",
            recoveryKey: oldCredentials.recoveryDisplay
        )) { error in
            XCTAssertEqual(error as? VaultBackupError, .invalidCredentials)
        }
    }
}
