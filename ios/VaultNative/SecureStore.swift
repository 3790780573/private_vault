import Foundation
import Security

enum VaultKeychain {
    private static let service = "private_vault.security"
    private static let accessible = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

    private static func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    static func read(account: String) throws -> Data? {
        guard !account.isEmpty else {
            throw VaultSecurityError.invalidParameters
        }
        var lastStatus: OSStatus = errSecItemNotFound
        for attempt in 0..<3 {
            var query = baseQuery(account: account)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne

            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            if status == errSecItemNotFound {
                return nil
            }
            if status == errSecSuccess {
                guard let data = item as? Data else {
                    throw VaultSecurityError.keychain(errSecDecode)
                }
                return data
            }
            lastStatus = status
            print("[VaultKeychain] read failed account=\(account) status=\(status) attempt=\(attempt + 1)")
            if status == errSecInteractionNotAllowed || status == errSecNotAvailable || status == errSecAuthFailed || status == errSecMissingEntitlement {
                print("[VaultKeychain] read retry account=\(account) status=\(status)")
                let delayMs = 100 * (1 << attempt)
                Thread.sleep(forTimeInterval: Double(delayMs) / 1000.0)
                continue
            }
            break
        }
        throw VaultSecurityError.keychain(lastStatus)
    }

    static func set(_ data: Data, account: String) throws {
        guard !account.isEmpty else {
            throw VaultSecurityError.invalidParameters
        }
        let query = baseQuery(account: account)
        let updates: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: accessible
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, updates as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw VaultSecurityError.keychain(updateStatus)
        }

        // 兼容：目标条目可能因 accessible/属性差异而重复，先删除同名旧条目再新增。
        let deleteStatus = SecItemDelete(query as CFDictionary)
        guard deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound else {
            throw VaultSecurityError.keychain(deleteStatus)
        }

        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = accessible
        let addStatus = SecItemAdd(attributes as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw VaultSecurityError.keychain(addStatus)
        }
    }

    static func delete(account: String) throws {
        guard !account.isEmpty else {
            throw VaultSecurityError.invalidParameters
        }
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound {
            return
        }
        throw VaultSecurityError.keychain(status)
    }
}

enum VaultDeviceFactorStore {
    static let account = "vault.device-factor.v1"

    static func loadOrCreate() throws -> Data {
        if let existing = try VaultKeychain.read(account: account) {
            guard existing.count == VaultCryptoConstants.keyBytes else {
                throw VaultSecurityError.invalidDeviceFactor
            }
            return existing
        }
        let created = try VaultRandom.bytes(VaultCryptoConstants.keyBytes)
        try VaultKeychain.set(created, account: account)
        return created
    }

    static func delete() throws {
        try VaultKeychain.delete(account: account)
    }
}
