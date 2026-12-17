import AVFoundation
import AVKit
import UIKit

final class VaultVideoViewerController: UIViewController {
    private let fileURL: URL
    private let metadata: VaultViewerMetadata
    private let onClose: (() -> Void)?
    private let player = AVPlayer()
    private let playerLayer = AVPlayerLayer()
    private let tapView = UIView()
    private let loadingView = UIActivityIndicatorView(style: .large)
    private let errorLabel = UILabel()
    private let controls = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let playButton = UIButton(type: .system)
    private let currentLabel = UILabel()
    private let durationLabel = UILabel()
    private let scrubber = VaultVideoScrubber()
    private var observers: [NSObjectProtocol] = []
    private var statusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var hideTimer: Timer?
    private var totalSeconds = 0.0
    private var isScrubbing = false
    private var didAutoplay = false
    private var playbackEnded = false
    private var cleaned = false

    private lazy var topBar: VaultViewerTopBar = {
        let bar = VaultViewerTopBar(metadata: metadata)
        bar.backButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        return bar
    }()

    init(fileURL: URL, metadata: VaultViewerMetadata, onClose: (() -> Void)? = nil) {
        self.fileURL = fileURL
        self.metadata = metadata
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspect
        view.layer.addSublayer(playerLayer)

        tapView.backgroundColor = .clear
        tapView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(toggleChrome)))
        view.addSubview(tapView)
        view.addSubview(topBar)

        loadingView.color = .white
        loadingView.startAnimating()
        view.addSubview(loadingView)

        errorLabel.textColor = .white
        errorLabel.textAlignment = .center
        errorLabel.numberOfLines = 0
        errorLabel.font = .preferredFont(forTextStyle: .headline)
        errorLabel.isHidden = true
        view.addSubview(errorLabel)

        controls.clipsToBounds = true
        controls.layer.cornerRadius = 24
        controls.layer.cornerCurve = .continuous
        controls.layer.borderWidth = 0.6
        controls.layer.borderColor = UIColor.white.withAlphaComponent(0.20).cgColor
        view.addSubview(controls)

        playButton.tintColor = .white
        playButton.addTarget(self, action: #selector(togglePlayback), for: .touchUpInside)
        playButton.accessibilityLabel = "播放或暂停"
        currentLabel.textColor = UIColor.white.withAlphaComponent(0.78)
        durationLabel.textColor = UIColor.white.withAlphaComponent(0.78)
        for label in [currentLabel, durationLabel] {
            label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            label.textAlignment = .center
        }
        currentLabel.text = "0:00"
        durationLabel.text = "0:00"
        controls.contentView.addSubview(playButton)
        controls.contentView.addSubview(currentLabel)
        controls.contentView.addSubview(scrubber)
        controls.contentView.addSubview(durationLabel)

        scrubber.onBegan = { [weak self] in
            self?.isScrubbing = true
            self?.hideTimer?.invalidate()
            self?.hideTimer = nil
        }
        scrubber.onChanged = { [weak self] value in
            guard let self = self else { return }
            self.currentLabel.text = Self.timeText(value * self.totalSeconds)
        }
        scrubber.onEnded = { [weak self] value in
            guard let self = self else { return }
            self.isScrubbing = false
            let seconds = value * self.totalSeconds
            self.player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
            self.scheduleHideTimer()
        }

        let item = AVPlayerItem(url: fileURL)
        player.replaceCurrentItem(with: item)
        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            DispatchQueue.main.async { self?.handleStatus(item.status) }
        }
        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.handleTimeControlStatus() }
        }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            self?.handleTime(time)
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            self.playbackEnded = true
            self.player.pause()
            self.player.seek(to: .zero)
            self.scrubber.value = 0
            self.currentLabel.text = "0:00"
            self.updatePlayButton()
            self.revealControls()
        }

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
        updatePlayButton()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        revealControls()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        playerLayer.frame = view.bounds
        tapView.frame = view.bounds
        let width = view.bounds.width
        let height = view.bounds.height
        topBar.frame = CGRect(x: 12, y: view.safeAreaInsets.top + 8, width: width - 24, height: 58)
        let controlsHeight: CGFloat = 56
        controls.frame = CGRect(
            x: 12,
            y: height - view.safeAreaInsets.bottom - 12 - controlsHeight,
            width: width - 24,
            height: controlsHeight
        )
        controls.layoutIfNeeded()
        let contentWidth = controls.contentView.bounds.width
        let contentHeight = controls.contentView.bounds.height
        playButton.frame = CGRect(x: 8, y: (contentHeight - 40) / 2, width: 40, height: 40)
        currentLabel.frame = CGRect(x: 52, y: 0, width: 44, height: contentHeight)
        durationLabel.frame = CGRect(x: contentWidth - 52, y: 0, width: 44, height: contentHeight)
        scrubber.frame = CGRect(
            x: 102,
            y: (contentHeight - 28) / 2,
            width: max(40, contentWidth - 102 - 58),
            height: 28
        )
        loadingView.center = CGPoint(x: width / 2, y: height / 2)
        errorLabel.frame = CGRect(x: 28, y: height / 2 - 62, width: width - 56, height: 124)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        closeAndCleanup()
    }

    deinit {
        hideTimer?.invalidate()
        if let token = timeObserver {
            player.removeTimeObserver(token)
        }
        if let token = endObserver {
            NotificationCenter.default.removeObserver(token)
        }
        statusObservation?.invalidate()
        timeControlObservation?.invalidate()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func handleStatus(_ status: AVPlayerItem.Status) {
        switch status {
        case .readyToPlay:
            loadingView.stopAnimating()
            errorLabel.isHidden = true
            if let item = player.currentItem, item.presentationSize.width > 0, item.presentationSize.height > 0 {
                topBar.updateInfo(metadata.infoText(
                    width: Int(item.presentationSize.width),
                    height: Int(item.presentationSize.height)
                ))
            }
            updateDuration()
            if !didAutoplay {
                didAutoplay = true
                player.play()
            }
        case .failed:
            loadingView.stopAnimating()
            let reason = player.currentItem?.error?.localizedDescription ?? "文件可能已损坏或格式不受支持"
            errorLabel.text = "无法播放此视频\n\(reason)"
            errorLabel.isHidden = false
            revealControls()
        default:
            break
        }
    }

    private func handleTimeControlStatus() {
        updatePlayButton()
        if player.timeControlStatus == .playing {
            scheduleHideTimer()
        } else {
            hideTimer?.invalidate()
            hideTimer = nil
        }
    }

    private func handleTime(_ time: CMTime) {
        guard !isScrubbing else { return }
        let seconds = CMTimeGetSeconds(time)
        guard seconds.isFinite else { return }
        let current = max(0, seconds)
        currentLabel.text = Self.timeText(current)
        if totalSeconds > 0 {
            scrubber.value = min(1, current / totalSeconds)
        }
        updateBuffered()
    }

    private func updateDuration() {
        guard let item = player.currentItem else { return }
        let seconds = CMTimeGetSeconds(item.duration)
        guard seconds.isFinite, seconds > 0 else { return }
        totalSeconds = seconds
        durationLabel.text = Self.timeText(seconds)
    }

    private func updateBuffered() {
        guard let item = player.currentItem, totalSeconds > 0 else { return }
        var furthest = 0.0
        for value in item.loadedTimeRanges {
            let range = value.timeRangeValue
            let end = CMTimeGetSeconds(CMTimeAdd(range.start, range.duration))
            if end.isFinite { furthest = max(furthest, end) }
        }
        scrubber.bufferedValue = max(0, min(1, furthest / totalSeconds))
    }

    private func updatePlayButton() {
        let symbol: String
        if playbackEnded {
            symbol = "arrow.counterclockwise"
        } else if player.timeControlStatus == .playing {
            symbol = "pause.fill"
        } else {
            symbol = "play.fill"
        }
        let configuration = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        playButton.setImage(UIImage(systemName: symbol, withConfiguration: configuration), for: .normal)
    }

    private func revealControls() {
        hideTimer?.invalidate()
        hideTimer = nil
        if controls.alpha < 1 || controls.isHidden {
            controls.isHidden = false
            UIView.animate(withDuration: 0.2) {
                self.controls.alpha = 1
                self.topBar.alpha = 1
            }
        }
        scheduleHideTimer()
    }

    private func scheduleHideTimer() {
        hideTimer?.invalidate()
        hideTimer = nil
        guard player.timeControlStatus == .playing, !isScrubbing else { return }
        hideTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            self?.fadeControls()
        }
    }

    private func fadeControls() {
        guard player.timeControlStatus == .playing, !isScrubbing else { return }
        UIView.animate(withDuration: 0.25) {
            self.controls.alpha = 0
            self.topBar.alpha = 0
        }
    }

    @objc private func toggleChrome() {
        if controls.alpha > 0.5 {
            hideTimer?.invalidate()
            hideTimer = nil
            UIView.animate(withDuration: 0.2) {
                self.controls.alpha = 0
                self.topBar.alpha = 0
            }
        } else {
            revealControls()
        }
    }

    @objc private func togglePlayback() {
        if playbackEnded {
            playbackEnded = false
            player.seek(to: .zero) { [weak self] _ in self?.player.play() }
        } else if player.timeControlStatus == .playing {
            player.pause()
        } else {
            player.play()
        }
        updatePlayButton()
        revealControls()
    }

    @objc private func closeTapped() {
        closeAndCleanup()
    }

    func closeAndCleanup() {
        if cleaned { return }
        cleaned = true
        hideTimer?.invalidate()
        hideTimer = nil
        if let token = timeObserver {
            player.removeTimeObserver(token)
            timeObserver = nil
        }
        if let token = endObserver {
            NotificationCenter.default.removeObserver(token)
            endObserver = nil
        }
        statusObservation?.invalidate()
        timeControlObservation?.invalidate()
        player.pause()
        player.replaceCurrentItem(with: nil)
        playerLayer.player = nil
        try? FileManager.default.removeItem(at: fileURL)
        if navigationController?.topViewController === self {
            navigationController?.popViewController(animated: false)
        } else if presentingViewController != nil {
            dismiss(animated: false)
        }
        onClose?()
    }

    private static func timeText(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
