import Foundation

final class VaultSessionStore {
    static let shared = VaultSessionStore()
    private let lock = NSLock()
    private var material: VaultKeyMaterial?
    private var trashKey: Data?

    private init() {}

    func accept(_ material: VaultKeyMaterial) {
        lock.lock()
        self.material = material
        trashKey = material.trashIndexKey
        lock.unlock()
    }

    func clear() {
        lock.lock()
        material = nil
        trashKey = nil
        lock.unlock()
    }

    func currentMaterial() -> VaultKeyMaterial? {
        lock.lock()
        defer { lock.unlock() }
        guard let material = material else { return nil }
        return VaultKeyMaterial(
            vaultId: material.vaultId,
            keyEpoch: material.keyEpoch,
            dek: material.dek,
            libraryIndexKey: material.libraryIndexKey,
            trashIndexKey: trashKey ?? material.trashIndexKey
        )
    }

    func setTrashKey(_ key: Data) {
        lock.lock()
        trashKey = key
        lock.unlock()
    }

    func currentTrashKey() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return trashKey ?? material?.trashIndexKey
    }
}
