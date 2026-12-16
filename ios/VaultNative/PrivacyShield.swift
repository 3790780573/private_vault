import UIKit

final class VaultPrivacyShield: NSObject {
    static let shared = VaultPrivacyShield()
    private static let shieldTag = 0x5056
    private var observers: [NSObjectProtocol] = []
    private var enabled = true

    private override init() {
        super.init()
        let center = NotificationCenter.default
        let background: [Notification.Name] = [
            UIApplication.willResignActiveNotification,
            UIScene.willDeactivateNotification
        ]
        let foreground: [Notification.Name] = [
            UIApplication.didBecomeActiveNotification,
            UIScene.didActivateNotification
        ]
        for name in background {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                if self?.enabled == true { self?.cover() }
            })
        }
        for name in foreground {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.uncover()
            })
        }
    }

    func setEnabled(_ value: Bool) {
        if Thread.isMainThread {
            enabled = value
            if !value { uncover() }
        } else {
            DispatchQueue.main.async { [weak self] in self?.setEnabled(value) }
        }
    }

    func cover() {
        let apply = {
            for window in Self.windows() where window.viewWithTag(Self.shieldTag) == nil {
                let shield = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterialDark))
                shield.tag = Self.shieldTag
                shield.frame = window.bounds
                shield.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                shield.isUserInteractionEnabled = true
                shield.contentView.backgroundColor = UIColor.black.withAlphaComponent(0.28)
                window.addSubview(shield)
            }
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    func uncover() {
        let apply = {
            for window in Self.windows() {
                window.viewWithTag(Self.shieldTag)?.removeFromSuperview()
            }
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    private static func windows() -> [UIWindow] {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
    }
}
