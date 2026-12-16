import XCTest
import Foundation
@testable import Runner

final class KeyVaultServiceTests: XCTestCase {
    private var directory: URL!
    private let nowSample = VaultClockSample(
        wallUtcMs: 1_800_000_000_000,
        uptimeMs: 50_000,
        bootToken: "test-boot-A"
    )

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("pv-key-tests-\(UUID().uuidString)", isDirectory: true)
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
        master: String = "Master-Pass-2026",
        unlockSecret: String = "123456",
        method: VaultUnlockMethod = .pin6,
        trashPIN: String = "654321"
    ) throws -> (info: VaultKeyPlanInfo, material: VaultKeyMaterial, bootstrap: VaultBootstrap) {
        let info = try service.beginCreate(VaultCreateRequest(
            masterPassword: master,
            unlockSecret: unlockSecret,
            unlockMethod: method,
            trashPIN: trashPIN,
            createdAtUtcMs: nowSample.wallUtcMs
        ))
        let material = try service.confirmRecoveryKey(
            planId: info.planId,
            entered: info.recoveryKeyDisplay
        )
        let bootstrap = try service.commitPlan(planId: info.planId)
        return (info, material, bootstrap)
    }

    private func expectInvalidCredential(
        _ expression: @autoclosure () throws -> Any,
        remaining: Int64,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try expression(), file: file, line: line) { error in
            guard let vaultError = error as? KeyVaultError,
                  case .invalidCredential(let actual) = vaultError else {
                XCTFail("Expected invalidCredential, got \(error)", file: file, line: line)
                return
            }
            XCTAssertEqual(actual, remaining, file: file, line: line)
        }
    }

    func testCreateRequiresRecoveryConfirmationAndPersistsOnlyWrappedData() throws {
        let service = try makeService()
        let info = try service.beginCreate(VaultCreateRequest(
            masterPassword: "Master-Pass-2026",
            unlockSecret: "123456",
            unlockMethod: .pin6,
            trashPIN: "654321",
            createdAtUtcMs: nowSample.wallUtcMs
        ))

        XCTAssertThrowsError(try service.commitPlan(planId: info.planId)) { error in
            XCTAssertEqual(error as? KeyVaultError, .planNotConfirmed)
        }
        XCTAssertThrowsError(try service.confirmRecoveryKey(
            planId: info.planId,
            entered: "0000-0000-0000-0000"
        )) { error in
            XCTAssertEqual(error as? KeyVaultError, .recoveryKeyConfirmationMismatch)
        }
        XCTAssertThrowsError(try service.commitPlan(planId: info.planId)) { error in
            XCTAssertEqual(error as? KeyVaultError, .planNotConfirmed)
        }
        XCTAssertFalse(service.vaultExists)

        let formattedLower = info.recoveryKeyDisplay.lowercased().replacingOccurrences(of: "-", with: " ")
        let material = try service.confirmRecoveryKey(planId: info.planId, entered: formattedLower)
        let bootstrap = try service.commitPlan(planId: info.planId)
        XCTAssertTrue(service.vaultExists)
        XCTAssertEqual(bootstrap.schemaVersion, 1)
        XCTAssertEqual(bootstrap.keyEpoch, 1)
        XCTAssertEqual(bootstrap.revision, 1)
        XCTAssertEqual(material.dek.count, 32)
        XCTAssertEqual(material.libraryIndexKey.count, 32)
        XCTAssertEqual(material.trashIndexKey?.count, 32)
        XCTAssertNotEqual(material.dek, material.libraryIndexKey)
        XCTAssertNotEqual(material.libraryIndexKey, material.trashIndexKey!)

        let raw = try Data(contentsOf: directory.appendingPathComponent("bootstrap.json"))
        let rawText = String(decoding: raw, as: UTF8.self)
        XCTAssertFalse(rawText.contains("Master-Pass-2026"))
        XCTAssertFalse(rawText.contains("123456"))
        XCTAssertFalse(rawText.contains("654321"))
        XCTAssertFalse(rawText.contains(info.recoveryKeyDisplay.replacingOccurrences(of: "-", with: "")))

        let byPIN = try service.unlockWithUnlockSecret(secret: "123456", at: nowSample)
        XCTAssertEqual(byPIN.dek, material.dek)
        XCTAssertEqual(byPIN.libraryIndexKey, material.libraryIndexKey)
        XCTAssertNil(byPIN.trashIndexKey)

        let byMaster = try service.unlockWithMasterPassword(
            password: "Master-Pass-2026",
            at: nowSample
        )
        XCTAssertEqual(byMaster.dek, material.dek)
        XCTAssertEqual(byMaster.libraryIndexKey, material.libraryIndexKey)
        XCTAssertEqual(byMaster.trashIndexKey, material.trashIndexKey)

        let byRecovery = try service.unlockWithRecoveryKey(
            recoveryKey: info.recoveryKeyDisplay,
            at: nowSample
        )
        XCTAssertEqual(byRecovery.dek, material.dek)
        XCTAssertEqual(byRecovery.trashIndexKey, material.trashIndexKey)

        let trashKey = try service.unlockTrash(pin: "654321", at: nowSample)
        XCTAssertEqual(trashKey, material.trashIndexKey!)

        expectInvalidCredential(
            try service.unlockWithUnlockSecret(secret: "000000", at: nowSample),
            remaining: 0
        )
        XCTAssertNoThrow(try service.unlockWithUnlockSecret(secret: "123456", at: nowSample))
    }

    func testUnlockAttemptsUsePersistentLimiter() throws {
        let service = try makeService()
        _ = try createVault(service: service)
        for _ in 1...4 {
            expectInvalidCredential(
                try service.unlockWithUnlockSecret(secret: "000000", at: nowSample),
                remaining: 0
            )
        }
        expectInvalidCredential(
            try service.unlockWithUnlockSecret(secret: "000000", at: nowSample),
            remaining: 30_000
        )

        XCTAssertThrowsError(try service.unlockWithUnlockSecret(secret: "123456", at: nowSample)) { error in
            if let limiterError = error as? VaultAttemptLimiterError,
               case .locked(let remaining) = limiterError {
                XCTAssertEqual(remaining, 30_000)
            } else {
                XCTFail("Expected locked error, got \(error)")
            }
        }

        let afterWait = VaultClockSample(
            wallUtcMs: nowSample.wallUtcMs + 30_000,
            uptimeMs: nowSample.uptimeMs + 30_000,
            bootToken: nowSample.bootToken
        )
        XCTAssertNoThrow(try service.unlockWithUnlockSecret(secret: "123456", at: afterWait))
    }

    func testFullRotationReplacesEveryKeyAndCredential() throws {
        let service = try makeService()
        let created = try createVault(service: service)
        let old = created.material
        let oldBootstrap = created.bootstrap
        let oldRecovery = created.info.recoveryKeyDisplay

        let plan = try service.beginFullRotation(
            currentMasterPassword: "Master-Pass-2026",
            newMasterPassword: "New-Master-Pass-2027",
            newUnlockSecret: "111111",
            newUnlockMethod: .pin6,
            newTrashPIN: "222222",
            at: nowSample
        )
        XCTAssertThrowsError(try service.commitPlan(planId: plan.planId)) { error in
            XCTAssertEqual(error as? KeyVaultError, .planNotConfirmed)
        }
        XCTAssertNotEqual(plan.recoveryKeyDisplay, oldRecovery)

        let newMaterial = try service.confirmRecoveryKey(
            planId: plan.planId,
            entered: plan.recoveryKeyDisplay
        )
        let newBootstrap = try service.commitPlan(planId: plan.planId)
        XCTAssertEqual(newBootstrap.vaultId, oldBootstrap.vaultId)
        XCTAssertEqual(newBootstrap.keyEpoch, oldBootstrap.keyEpoch + 1)
        XCTAssertEqual(newBootstrap.revision, oldBootstrap.revision + 1)
        XCTAssertNotEqual(newMaterial.dek, old.dek)
        XCTAssertNotEqual(newMaterial.libraryIndexKey, old.libraryIndexKey)
        XCTAssertNotEqual(newMaterial.trashIndexKey, old.trashIndexKey)

        expectInvalidCredential(
            try service.unlockWithUnlockSecret(secret: "123456", at: nowSample),
            remaining: 0
        )
        expectInvalidCredential(
            try service.unlockWithMasterPassword(password: "Master-Pass-2026", at: nowSample),
            remaining: 0
        )
        expectInvalidCredential(
            try service.unlockTrash(pin: "654321", at: nowSample),
            remaining: 0
        )
        expectInvalidCredential(
            try service.unlockWithRecoveryKey(recoveryKey: oldRecovery, at: nowSample),
            remaining: 0
        )

        XCTAssertEqual(
            try service.unlockWithUnlockSecret(secret: "111111", at: nowSample).dek,
            newMaterial.dek
        )
        XCTAssertEqual(
            try service.unlockWithMasterPassword(password: "New-Master-Pass-2027", at: nowSample).dek,
            newMaterial.dek
        )
        XCTAssertEqual(try service.unlockTrash(pin: "222222", at: nowSample), newMaterial.trashIndexKey!)
        XCTAssertEqual(
            try service.unlockWithRecoveryKey(recoveryKey: plan.recoveryKeyDisplay, at: nowSample).dek,
            newMaterial.dek
        )
    }

    func testRecoveryKeyAuthorizesRotationAndPatternUnlockWorks() throws {
        let service = try makeService()
        let created = try createVault(
            service: service,
            unlockSecret: "0-4-8-2",
            method: .pattern
        )
        XCTAssertNoThrow(try service.unlockWithUnlockSecret(secret: "0-4-8-2", at: nowSample))
        expectInvalidCredential(
            try service.unlockWithUnlockSecret(secret: "0-4-8", at: nowSample),
            remaining: 0
        )
        expectInvalidCredential(
            try service.beginFullRotationUsingRecoveryKey(
                currentRecoveryKey: "0000-0000-0000-0000",
                newMasterPassword: "Recovered-Master-2027",
                newUnlockSecret: "0-8-6-2",
                newUnlockMethod: .pattern,
                newTrashPIN: "333333",
                at: nowSample
            ),
            remaining: 0
        )
        let plan = try service.beginFullRotationUsingRecoveryKey(
            currentRecoveryKey: created.info.recoveryKeyDisplay,
            newMasterPassword: "Recovered-Master-2027",
            newUnlockSecret: "0-8-6-2",
            newUnlockMethod: .pattern,
            newTrashPIN: "333333",
            at: nowSample
        )
        _ = try service.confirmRecoveryKey(planId: plan.planId, entered: plan.recoveryKeyDisplay)
        let rotated = try service.commitPlan(planId: plan.planId)
        XCTAssertEqual(rotated.keyEpoch, 2)
        XCTAssertEqual(
            try service.unlockWithMasterPassword(password: "Recovered-Master-2027", at: nowSample).keyEpoch,
            2
        )
        XCTAssertNoThrow(try service.unlockWithUnlockSecret(secret: "0-8-6-2", at: nowSample))
    }
}
