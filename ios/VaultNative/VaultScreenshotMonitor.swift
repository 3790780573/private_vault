import UIKit

extension Notification.Name {
    static let vaultCaptureDetected = Notification.Name("VaultCaptureDetected")
}

final class VaultScreenshotMonitor {
    static let shared = VaultScreenshotMonitor()
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    private var lastCaptured = false
    var isMonitoring: Bool { timer != nil && UIApplication.shared.applicationState == .active }

    private init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: UIApplication.userDidTakeScreenshotNotification,
            object: nil,
            queue: .main
        ) { _ in
            Self.post("screenshot")
        })
        for name in [
            UIApplication.didBecomeActiveNotification,
            UIScene.didActivateNotification
        ] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.startPolling()
            })
        }
        for name in [
            UIApplication.willResignActiveNotification,
            UIScene.willDeactivateNotification
        ] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.stopPolling()
            })
        }
        if UIApplication.shared.applicationState == .active { startPolling() }
    }

    private func startPolling() {
        stopPolling()
        lastCaptured = UIScreen.main.isCaptured
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.poll()
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    private func poll() {
        let captured = UIScreen.main.isCaptured
        if captured != lastCaptured {
            lastCaptured = captured
            Self.post(captured ? "recordingStarted" : "recordingStopped")
        }
    }

    private static func post(_ kind: String) {
        NotificationCenter.default.post(
            name: .vaultCaptureDetected,
            object: nil,
            userInfo: ["kind": kind]
        )
    }
}
