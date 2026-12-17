import Foundation
import Flutter
import UIKit

final class VaultPrivacyNoticeChannel {
    private static var shared: VaultPrivacyNoticeChannel?
    private let channel: FlutterMethodChannel
    private var observer: NSObjectProtocol?

    static func register(messenger: FlutterBinaryMessenger) {
        shared = VaultPrivacyNoticeChannel(messenger: messenger)
    }

    private init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "private_vault/privacy_notice", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            let args = (call.arguments as? [String: Any]) ?? [:]
            switch call.method {
            case "showNotice":
                guard let kind = args["kind"] as? String else {
                    result(FlutterError(code: "bad_privacy_notice", message: "Invalid notice", details: nil))
                    return
                }
                self?.presentNotice(kind: kind)
                result(nil)
            case "setBackgroundCover":
                guard let enabled = args["enabled"] as? Bool else {
                    result(FlutterError(code: "bad_privacy_setting", message: "Invalid setting", details: nil))
                    return
                }
                VaultPrivacyShield.shared.setEnabled(enabled)
                result(nil)
            default:
                result(FlutterMethodNotImplemented)
            }
        }
        observer = NotificationCenter.default.addObserver(
            forName: .vaultCaptureDetected,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let kind = notification.userInfo?["kind"] as? String,
                  kind == "screenshot" || kind == "recordingStarted" else { return }
            self?.channel.invokeMethod("captureDetected", arguments: ["kind": kind], result: nil)
        }
    }

    deinit {
        if let observer = observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func presentNotice(kind: String) {
        let message: String
        switch kind {
        case "screenshot":
            message = "已检测到截屏。截屏图片由系统保存，不在相匣的加密保护范围内，请注意隐私。"
        case "recordingStarted":
            message = "已检测到屏幕录制。录制内容不在相匣的加密保护范围内，请注意隐私。"
        default:
            return
        }
        DispatchQueue.main.async {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
            var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
                ?? scenes.flatMap { $0.windows }.first { $0.isKeyWindow }?.rootViewController
            while let next = top?.presentedViewController { top = next }
            guard let presenter = top, !(presenter is UIAlertController) else { return }
            let alert = UIAlertController(title: "隐私提醒", message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "知道了", style: .default))
            presenter.present(alert, animated: true)
        }
    }
}
