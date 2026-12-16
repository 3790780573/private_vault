import Foundation

enum SignatureOrigin: String, Equatable {
    case embeddedProfile = "embedded_profile"
    case installEstimate = "install_estimate"
    case unknown
}

struct SignatureStatusInfo: Equatable {
    let expiresAtUtcMs: Int64?
    let origin: SignatureOrigin
}

enum VaultProfileInspector {
    static let firstInstallAccount = "vault.first-install.v1"
    private static let sevenDaysMs: Int64 = 604_800_000
    private static let plistOpen = Data("<?xml".utf8)
    private static let plistClose = Data("</plist>".utf8)

    static func inspect(
        bundle: Bundle = .main,
        nowUtcMs: Int64? = nil
    ) -> SignatureStatusInfo {
        let now = nowUtcMs ?? Int64((Date().timeIntervalSince1970 * 1000).rounded(.down))
        if let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
           let data = try? Data(contentsOf: url),
           let expiration = expirationUtcMs(fromProfileData: data) {
            return SignatureStatusInfo(
                expiresAtUtcMs: expiration,
                origin: .embeddedProfile
            )
        }
        guard let first = firstInstallMs(nowUtcMs: now) else {
            return SignatureStatusInfo(expiresAtUtcMs: nil, origin: .unknown)
        }
        return SignatureStatusInfo(
            expiresAtUtcMs: first + sevenDaysMs,
            origin: .installEstimate
        )
    }

    static func expirationUtcMs(fromProfileData data: Data) -> Int64? {
        guard let open = data.range(of: plistOpen) else {
            return nil
        }
        guard let close = data.range(
            of: plistClose,
            options: [],
            in: open.lowerBound..<data.endIndex
        ) else {
            return nil
        }
        let plistData = data.subdata(in: open.lowerBound..<close.upperBound)
        guard let object = try? PropertyListSerialization.propertyList(
            from: plistData,
            options: [],
            format: nil
        ), let dictionary = object as? [String: Any],
           let date = dictionary["ExpirationDate"] as? Date else {
            return nil
        }
        let value = Int64((date.timeIntervalSince1970 * 1000).rounded(.down))
        return value > 0 ? value : nil
    }

    private static func firstInstallMs(nowUtcMs: Int64) -> Int64? {
        do {
            if let existing = try VaultKeychain.read(account: firstInstallAccount),
               existing.count == 8 {
                let value = existing.reduce(Int64(0)) { partial, byte in
                    (partial << 8) | Int64(byte)
                }
                return value > 0 ? value : nil
            }
            var raw = nowUtcMs.bigEndian
            let data = withUnsafeBytes(of: &raw) { Data($0) }
            try VaultKeychain.set(data, account: firstInstallAccount)
            return nowUtcMs
        } catch {
            return nil
        }
    }
}
