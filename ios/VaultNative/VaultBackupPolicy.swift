import Foundation

enum VaultBackupPolicy {
    static let leadTimeMs: Int64 = 27 * 60 * 60 * 1000
    static let maximumClipboardBytes = 2 * 1024 * 1024

    static func isDue(status: SignatureStatusInfo, nowUtcMs: Int64) -> Bool {
        guard let expiry = status.expiresAtUtcMs else { return false }
        return expiry - nowUtcMs <= leadTimeMs
    }

    static func autoBackupDirectory(vaultRoot: URL) -> URL {
        vaultRoot
            .appendingPathComponent("backups", isDirectory: true)
            .appendingPathComponent("auto", isDirectory: true)
    }

    static func autoBackupURL(vaultRoot: URL, createdAtUtcMs: Int64) -> URL {
        autoBackupDirectory(vaultRoot: vaultRoot)
            .appendingPathComponent("vault-\(createdAtUtcMs).vaultbackup")
    }

    static func clipboardFallbackAvailable(byteCount: Int) -> Bool {
        byteCount > 0 && byteCount <= maximumClipboardBytes
    }
}
