import Foundation
import Flutter
import UIKit

private enum VaultBackupActionFailure: Error {
    case invalidPath
    case noPresenter
}

final class VaultBackupActionsChannel {
    private static var shared: VaultBackupActionsChannel?
    private let channel: FlutterMethodChannel
    private let backupDirectory: URL

    static func register(messenger: FlutterBinaryMessenger) {
        shared = VaultBackupActionsChannel(messenger: messenger)
    }

    private init(messenger: FlutterBinaryMessenger) {
        let fm = FileManager.default
        let base = (try? fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? fm.temporaryDirectory
        backupDirectory = VaultBackupPolicy.autoBackupDirectory(
            vaultRoot: base.appendingPathComponent("PrivateVault", isDirectory: true)
        ).standardizedFileURL
        channel = FlutterMethodChannel(name: "private_vault/backup_actions", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            self?.handle(call, result)
        }
    }

    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        do {
            let backupURL = try backupURL(call.arguments)
            switch call.method {
            case "backup.export":
                let presenter = try presenter()
                VaultExportCoordinator.shared.exportToFiles(backupURL: backupURL, from: presenter) {
                    result($0)
                }
            case "backup.share":
                let presenter = try presenter()
                VaultExportCoordinator.shared.share(backupURL: backupURL, from: presenter) {
                    result($0)
                }
            case "backup.copyText":
                let data = try Data(contentsOf: backupURL)
                guard let text = VaultClipboard.shared.copyEncryptedBackupText(data) else {
                    result(FlutterError(code: "backup_too_large", message: "Backup too large", details: nil))
                    return
                }
                result(text)
            default:
                result(FlutterMethodNotImplemented)
            }
        } catch let error as VaultBackupActionFailure {
            let code = error == .invalidPath ? "invalid_backup_path" : "no_presenter"
            result(FlutterError(code: code, message: "Backup action unavailable", details: nil))
        } catch {
            result(FlutterError(code: "backup_action_failed", message: "Backup action failed", details: nil))
        }
    }

    private func backupURL(_ arguments: Any?) throws -> URL {
        guard let args = arguments as? [String: Any],
              let path = args["path"] as? String else {
            throw VaultBackupActionFailure.invalidPath
        }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let prefix = backupDirectory.path + "/"
        guard url.path.hasPrefix(prefix),
              FileManager.default.fileExists(atPath: url.path) else {
            throw VaultBackupActionFailure.invalidPath
        }
        return url
    }

    private func presenter() throws -> UIViewController {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let next = top?.presentedViewController { top = next }
        guard let top = top else { throw VaultBackupActionFailure.noPresenter }
        return top
    }
}
