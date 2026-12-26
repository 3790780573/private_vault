import PDFKit
import Flutter
import UIKit

enum VaultReadOnlyDocumentKind {
    case pdf
    case text
}

final class VaultDocumentViewerController: UIViewController {
    private var fileURL: URL
    private let displayTitle: String
    private let kind: VaultReadOnlyDocumentKind
    private let onClose: ((Bool) -> Void)?
    private var metadata: VaultViewerMetadata
    private let eventChannel: FlutterMethodChannel?
    private var isFavorite: Bool
    private let bottomGlass = UIVisualEffectView(effect: VaultViewerGlassMaterial.effect())
    private let favoriteButton = UIButton(type: .system)
    private let deleteButton = UIButton(type: .system)
    private let detailButton = UIButton(type: .system)
    private let detailPopup = UIVisualEffectView(effect: VaultViewerGlassMaterial.effect())
    private let detailDateLabel = UILabel()
    private let detailMetaLabel = UILabel()
    private let pdfView = PDFView()
    private let textView = UITextView()
    private var observers: [NSObjectProtocol] = []
    private var cleaned = false
    private var closedForBackground = false
    private let mediaItems: [VaultViewerMediaItem]
    private var currentIndex: Int
    private let loadMedia: ((VaultViewerMediaItem) throws -> (URL, VaultViewerMetadata))?

    init(
        fileURL: URL,
        displayTitle: String,
        kind: VaultReadOnlyDocumentKind,
        metadata: VaultViewerMetadata,
        onClose: ((Bool) -> Void)? = nil,
        eventMessenger: FlutterBinaryMessenger? = nil,
        isFavorite: Bool = false,
        mediaItems: [VaultViewerMediaItem] = [],
        currentIndex: Int = 0,
        loadMedia: ((VaultViewerMediaItem) throws -> (URL, VaultViewerMetadata))? = nil
    ) {
        self.fileURL = fileURL
        self.displayTitle = displayTitle
        self.kind = kind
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

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = displayTitle
        switch kind {
        case .pdf:
            pdfView.frame = view.bounds
            pdfView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            pdfView.autoScales = true
            pdfView.document = PDFDocument(url: fileURL)
            view.addSubview(pdfView)
        case .text:
            textView.frame = view.bounds
            textView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            textView.isEditable = false
            textView.isSelectable = true
            textView.font = .preferredFont(forTextStyle: .body)
            textView.text = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? "无法以文本方式读取该文件"
            view.addSubview(textView)
        }
        configureBottomCapsule()
        configureDetailPopup()
        updateFavoriteButton()
        let center = NotificationCenter.default
        for name in [
            UIApplication.willResignActiveNotification,
            UIApplication.didEnterBackgroundNotification,
            UIScene.willDeactivateNotification
        ] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.closedForBackground = true
                self?.closeAndCleanup()
            })
        }
        let dismissPan = UIPanGestureRecognizer(target: self, action: #selector(handleDismissPan(_:)))
        view.addGestureRecognizer(dismissPan)
        let leftSwipe = UISwipeGestureRecognizer(target: self, action: #selector(nextTapped))
        leftSwipe.direction = .left
        view.addGestureRecognizer(leftSwipe)
        let rightSwipe = UISwipeGestureRecognizer(target: self, action: #selector(previousTapped))
        rightSwipe.direction = .right
        view.addGestureRecognizer(rightSwipe)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let capsuleWidth: CGFloat = 184
        let capsuleHeight: CGFloat = 52
        let bottomY = view.bounds.height - view.safeAreaInsets.bottom - capsuleHeight - 12
        bottomGlass.frame = CGRect(
            x: (view.bounds.width - capsuleWidth) / 2,
            y: bottomY,
            width: capsuleWidth,
            height: capsuleHeight
        )
        detailPopup.frame = CGRect(
            x: 40,
            y: view.safeAreaInsets.top + 90,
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
        closeAndCleanup()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        try? FileManager.default.removeItem(at: fileURL)
    }

    func closeAndCleanup() {
        if cleaned { return }
        cleaned = true
        onClose?(closedForBackground)
        pdfView.document = nil
        textView.text = ""
        try? FileManager.default.removeItem(at: fileURL)
        if navigationController?.topViewController === self {
            navigationController?.popViewController(animated: false)
        } else if presentingViewController != nil {
            dismiss(animated: false)
        }
    }

    @objc private func favoriteTapped() {
        eventChannel?.invokeMethod("favorite", arguments: nil)
        isFavorite.toggle()
        updateFavoriteButton()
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
            fileURL = url
            metadata = meta
            currentIndex = target
            isFavorite = media.isFavorite
            switch kind {
            case .pdf:
                pdfView.document = PDFDocument(url: url)
            case .text:
                textView.text = (try? String(contentsOf: url, encoding: .utf8)) ?? "无法以文本方式读取该文件"
            }
            updateFavoriteButton()
            detailDateLabel.text = meta.dateLabel
            detailMetaLabel.text = meta.infoText()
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
                closeAndCleanup()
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

    @objc private func deleteTapped() {
        eventChannel?.invokeMethod("delete", arguments: nil)
        closeAndCleanup()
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
        configureCapsuleButton(favoriteButton, symbol: "star", action: #selector(favoriteTapped))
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
            UIImage(systemName: isFavorite ? "star.fill" : "star", withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)),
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
        detailDateLabel.text = metadata.dateLabel
        detailDateLabel.textColor = .white
        detailDateLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        var meta = metadata.infoText()
        if kind == .pdf, let count = pdfView.document?.pageCount, count > 0 {
            meta += " · \(count) 页"
        }
        detailMetaLabel.text = meta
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
}
