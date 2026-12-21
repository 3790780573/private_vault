import UIKit
import UniformTypeIdentifiers

enum VaultViewerGlassMaterial {
    static func effect() -> UIVisualEffect {
        if #available(iOS 26.0, *) {
            return UIGlassEffect()
        }
        return UIBlurEffect(style: .systemUltraThinMaterialDark)
    }
}

struct VaultViewerMetadata {
    let displayName: String
    let uti: String
    let sizeBytes: Int64?
    let importedAtUtcMs: Int64?

    var formatLabel: String {
        let ext = (displayName as NSString).pathExtension.uppercased()
        if !ext.isEmpty && ext.count <= 8 { return ext }
        return UTType(uti)?.preferredFilenameExtension?.uppercased() ?? "FILE"
    }

    var dateLabel: String {
        guard let ms = importedAtUtcMs, ms > 0 else { return "相匣" }
        let date = Date(timeIntervalSince1970: Double(ms) / 1000)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        let calendar = Calendar.current
        if calendar.component(.year, from: date) == calendar.component(.year, from: Date()) {
            formatter.dateFormat = "M月d日 HH:mm"
        } else {
            formatter.dateFormat = "yyyy年M月d日"
        }
        return formatter.string(from: date)
    }

    var sizeLabel: String {
        guard let sizeBytes, sizeBytes > 0 else { return "" }
        return ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }

    func infoText(width: Int? = nil, height: Int? = nil) -> String {
        var parts = [formatLabel]
        if let width, let height, width > 0, height > 0 {
            parts.append("\(width)×\(height)")
        }
        if !sizeLabel.isEmpty { parts.append(sizeLabel) }
        return parts.joined(separator: " · ")
    }
}

final class VaultViewerTopBar: UIView {
    let backButton = UIButton(type: .system)
    private let blurView = UIVisualEffectView(effect: VaultViewerGlassMaterial.effect())
    private let dateLabel = UILabel()
    private let infoLabel = UILabel()

    init(metadata: VaultViewerMetadata) {
        super.init(frame: .zero)
        backgroundColor = .clear
        blurView.isUserInteractionEnabled = false
        blurView.clipsToBounds = true
        blurView.layer.cornerRadius = 28
        blurView.layer.cornerCurve = .continuous
        blurView.layer.borderWidth = 0.6
        blurView.layer.borderColor = UIColor.white.withAlphaComponent(0.20).cgColor
        addSubview(blurView)

        backButton.tintColor = .white
        backButton.setImage(
            UIImage(systemName: "chevron.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)),
            for: .normal
        )
        backButton.accessibilityLabel = "返回"
        addSubview(backButton)

        dateLabel.text = metadata.dateLabel
        dateLabel.textColor = .white
        dateLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        dateLabel.adjustsFontSizeToFitWidth = true
        dateLabel.minimumScaleFactor = 0.75
        dateLabel.lineBreakMode = .byTruncatingTail
        addSubview(dateLabel)

        infoLabel.text = metadata.infoText()
        infoLabel.textColor = UIColor.white.withAlphaComponent(0.76)
        infoLabel.font = .systemFont(ofSize: 11, weight: .medium)
        infoLabel.textAlignment = .right
        infoLabel.adjustsFontSizeToFitWidth = true
        infoLabel.minimumScaleFactor = 0.68
        infoLabel.lineBreakMode = .byTruncatingTail
        infoLabel.isHidden = true
        addSubview(infoLabel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateInfo(_ text: String) {
        infoLabel.text = text
        infoLabel.isHidden = false
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        blurView.frame = bounds
        let height = bounds.height
        backButton.frame = CGRect(x: 4, y: (height - 44) / 2, width: 44, height: 44)
        let dateWidth = min(122, max(84, bounds.width * 0.34))
        dateLabel.frame = CGRect(x: 50, y: (height - 18) / 2, width: dateWidth, height: 18)
        let infoX = 50 + dateWidth + 6
        infoLabel.frame = CGRect(x: infoX, y: (height - 18) / 2, width: max(0, bounds.width - infoX - 10), height: 18)
    }
}

final class VaultVideoScrubber: UIView {
    var value: Double = 0 { didSet { setNeedsLayout() } }
    var bufferedValue: Double = 0 { didSet { setNeedsLayout() } }
    var onBegan: (() -> Void)?
    var onChanged: ((Double) -> Void)?
    var onEnded: ((Double) -> Void)?

    private let rail = UIView()
    private let buffer = UIView()
    private let progress = UIView()
    private let thumb = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        rail.backgroundColor = UIColor.white.withAlphaComponent(0.20)
        buffer.backgroundColor = UIColor.white.withAlphaComponent(0.50)
        progress.backgroundColor = .white
        thumb.backgroundColor = .white
        thumb.layer.shadowColor = UIColor.black.cgColor
        thumb.layer.shadowOpacity = 0.28
        thumb.layer.shadowRadius = 4
        thumb.layer.shadowOffset = CGSize(width: 0, height: 1)
        [rail, buffer, progress, thumb].forEach {
            $0.isUserInteractionEnabled = false
            addSubview($0)
        }
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        addGestureRecognizer(pan)
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.require(toFail: pan)
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = max(1, bounds.width)
        let railHeight: CGFloat = 5
        let y = (bounds.height - railHeight) / 2
        let played = CGFloat(max(0, min(1, value)))
        let buffered = CGFloat(max(0, min(1, bufferedValue)))
        rail.frame = CGRect(x: 0, y: y, width: width, height: railHeight)
        rail.layer.cornerRadius = railHeight / 2
        buffer.frame = CGRect(x: 0, y: y, width: width * buffered, height: railHeight)
        buffer.layer.cornerRadius = railHeight / 2
        progress.frame = CGRect(x: 0, y: y, width: width * played, height: railHeight)
        progress.layer.cornerRadius = railHeight / 2
        let diameter: CGFloat = 16
        thumb.frame = CGRect(
            x: max(0, min(width - diameter, width * played - diameter / 2)),
            y: (bounds.height - diameter) / 2,
            width: diameter,
            height: diameter
        )
        thumb.layer.cornerRadius = diameter / 2
    }

    private func setValue(from location: CGPoint) -> Double {
        let next = max(0.0, min(1.0, Double(location.x / max(1, bounds.width))))
        value = next
        return next
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        let next = setValue(from: gesture.location(in: self))
        switch gesture.state {
        case .began:
            onBegan?()
            onChanged?(next)
            UIView.animate(withDuration: 0.14) {
                self.thumb.transform = CGAffineTransform(scaleX: 1.3, y: 1.3)
            }
        case .changed:
            onChanged?(next)
        case .ended, .cancelled, .failed:
            UIView.animate(withDuration: 0.14) {
                self.thumb.transform = .identity
            }
            onEnded?(next)
        default:
            break
        }
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        let next = setValue(from: gesture.location(in: self))
        onBegan?()
        onChanged?(next)
        onEnded?(next)
    }
}
