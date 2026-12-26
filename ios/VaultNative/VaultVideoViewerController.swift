import AVFoundation
import AVKit
import Flutter
import UIKit

final class VaultVideoViewerController: UIViewController {
    private var fileURL: URL
    private var metadata: VaultViewerMetadata
    private let onClose: ((Bool) -> Void)?
    private let player = AVPlayer()
    private let playerLayer = AVPlayerLayer()
    private let tapView = UIView()
    private let loadingView = UIActivityIndicatorView(style: .large)
    private let errorLabel = UILabel()
    private let controls = UIVisualEffectView(effect: VaultViewerGlassMaterial.effect())
    private let playButton = UIButton(type: .system)
    private let speedButton = UIButton(type: .system)
    private let favoriteButton = UIButton(type: .system)
    private let deleteButton = UIButton(type: .system)
    private let detailButton = UIButton(type: .system)
    private let actionGlass = UIVisualEffectView(effect: VaultViewerGlassMaterial.effect())
    private let detailPopup = UIVisualEffectView(effect: VaultViewerGlassMaterial.effect())
    private let detailDateLabel = UILabel()
    private let detailMetaLabel = UILabel()
    private let previousGlass = UIVisualEffectView(effect: VaultViewerGlassMaterial.effect())
    private let nextGlass = UIVisualEffectView(effect: VaultViewerGlassMaterial.effect())
    private let previousButton = UIButton(type: .system)
    private let nextButton = UIButton(type: .system)
    private let eventChannel: FlutterMethodChannel?
    private var isFavorite: Bool
    private let currentLabel = UILabel()
    private let durationLabel = UILabel()
    private let scrubber = VaultVideoScrubber()
    private let previewContainer = UIView()
    private let previewImageView = UIImageView()
    private let previewTimeLabel = UILabel()
    private let navigator = UIVisualEffectView(effect: VaultViewerGlassMaterial.effect())
    private let navigatorImage = UIImageView()
    private let navigatorFrame = UIView()
    private var imageGenerator: AVAssetImageGenerator?
    private var previewToken = 0
    private var previewValue = 0.0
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
    private var playbackSpeed: Float = 1.0
    private var lastNavigatorSecond = -1
    private let mediaItems: [VaultViewerMediaItem]
    private var currentIndex: Int
    private let loadMedia: ((VaultViewerMediaItem) throws -> (URL, VaultViewerMetadata))?
    private var cleaned = false
    private var closedForBackground = false

    private lazy var topBar: VaultViewerTopBar = {
        let bar = VaultViewerTopBar(metadata: metadata)
        bar.backButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        return bar
    }()

    init(
        fileURL: URL,
        metadata: VaultViewerMetadata,
        onClose: ((Bool) -> Void)? = nil,
        eventMessenger: FlutterBinaryMessenger? = nil,
        isFavorite: Bool = false,
        mediaItems: [VaultViewerMediaItem] = [],
        currentIndex: Int = 0,
        loadMedia: ((VaultViewerMediaItem) throws -> (URL, VaultViewerMetadata))? = nil
    ) {
        self.fileURL = fileURL
        self.metadata = metadata
        self.onClose = onClose
        self.isFavorite = isFavorite
        self.mediaItems = mediaItems
        self.currentIndex = currentIndex
        self.loadMedia = loadMedia
        self.eventChannel = eventMessenger.map {
            FlutterMethodChannel(name: "private_vault/viewer_events", binaryMessenger: $0)
        }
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
        controls.layer.cornerRadius = 28
        controls.layer.cornerCurve = .continuous
        controls.layer.borderWidth = 0.6
        controls.layer.borderColor = UIColor.white.withAlphaComponent(0.20).cgColor
        view.addSubview(controls)

        playButton.tintColor = .white
        playButton.addTarget(self, action: #selector(togglePlayback), for: .touchUpInside)
        playButton.accessibilityLabel = "播放或暂停"
        speedButton.tintColor = .white
        speedButton.titleLabel?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        speedButton.setTitle(Self.speedTitle(playbackSpeed), for: .normal)
        speedButton.menu = speedMenu()
        speedButton.showsMenuAsPrimaryAction = true
        speedButton.accessibilityLabel = "播放速度"
        favoriteButton.tintColor = .white
        configureActionButton(favoriteButton, symbol: isFavorite ? "star.fill" : "star", action: #selector(favoriteTapped))
        configureActionButton(deleteButton, symbol: "trash", action: #selector(deleteTapped))
        configureActionButton(detailButton, symbol: "info.circle", action: #selector(detailTapped))
        updateFavoriteButton()
        currentLabel.textColor = UIColor.white.withAlphaComponent(0.78)
        durationLabel.textColor = UIColor.white.withAlphaComponent(0.78)
        for label in [currentLabel, durationLabel] {
            label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            label.textAlignment = .center
        }
        currentLabel.text = "0:00"
        durationLabel.text = "0:00"
        controls.contentView.addSubview(playButton)
        controls.contentView.addSubview(speedButton)
        controls.contentView.addSubview(currentLabel)
        controls.contentView.addSubview(scrubber)
        controls.contentView.addSubview(durationLabel)

        actionGlass.layer.cornerRadius = 26
        actionGlass.layer.cornerCurve = .continuous
        actionGlass.clipsToBounds = true
        actionGlass.layer.borderWidth = 0.6
        actionGlass.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        actionGlass.contentView.addSubview(favoriteButton)
        actionGlass.contentView.addSubview(deleteButton)
        actionGlass.contentView.addSubview(detailButton)
        view.addSubview(actionGlass)
        configureDetailPopup()
        let leftSwipe = UISwipeGestureRecognizer(target: self, action: #selector(nextTapped))
        leftSwipe.direction = .left
        view.addGestureRecognizer(leftSwipe)
        let rightSwipe = UISwipeGestureRecognizer(target: self, action: #selector(previousTapped))
        rightSwipe.direction = .right
        view.addGestureRecognizer(rightSwipe)
        let dismissPan = UIPanGestureRecognizer(target: self, action: #selector(handleDismissPan(_:)))
        view.addGestureRecognizer(dismissPan)

        previewContainer.backgroundColor = .clear
        previewContainer.layer.cornerRadius = 12
        previewContainer.layer.cornerCurve = .continuous
        previewContainer.layer.borderWidth = 0
        previewContainer.clipsToBounds = true
        previewContainer.alpha = 0
        previewContainer.isUserInteractionEnabled = false
        previewImageView.contentMode = .scaleAspectFit
        previewImageView.backgroundColor = .black
        previewImageView.isHidden = true
        previewTimeLabel.textColor = .white
        previewTimeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        previewTimeLabel.textAlignment = .center
        previewContainer.addSubview(previewImageView)
        previewContainer.addSubview(previewTimeLabel)
        view.addSubview(previewContainer)
        navigator.layer.cornerRadius = 14
        navigator.layer.cornerCurve = .continuous
        navigator.clipsToBounds = true
        navigator.layer.borderWidth = 0.6
        navigator.layer.borderColor = UIColor.white.withAlphaComponent(0.24).cgColor
        navigator.alpha = 0
        navigator.isUserInteractionEnabled = false
        navigatorImage.contentMode = .scaleAspectFit
        navigatorImage.backgroundColor = .black
        navigatorFrame.layer.borderColor = UIColor.yellow.cgColor
        navigatorFrame.layer.borderWidth = 1.5
        navigatorFrame.backgroundColor = .clear
        navigator.contentView.addSubview(navigatorImage)
        navigator.contentView.addSubview(navigatorFrame)
        view.addSubview(navigator)

        scrubber.onBegan = { [weak self] in
            self?.isScrubbing = true
            self?.hideTimer?.invalidate()
            self?.hideTimer = nil
            self?.previewImageView.image = nil
            self?.previewImageView.isHidden = true
        }
        scrubber.onChanged = { [weak self] value in
            guard let self = self else { return }
            self.currentLabel.text = Self.timeText(value * self.totalSeconds)
            self.updateScrubPreview(value: value)
        }
        scrubber.onEnded = { [weak self] value in
            guard let self = self else { return }
            self.isScrubbing = false
            let seconds = value * self.totalSeconds
            self.player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
            self.hideScrubPreview()
            self.scheduleHideTimer()
        }

        let item = AVPlayerItem(url: fileURL)
        player.replaceCurrentItem(with: item)
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: fileURL))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 360, height: 360)
        imageGenerator = generator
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
        for name in [UIApplication.didEnterBackgroundNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.closedForBackground = true
                self?.closeAndCleanup(background: true)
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
        let contentWidth = width - 24
        let contentHeight = controlsHeight
        playButton.frame = CGRect(x: 8, y: (contentHeight - 40) / 2, width: 40, height: 40)
        speedButton.frame = CGRect(x: 54, y: (contentHeight - 36) / 2, width: 46, height: 36)
        currentLabel.frame = CGRect(x: 106, y: 0, width: 44, height: contentHeight)
        durationLabel.frame = CGRect(x: contentWidth - 52, y: 0, width: 44, height: contentHeight)
        scrubber.frame = CGRect(
            x: 154,
            y: (contentHeight - 44) / 2,
            width: max(40, contentWidth - 154 - 58),
            height: 44
        )
        let buttonSize: CGFloat = 44
        let bottomY = controls.frame.minY - buttonSize - 12
        actionGlass.frame = CGRect(x: (width - 184) / 2, y: bottomY - 64, width: 184, height: 52)
        favoriteButton.frame = CGRect(x: 10, y: 6, width: 44, height: 40)
        detailButton.frame = CGRect(x: 70, y: 6, width: 44, height: 40)
        deleteButton.frame = CGRect(x: 130, y: 6, width: 44, height: 40)
        detailPopup.frame = CGRect(x: 40, y: view.safeAreaInsets.top + 120, width: width - 80, height: 132)
        detailDateLabel.frame = CGRect(x: 16, y: 14, width: detailPopup.bounds.width - 32, height: 22)
        detailMetaLabel.frame = CGRect(x: 16, y: 42, width: detailPopup.bounds.width - 32, height: 72)
        view.bringSubviewToFront(navigator)
        view.bringSubviewToFront(actionGlass)
        view.bringSubviewToFront(detailPopup)
        view.bringSubviewToFront(topBar)
        loadingView.center = CGPoint(x: width / 2, y: height / 2)
        errorLabel.frame = CGRect(x: 28, y: height / 2 - 62, width: width - 56, height: 124)
        if previewContainer.alpha > 0 {
            layoutScrubPreview(value: previewValue, hasImage: previewImageView.image != nil)
        }
        navigator.frame = CGRect(x: 12, y: view.safeAreaInsets.top + 70, width: 120, height: 150)
        navigatorImage.frame = navigator.bounds
        navigatorFrame.frame = navigator.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        closeAndCleanup(background: closedForBackground)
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
            updateBuffered()
            updateNavigatorThumbnail(at: 0)
            if let item = player.currentItem, item.presentationSize.width > 0, item.presentationSize.height > 0 {
                detailMetaLabel.text = metadata.infoText(
                    width: Int(item.presentationSize.width),
                    height: Int(item.presentationSize.height)
                )
            }
            if !didAutoplay {
                didAutoplay = true
                player.play()
                player.rate = playbackSpeed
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
        let whole = Int(current)
        if whole != lastNavigatorSecond {
            lastNavigatorSecond = whole
            updateNavigatorThumbnail(at: current)
        }
    }

    private func updateNavigatorThumbnail(at seconds: Double) {
        guard let generator = imageGenerator else { return }
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        generator.cancelAllCGImageGeneration()
        generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) { [weak self] _, cgImage, _, result, _ in
            guard let self = self, result == .succeeded, let cgImage = cgImage else { return }
            DispatchQueue.main.async {
                self.navigatorImage.image = UIImage(cgImage: cgImage)
                self.navigator.alpha = 1
            }
        }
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

    private func updateScrubPreview(value: Double) {
        previewContainer.alpha = 1
        previewValue = max(0, min(1, value))
        let current = previewValue * totalSeconds
        previewTimeLabel.text = "\(Self.timeText(current)) / \(Self.timeText(totalSeconds))"
        layoutScrubPreview(value: previewValue, hasImage: previewImageView.image != nil)
        requestScrubPreview(at: current)
    }

    private func layoutScrubPreview(value: Double, hasImage: Bool) {
        let previewWidth: CGFloat = 160
        let imageHeight: CGFloat = 90
        let labelHeight: CGFloat = 24
        let previewHeight = imageHeight + labelHeight
        if hasImage {
            previewImageView.isHidden = false
            previewImageView.frame = CGRect(x: 0, y: 0, width: previewWidth, height: imageHeight)
            previewTimeLabel.frame = CGRect(x: 0, y: imageHeight, width: previewWidth, height: labelHeight)
            previewTimeLabel.backgroundColor = .clear
            previewContainer.backgroundColor = UIColor.black.withAlphaComponent(0.88)
            previewContainer.layer.borderWidth = 0.6
            previewContainer.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        } else {
            previewImageView.isHidden = true
            previewTimeLabel.frame = CGRect(x: 0, y: 0, width: previewWidth, height: previewHeight)
            previewTimeLabel.backgroundColor = UIColor.black.withAlphaComponent(0.62)
            previewContainer.backgroundColor = .clear
            previewContainer.layer.borderWidth = 0
        }
        let centerX = controls.frame.minX + scrubber.frame.minX + scrubber.frame.width * CGFloat(max(0, min(1, value)))
        let x = min(max(12, centerX - previewWidth / 2), view.bounds.width - 12 - previewWidth)
        let y = max(view.safeAreaInsets.top + 66, controls.frame.minY - previewHeight - 12)
        previewContainer.frame = CGRect(x: x, y: y, width: previewWidth, height: previewHeight)
    }

    private func requestScrubPreview(at seconds: Double) {
        guard let generator = imageGenerator, totalSeconds > 0 else { return }
        previewToken += 1
        let token = previewToken
        let time = CMTime(seconds: max(0, min(totalSeconds, seconds)), preferredTimescale: 600)
        generator.cancelAllCGImageGeneration()
        generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) { [weak self] _, image, _, _, _ in
            guard let image = image else { return }
            DispatchQueue.main.async {
                guard let self = self, self.previewToken == token else { return }
                self.previewImageView.image = UIImage(cgImage: image)
                self.layoutScrubPreview(value: self.previewValue, hasImage: true)
            }
        }
    }

    private func hideScrubPreview() {
        previewToken += 1
        imageGenerator?.cancelAllCGImageGeneration()
        UIView.animate(withDuration: 0.15) {
            self.previewContainer.alpha = 0
        }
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

    private static func speedTitle(_ speed: Float) -> String {
        speed == 1.0 ? "1x" : (speed == 1.5 ? "1.5x" : (speed == 2.0 ? "2x" : "3x"))
    }

    private func speedMenu() -> UIMenu {
        let speeds: [Float] = [1.0, 1.5, 2.0, 3.0]
        let actions = speeds.map { speed in
            UIAction(
                title: Self.speedTitle(speed),
                state: speed == playbackSpeed ? .on : .off
            ) { [weak self] _ in
                self?.setPlaybackSpeed(speed)
            }
        }
        return UIMenu(title: "播放速度", children: actions)
    }

    private func setPlaybackSpeed(_ speed: Float) {
        playbackSpeed = speed
        if #available(iOS 16.0, *) {
            player.defaultRate = speed
        }
        if player.timeControlStatus == .playing {
            player.rate = speed
        }
        speedButton.setTitle(Self.speedTitle(speed), for: .normal)
        speedButton.menu = speedMenu()
        scheduleHideTimer()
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
            player.seek(to: .zero) { [weak self] _ in
                guard let self = self else { return }
                self.player.play()
                self.player.rate = self.playbackSpeed
            }
        } else if player.timeControlStatus == .playing {
            player.pause()
        } else {
            player.play()
            player.rate = playbackSpeed
        }
        updatePlayButton()
        revealControls()
    }

    @objc private func closeTapped() { closeAndCleanup(background: false) }

    @objc private func handleDismissPan(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: view)
        switch gesture.state {
        case .changed:
            guard translation.y > 0 else { return }
            let progress = min(1, translation.y / 600)
            view.transform = CGAffineTransform(translationX: 0, y: translation.y)
                .scaledBy(x: 1 - progress * 0.3, y: 1 - progress * 0.3)
            view.alpha = 1 - progress
        case .ended, .cancelled, .failed:
            if translation.y > 140 {
                closeAndCleanup(background: false)
            } else {
                UIView.animate(withDuration: 0.28, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0.4, options: []) {
                    self.view.transform = .identity
                    self.view.alpha = 1
                }
            }
        default:
            break
        }
    }

    @objc private func favoriteTapped() {
        eventChannel?.invokeMethod("favorite", arguments: nil)
        isFavorite.toggle()
        updateFavoriteButton()
    }

    @objc private func deleteTapped() {
        eventChannel?.invokeMethod("delete", arguments: nil)
        closeAndCleanup(background: false)
    }

    @objc private func detailTapped() {
        let hidden = detailPopup.alpha > 0.5
        UIView.animate(withDuration: 0.18) {
            self.detailPopup.alpha = hidden ? 0 : 1
        }
    }

    @objc private func previousTapped() {
        move(by: -1)
    }

    @objc private func nextTapped() {
        move(by: 1)
    }

    private func move(by delta: Int) {
        guard let loadMedia, !mediaItems.isEmpty else { return }
        let target = currentIndex + delta
        guard target >= 0, target < mediaItems.count else {
            bounce()
            return
        }
        do {
            let media = mediaItems[target]
            let (url, meta) = try loadMedia(media)
            let oldURL = fileURL
            player.pause()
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
            imageGenerator?.cancelAllCGImageGeneration()
            imageGenerator = nil
            fileURL = url
            metadata = meta
            currentIndex = target
            isFavorite = media.isFavorite
            didAutoplay = false
            playbackEnded = false
            totalSeconds = 0
            currentLabel.text = "0:00"
            durationLabel.text = "0:00"
            scrubber.value = 0
            loadingView.startAnimating()
            errorLabel.isHidden = true
            navigatorImage.image = nil
            navigator.alpha = 0
            let item = AVPlayerItem(url: url)
            player.replaceCurrentItem(with: item)
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 360, height: 360)
            imageGenerator = generator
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
            updateFavoriteButton()
            detailDateLabel.text = metadata.dateLabel
            detailMetaLabel.text = metadata.infoText(width: 0, height: 0)
            topBar.updateInfo(metadata.infoText())
            eventChannel?.invokeMethod("current", arguments: media.id)
            try? FileManager.default.removeItem(at: oldURL)
        } catch {
            bounce()
        }
    }

    private func bounce() {
        UIView.animate(withDuration: 0.12, delay: 0, options: [.curveEaseOut]) {
            self.view.transform = CGAffineTransform(translationX: 16, y: 0)
        } completion: { _ in
            UIView.animate(withDuration: 0.16, delay: 0, usingSpringWithDamping: 0.5, initialSpringVelocity: 0.4, options: []) {
                self.view.transform = .identity
            }
        }
    }

    private func configureActionButton(_ button: UIButton, symbol: String, action: Selector) {
        button.tintColor = .white
        button.setImage(
            UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)),
            for: .normal
        )
        button.addTarget(self, action: action, for: .touchUpInside)
        button.addTarget(self, action: #selector(pressDown(_:)), for: .touchDown)
        button.addTarget(self, action: #selector(pressUp(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])
    }

    private func configureRoundButton(_ glass: UIVisualEffectView, button: UIButton, symbol: String, action: Selector) {
        glass.layer.cornerRadius = 22
        glass.layer.cornerCurve = .continuous
        glass.clipsToBounds = true
        glass.layer.borderWidth = 0.6
        glass.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        button.tintColor = .white
        button.setImage(
            UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)),
            for: .normal
        )
        button.frame = glass.bounds
        button.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        button.addTarget(self, action: action, for: .touchUpInside)
        button.addTarget(self, action: #selector(pressDown(_:)), for: .touchDown)
        button.addTarget(self, action: #selector(pressUp(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        glass.contentView.addSubview(button)
    }

    private func configureDetailPopup() {
        detailPopup.layer.cornerRadius = 22
        detailPopup.layer.cornerCurve = .continuous
        detailPopup.clipsToBounds = true
        detailPopup.layer.borderWidth = 0.6
        detailPopup.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        detailPopup.alpha = 0
        detailPopup.isUserInteractionEnabled = true
        detailDateLabel.text = metadata.dateLabel
        detailDateLabel.textColor = .white
        detailDateLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        detailMetaLabel.textColor = UIColor.white.withAlphaComponent(0.85)
        detailMetaLabel.font = .systemFont(ofSize: 13)
        detailMetaLabel.numberOfLines = 0
        detailPopup.contentView.addSubview(detailDateLabel)
        detailPopup.contentView.addSubview(detailMetaLabel)
        view.addSubview(detailPopup)
    }

    private func updateFavoriteButton() {
        favoriteButton.setImage(
            UIImage(systemName: isFavorite ? "star.fill" : "star", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)),
            for: .normal
        )
    }

    @objc private func pressDown(_ sender: UIButton) {
        UIView.animate(withDuration: 0.12) {
            sender.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
        }
    }

    @objc private func pressUp(_ sender: UIButton) {
        UIView.animate(
            withDuration: 0.28,
            delay: 0,
            usingSpringWithDamping: 0.6,
            initialSpringVelocity: 0.4,
            options: [],
            animations: { sender.transform = .identity }
        )
    }

    func closeAndCleanup(background: Bool) {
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
        previewToken += 1
        imageGenerator?.cancelAllCGImageGeneration()
        imageGenerator = nil
        previewImageView.image = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        playerLayer.player = nil
        try? FileManager.default.removeItem(at: fileURL)
        if navigationController?.topViewController === self {
            navigationController?.popViewController(animated: false)
        } else if presentingViewController != nil {
            dismiss(animated: background ? false : true)
        }
        onClose?(background)
    }

    private static func timeText(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
