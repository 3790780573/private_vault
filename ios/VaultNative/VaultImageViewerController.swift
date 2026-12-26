import Flutter
import UIKit

final class VaultImageViewerController: UIViewController, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    private var fileURL: URL
    private var metadata: VaultViewerMetadata
    private let onClose: ((Bool) -> Void)?
    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private let errorLabel = UILabel()
    private let navigator = UIVisualEffectView(effect: VaultViewerGlassMaterial.effect())
    private let navigatorImage = UIImageView()
    private let navigatorFrame = UIView()
    private let eventChannel: FlutterMethodChannel?
    private let previousGlass = UIVisualEffectView(effect: VaultViewerGlassMaterial.effect())
    private let nextGlass = UIVisualEffectView(effect: VaultViewerGlassMaterial.effect())
    private let previousButton = UIButton(type: .system)
    private let nextButton = UIButton(type: .system)
    private let bottomGlass = UIVisualEffectView(effect: VaultViewerGlassMaterial.effect())
    private let favoriteButton = UIButton(type: .system)
    private let deleteButton = UIButton(type: .system)
    private let detailButton = UIButton(type: .system)
    private let detailPopup = UIVisualEffectView(effect: VaultViewerGlassMaterial.effect())
    private let detailDateLabel = UILabel()
    private let detailMetaLabel = UILabel()
    private var pixelWidth = 0
    private var pixelHeight = 0
    private var isFavorite: Bool
    private let mediaItems: [VaultViewerMediaItem]
    private var currentIndex: Int
    private let loadMedia: ((VaultViewerMediaItem) throws -> (URL, VaultViewerMetadata))?
    private var observers: [NSObjectProtocol] = []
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
        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 6
        scrollView.delegate = self
        let image = UIImage(contentsOfFile: fileURL.path)
        imageView.image = image
        imageView.contentMode = .scaleAspectFit
        imageView.frame = scrollView.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.addSubview(imageView)
        scrollView.contentSize = imageView.frame.size
        view.addSubview(scrollView)

        if let image = image {
            if let cgImage = image.cgImage {
                pixelWidth = cgImage.width
                pixelHeight = cgImage.height
                topBar.updateInfo(metadata.infoText(width: cgImage.width, height: cgImage.height))
            } else if image.size.width > 0, image.size.height > 0 {
                let scale = image.scale
                pixelWidth = Int((image.size.width * scale).rounded())
                pixelHeight = Int((image.size.height * scale).rounded())
                topBar.updateInfo(metadata.infoText(
                    width: pixelWidth,
                    height: pixelHeight
                ))
            }
        } else {
            errorLabel.text = "无法显示此图片"
            errorLabel.textColor = .white
            errorLabel.textAlignment = .center
            errorLabel.font = .preferredFont(forTextStyle: .headline)
            errorLabel.numberOfLines = 0
            view.addSubview(errorLabel)
        }
        detailDateLabel.text = metadata.dateLabel
        detailMetaLabel.text = metadata.infoText(width: pixelWidth, height: pixelHeight)
        bottomGlass.alpha = 1
        view.addSubview(topBar)

        navigator.layer.cornerRadius = 14
        navigator.layer.cornerCurve = .continuous
        navigator.clipsToBounds = true
        navigator.layer.borderWidth = 0.6
        navigator.layer.borderColor = UIColor.white.withAlphaComponent(0.24).cgColor
        navigator.alpha = 0
        navigator.isUserInteractionEnabled = false
        navigatorImage.contentMode = .scaleAspectFit
        navigatorFrame.layer.borderColor = UIColor.yellow.cgColor
        navigatorFrame.layer.borderWidth = 1.5
        navigatorFrame.backgroundColor = .clear
        navigator.contentView.addSubview(navigatorImage)
        navigator.contentView.addSubview(navigatorFrame)
        view.addSubview(navigator)

        let leftSwipe = UISwipeGestureRecognizer(target: self, action: #selector(nextTapped))
        leftSwipe.direction = .left
        leftSwipe.delegate = self
        view.addGestureRecognizer(leftSwipe)
        let rightSwipe = UISwipeGestureRecognizer(target: self, action: #selector(previousTapped))
        rightSwipe.direction = .right
        rightSwipe.delegate = self
        view.addGestureRecognizer(rightSwipe)
        scrollView.panGestureRecognizer.require(toFail: leftSwipe)
        scrollView.panGestureRecognizer.require(toFail: rightSwipe)
        let dismissPan = UIPanGestureRecognizer(target: self, action: #selector(handleDismissPan(_:)))
        view.addGestureRecognizer(dismissPan)

        configureBottomCapsule()
        configureDetailPopup()
        updateFavoriteButton()

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
        let center = NotificationCenter.default
        for name in [UIApplication.didEnterBackgroundNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.closedForBackground = true
                self?.closeAndCleanup(background: true)
            })
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        topBar.frame = CGRect(x: 12, y: view.safeAreaInsets.top + 8, width: view.bounds.width - 24, height: 58)
        errorLabel.frame = CGRect(x: 24, y: view.bounds.midY - 30, width: view.bounds.width - 48, height: 60)
        navigator.frame = CGRect(x: 12, y: view.safeAreaInsets.top + 70, width: 128, height: 160)
        navigator.layoutIfNeeded()
        updateNavigator()
        let capsuleWidth: CGFloat = 184
        let capsuleHeight: CGFloat = 52
        let bottomY = view.bounds.height - view.safeAreaInsets.bottom - capsuleHeight - 12
        bottomGlass.frame = CGRect(
            x: (view.bounds.width - capsuleWidth) / 2,
            y: bottomY - capsuleHeight - 10,
            width: capsuleWidth,
            height: capsuleHeight
        )
        detailPopup.frame = CGRect(
            x: 40,
            y: view.safeAreaInsets.top + 120,
            width: view.bounds.width - 80,
            height: 132
        )
        detailDateLabel.frame = CGRect(x: 16, y: 14, width: detailPopup.bounds.width - 32, height: 22)
        detailMetaLabel.frame = CGRect(x: 16, y: 42, width: detailPopup.bounds.width - 32, height: 72)
        view.bringSubviewToFront(detailPopup)
        view.bringSubviewToFront(bottomGlass)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        closeAndCleanup(background: closedForBackground)
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        try? FileManager.default.removeItem(at: fileURL)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { updateNavigator() }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { updateNavigator() }

    private func updateNavigator() {
        if scrollView.zoomScale <= scrollView.minimumZoomScale + 0.01 {
            if navigator.alpha > 0 {
                UIView.animate(withDuration: 0.15) { self.navigator.alpha = 0 }
            }
            return
        }
        navigator.alpha = 1
        guard let image = imageView.image, image.size.width > 0, image.size.height > 0 else { return }
        let bounds = navigator.contentView.bounds
        let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
        let displayedWidth = image.size.width * scale
        let displayedHeight = image.size.height * scale
        navigatorImage.frame = CGRect(
            x: (bounds.width - displayedWidth) / 2,
            y: (bounds.height - displayedHeight) / 2,
            width: displayedWidth,
            height: displayedHeight
        )
        navigatorImage.image = image
        let visible = scrollView.convert(scrollView.bounds, to: imageView)
        let logical = imageView.bounds
        guard logical.width > 0, logical.height > 0 else { return }
        let nx = visible.origin.x / logical.width
        let ny = visible.origin.y / logical.height
        let nw = visible.width / logical.width
        let nh = visible.height / logical.height
        navigatorFrame.frame = CGRect(
            x: navigatorImage.frame.minX + nx * navigatorImage.frame.width,
            y: navigatorImage.frame.minY + ny * navigatorImage.frame.height,
            width: nw * navigatorImage.frame.width,
            height: nh * navigatorImage.frame.height
        )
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

    @objc private func previousTapped() {
        if scrollView.zoomScale > scrollView.minimumZoomScale + 0.01 { return }
        move(by: -1)
    }

    @objc private func nextTapped() {
        if scrollView.zoomScale > scrollView.minimumZoomScale + 0.01 { return }
        move(by: 1)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return true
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
            fileURL = url
            metadata = meta
            currentIndex = target
            isFavorite = media.isFavorite
            imageView.image = UIImage(contentsOfFile: url.path)
            scrollView.setZoomScale(scrollView.minimumZoomScale, animated: false)
            updateImageInfo()
            updateFavoriteButton()
            detailDateLabel.text = meta.dateLabel
            detailMetaLabel.text = meta.infoText(width: pixelWidth, height: pixelHeight)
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

    private func updateImageInfo() {
        guard let image = imageView.image else { return }
        if let cgImage = image.cgImage {
            pixelWidth = cgImage.width
            pixelHeight = cgImage.height
            topBar.updateInfo(metadata.infoText(width: cgImage.width, height: cgImage.height))
        } else if image.size.width > 0, image.size.height > 0 {
            let scale = image.scale
            pixelWidth = Int((image.size.width * scale).rounded())
            pixelHeight = Int((image.size.height * scale).rounded())
            topBar.updateInfo(metadata.infoText(width: pixelWidth, height: pixelHeight))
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

    private func configureBottomCapsule() {
        bottomGlass.layer.cornerRadius = 26
        bottomGlass.layer.cornerCurve = .continuous
        bottomGlass.clipsToBounds = true
        bottomGlass.layer.borderWidth = 0.6
        bottomGlass.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        bottomGlass.alpha = 1
        bottomGlass.isUserInteractionEnabled = true
        configureCapsuleButton(favoriteButton, symbol: "heart", action: #selector(favoriteTapped))
        configureCapsuleButton(deleteButton, symbol: "trash", action: #selector(deleteTapped))
        configureCapsuleButton(detailButton, symbol: "info.circle", action: #selector(detailTapped))
        let content = bottomGlass.contentView
        favoriteButton.frame = CGRect(x: 10, y: 6, width: 44, height: 40)
        detailButton.frame = CGRect(x: (content.bounds.width - 44) / 2, y: 6, width: 44, height: 40)
        deleteButton.frame = CGRect(x: content.bounds.width - 54, y: 6, width: 44, height: 40)
        content.addSubview(favoriteButton)
        content.addSubview(detailButton)
        content.addSubview(deleteButton)
        view.addSubview(bottomGlass)
    }

    private func configureCapsuleButton(_ button: UIButton, symbol: String, action: Selector) {
        button.tintColor = .white
        button.setImage(
            UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)),
            for: .normal
        )
        button.addTarget(self, action: action, for: .touchUpInside)
        button.addTarget(self, action: #selector(pressDown(_:)), for: .touchDown)
        button.addTarget(self, action: #selector(pressUp(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])
    }

    private func updateFavoriteButton() {
        favoriteButton.setImage(
            UIImage(systemName: isFavorite ? "heart.fill" : "heart", withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)),
            for: .normal
        )
    }

    private func configureDetailPopup() {
        detailPopup.layer.cornerRadius = 22
        detailPopup.layer.cornerCurve = .continuous
        detailPopup.clipsToBounds = true
        detailPopup.layer.borderWidth = 0.6
        detailPopup.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        detailPopup.alpha = 0
        detailPopup.isUserInteractionEnabled = true
        detailDateLabel.textColor = .white
        detailDateLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        detailMetaLabel.textColor = UIColor.white.withAlphaComponent(0.85)
        detailMetaLabel.font = .systemFont(ofSize: 13)
        detailMetaLabel.numberOfLines = 0
        detailPopup.contentView.addSubview(detailDateLabel)
        detailPopup.contentView.addSubview(detailMetaLabel)
        view.addSubview(detailPopup)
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

    private func configureGlassButton(_ glass: UIVisualEffectView, button: UIButton, symbol: String, action: Selector) {
        glass.layer.cornerRadius = 22
        glass.layer.cornerCurve = .continuous
        glass.clipsToBounds = true
        glass.layer.borderWidth = 0.6
        glass.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        glass.isUserInteractionEnabled = true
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

    @objc private func toggleZoom(_ gesture: UITapGestureRecognizer) {
        if scrollView.zoomScale > scrollView.minimumZoomScale + 0.01 {
            scrollView.setZoomScale(scrollView.minimumZoomScale, animated: true)
        } else {
            let point = gesture.location(in: imageView)
            let size = CGSize(width: scrollView.bounds.width / 2, height: scrollView.bounds.height / 2)
            scrollView.zoom(
                to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height),
                animated: true
            )
        }
    }

    func closeAndCleanup(background: Bool) {
        if cleaned { return }
        cleaned = true
        imageView.image = nil
        try? FileManager.default.removeItem(at: fileURL)
        if navigationController?.topViewController === self {
            navigationController?.popViewController(animated: false)
        } else if presentingViewController != nil {
            dismiss(animated: background ? false : true)
        }
        onClose?(background)
    }
}
