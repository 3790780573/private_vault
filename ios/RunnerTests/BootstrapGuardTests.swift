import XCTest
import Foundation
@testable import Runner

private struct TestEraseError: Error {}

final class BootstrapGuardTests: XCTestCase {
    private func sample(
        wall: Int64,
        uptime: Int64,
        boot: String = "boot-A",
        reliable: Bool = true
    ) -> BootstrapClockSample {
        BootstrapClockSample(
            wallUtcMs: wall,
            uptimeMs: uptime,
            bootToken: boot,
            bootTokenReliable: reliable
        )
    }

    private func account() -> String {
        "test.wipe.\(UUID().uuidString)"
    }

    private func cleanup(_ account: String) {
        try? VaultKeychain.delete(account: account)
    }

    func testFirstColdStartIsRecoveryOnlyAndSecondColdStartWipes() throws {
        let account = account()
        defer { cleanup(account) }
        let t0 = sample(wall: 2_000_000, uptime: 10_000)
        var now = t0
        var eraseCount = 0
        let guardEngine = VaultBootstrapGuard(
            stateAccount: account,
            clock: { now },
            eraseHandler: { eraseCount += 1 }
        )

        XCTAssertEqual(try guardEngine.currentPhase(), .normal)
        try guardEngine.trigger(sample: t0)
        XCTAssertEqual(try guardEngine.currentPhase(), .pending)
        now = sample(wall: t0.wallUtcMs + 1_000, uptime: t0.uptimeMs + 1_000)
        XCTAssertEqual(try guardEngine.onForegroundTick(), .pending)
        XCTAssertEqual(eraseCount, 0)

        now = sample(wall: t0.wallUtcMs + 2_000, uptime: t0.uptimeMs + 2_000)
        XCTAssertEqual(try guardEngine.onColdStart(), .recoveryOpen)
        XCTAssertEqual(eraseCount, 0)

        now = sample(wall: t0.wallUtcMs + 3_000, uptime: t0.uptimeMs + 3_000)
        XCTAssertEqual(try guardEngine.onColdStart(), .wiped)
        XCTAssertEqual(eraseCount, 1)
        XCTAssertEqual(try guardEngine.onColdStart(), .wiped)
        XCTAssertEqual(eraseCount, 1)

        try guardEngine.beginNewVaultAfterWipe()
        XCTAssertEqual(try guardEngine.currentPhase(), .normal)
    }

    func testThreeHourWallLimitUsesTriggerTimeAndAppliesDuringRecovery() throws {
        let account = account()
        defer { cleanup(account) }
        let t0 = sample(wall: 3_000_000, uptime: 20_000)
        var now = t0
        var eraseCount = 0
        let guardEngine = VaultBootstrapGuard(
            stateAccount: account,
            clock: { now },
            eraseHandler: { eraseCount += 1 }
        )

        try guardEngine.trigger(sample: t0)
        now = sample(wall: t0.wallUtcMs + 1_000_000, uptime: t0.uptimeMs + 1_000_000)
        XCTAssertEqual(try guardEngine.onColdStart(), .recoveryOpen)

        now = sample(wall: t0.wallUtcMs + 10_799_999, uptime: t0.uptimeMs + 10_799_999)
        XCTAssertEqual(try guardEngine.onForegroundTick(), .recoveryOpen)
        now = sample(wall: t0.wallUtcMs + 10_800_000, uptime: t0.uptimeMs + 10_800_000)
        XCTAssertEqual(try guardEngine.onForegroundTick(), .wiped)
        XCTAssertEqual(eraseCount, 1)
    }

    func testPendingWindowExpiresBeforeFirstColdStart() throws {
        let account = account()
        defer { cleanup(account) }
        let t0 = sample(wall: 3_500_000, uptime: 30_000)
        var now = t0
        var eraseCount = 0
        let guardEngine = VaultBootstrapGuard(
            stateAccount: account,
            clock: { now },
            eraseHandler: { eraseCount += 1 }
        )
        try guardEngine.trigger(sample: t0)
        now = sample(wall: t0.wallUtcMs + 10_800_001, uptime: t0.uptimeMs + 10_800_001)
        XCTAssertEqual(try guardEngine.onForegroundTick(), .wiped)
        XCTAssertEqual(eraseCount, 1)
    }

    func testClockRollbackRebootAndUnreliableBootTokenFailClosed() throws {
        let t0 = sample(wall: 4_000_000, uptime: 40_000)

        let rollbackAccount = account()
        defer { cleanup(rollbackAccount) }
        var rollbackNow = t0
        var rollbackEraseCount = 0
        let rollbackGuard = VaultBootstrapGuard(
            stateAccount: rollbackAccount,
            clock: { rollbackNow },
            eraseHandler: { rollbackEraseCount += 1 }
        )
        try rollbackGuard.trigger(sample: t0)
        rollbackNow = sample(wall: t0.wallUtcMs - 10_000, uptime: t0.uptimeMs + 1_000)
        XCTAssertEqual(try rollbackGuard.onForegroundTick(), .wiped)
        XCTAssertEqual(rollbackEraseCount, 1)

        let rebootAccount = account()
        defer { cleanup(rebootAccount) }
        var rebootNow = t0
        var rebootEraseCount = 0
        let rebootGuard = VaultBootstrapGuard(
            stateAccount: rebootAccount,
            clock: { rebootNow },
            eraseHandler: { rebootEraseCount += 1 }
        )
        try rebootGuard.trigger(sample: t0)
        rebootNow = sample(wall: t0.wallUtcMs + 1_000, uptime: 500, boot: "boot-B")
        XCTAssertEqual(try rebootGuard.onColdStart(), .wiped)
        XCTAssertEqual(rebootEraseCount, 1)

        let untrustedAccount = account()
        defer { cleanup(untrustedAccount) }
        var untrustedNow = t0
        var untrustedEraseCount = 0
        let untrustedGuard = VaultBootstrapGuard(
            stateAccount: untrustedAccount,
            clock: { untrustedNow },
            eraseHandler: { untrustedEraseCount += 1 }
        )
        try untrustedGuard.trigger(sample: t0)
        untrustedNow = sample(
            wall: t0.wallUtcMs + 1_000,
            uptime: t0.uptimeMs + 1_000,
            reliable: false
        )
        XCTAssertEqual(try untrustedGuard.onForegroundTick(), .wiped)
        XCTAssertEqual(untrustedEraseCount, 1)
    }

    func testRecoveryCommitClearsPendingAndInvalidTransitionIsRejected() throws {
        let account = account()
        defer { cleanup(account) }
        let t0 = sample(wall: 5_000_000, uptime: 50_000)
        var now = t0
        var eraseCount = 0
        let guardEngine = VaultBootstrapGuard(
            stateAccount: account,
            clock: { now },
            eraseHandler: { eraseCount += 1 }
        )
        XCTAssertThrowsError(try guardEngine.completeRecoveryCommit()) { error in
            XCTAssertEqual(error as? BootstrapGuardError, .invalidTransition)
        }
        try guardEngine.trigger(sample: t0)
        now = sample(wall: t0.wallUtcMs + 1_000, uptime: t0.uptimeMs + 1_000)
        XCTAssertEqual(try guardEngine.onColdStart(), .recoveryOpen)
        try guardEngine.completeRecoveryCommit()
        XCTAssertEqual(try guardEngine.currentPhase(), .normal)
        now = sample(wall: t0.wallUtcMs + 2_000, uptime: t0.uptimeMs + 2_000)
        XCTAssertEqual(try guardEngine.onColdStart(), .normal)
        XCTAssertEqual(eraseCount, 0)
    }

    func testFailedEraseStaysWipingAndResumesOnNextLaunch() throws {
        let account = account()
        defer { cleanup(account) }
        let t0 = sample(wall: 6_000_000, uptime: 60_000)
        var now = sample(wall: t0.wallUtcMs + 1_000, uptime: t0.uptimeMs + 1_000)
        var eraseCount = 0
        var shouldFail = true
        let first = VaultBootstrapGuard(
            stateAccount: account,
            clock: { now },
            eraseHandler: {
                eraseCount += 1
                if shouldFail { throw TestEraseError() }
            }
        )
        try first.trigger(sample: t0)
        XCTAssertEqual(try first.onColdStart(), .recoveryOpen)
        XCTAssertThrowsError(try first.onColdStart())
        XCTAssertEqual(try first.currentPhase(), .wiping)

        shouldFail = false
        let relaunched = VaultBootstrapGuard(
            stateAccount: account,
            clock: { now },
            eraseHandler: {
                eraseCount += 1
                if shouldFail { throw TestEraseError() }
            }
        )
        XCTAssertEqual(try relaunched.onColdStart(), .wiped)
        XCTAssertEqual(eraseCount, 2)
    }

    func testCorruptPersistedStateFailsClosed() throws {
        let account = account()
        defer { cleanup(account) }
        try VaultKeychain.set(Data("not-a-valid-state".utf8), account: account)
        let t0 = sample(wall: 7_000_000, uptime: 70_000)
        var eraseCount = 0
        let guardEngine = VaultBootstrapGuard(
            stateAccount: account,
            clock: { t0 },
            eraseHandler: { eraseCount += 1 }
        )
        XCTAssertEqual(try guardEngine.currentPhase(), .wiping)
        XCTAssertEqual(try guardEngine.onColdStart(), .wiped)
        XCTAssertEqual(eraseCount, 1)
    }
}
