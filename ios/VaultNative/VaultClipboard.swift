import Foundation
import UIKit

final class VaultClipboard {
    static let shared = VaultClipboard()
    static let maximumBackupBytes = 2 * 1024 * 1024
    private static let prefix = "PVBKP001-B64:"

    private init() {}

    func copyEncryptedBackupText(_ backupData: Data) -> String? {
        guard backupData.count <= Self.maximumBackupBytes else { return nil }
        let text = Self.prefix + backupData.base64EncodedString()
        let options: [UIPasteboard.OptionsKey: Any] = [
            .expirationDate: Date().addingTimeInterval(120),
            .localOnly: true
        ]
        UIPasteboard.general.setItems(
            [[UIPasteboard.typeAutomatic: text]],
            options: options
        )
        return text
    }

    func decodeEncryptedBackupText(_ text: String) -> Data? {
        guard text.hasPrefix(Self.prefix),
              let data = Data(base64Encoded: String(text.dropFirst(Self.prefix.count))),
              data.count <= Self.maximumBackupBytes else {
            return nil
        }
        return data
    }

    func clearIfUnchanged(_ text: String) {
        if UIPasteboard.general.string == text {
            UIPasteboard.general.items = []
        }
    }
}
