import PDFKit
import UIKit

enum VaultReadOnlyDocumentKind {
    case pdf
    case text
}

final class VaultDocumentViewerController: UIViewController {
    private let fileURL: URL
    private let displayTitle: String
    private let kind: VaultReadOnlyDocumentKind
    private let onClose: ((Bool) -> Void)?
    private let pdfView = PDFView()
    private let textView = UITextView()
    private var observers: [NSObjectProtocol] = []
    private var cleaned = false
    private var closedForBackground = false

    init(
        fileURL: URL,
        displayTitle: String,
        kind: VaultReadOnlyDocumentKind,
        onClose: ((Bool) -> Void)? = nil
    ) {
        self.fileURL = fileURL
        self.displayTitle = displayTitle
        self.kind = kind
        self.onClose = onClose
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
}
