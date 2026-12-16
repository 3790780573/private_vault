import AVKit
import UIKit

final class VaultVideoViewerController: UIViewController {
    private let fileURL: URL
    private let displayTitle: String
    private let player: AVPlayer
    private let playerController = AVPlayerViewController()
    private var observers: [NSObjectProtocol] = []
    private var cleaned = false

    init(fileURL: URL, displayTitle: String) {
        self.fileURL = fileURL
        self.displayTitle = displayTitle
        self.player = AVPlayer(url: fileURL)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        title = displayTitle
        addChild(playerController)
        playerController.view.frame = view.bounds
        playerController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        playerController.player = player
        playerController.showsPlaybackControls = true
        playerController.allowsPictureInPicturePlayback = false
        view.addSubview(playerController.view)
        playerController.didMove(toParent: self)
        let center = NotificationCenter.default
        for name in [
            UIApplication.willResignActiveNotification,
            UIApplication.didEnterBackgroundNotification,
            UIScene.willDeactivateNotification
        ] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.closeAndCleanup()
            })
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !cleaned { player.play() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        closeAndCleanup()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        try? FileManager.default.removeItem(at: fileURL)
    }

    func closeAndCleanup() {
        if cleaned { return }
        cleaned = true
        player.pause()
        playerController.player = nil
        player.replaceCurrentItem(with: nil)
        try? FileManager.default.removeItem(at: fileURL)
        if navigationController?.topViewController === self {
            navigationController?.popViewController(animated: false)
        } else if presentingViewController != nil {
            dismiss(animated: false)
        }
    }
}
