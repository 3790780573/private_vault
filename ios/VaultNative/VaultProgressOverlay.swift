import UIKit

/// Native circular progress overlay (UIVisualEffectView + CAShapeLayer ring).
/// iOS 26 uses UIGlassEffect via VaultViewerGlassMaterial, older iOS falls back to UIBlurEffect.
final class VaultProgressOverlay {
    static let shared = VaultProgressOverlay()

    private var container: UIView?
    private var label: UILabel?
    private var progressRing: CAShapeLayer?

    private init() {}

    func show(text: String) {
        DispatchQueue.main.async {
            guard self.container == nil,
                  let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
                  let window = scene.windows.first(where: { $0.isKeyWindow }) else { return }

            let container = UIView(frame: window.bounds)
            container.backgroundColor = UIColor.black.withAlphaComponent(0.18)

            let card = UIVisualEffectView(effect: VaultViewerGlassMaterial.effect())
            card.layer.cornerRadius = 26
            card.layer.cornerCurve = .continuous
            card.clipsToBounds = true
            card.layer.borderWidth = 0.6
            card.layer.borderColor = UIColor.white.withAlphaComponent(0.24).cgColor
            card.frame = CGRect(x: 0, y: 0, width: 168, height: 150)
            card.center = container.center

            let ringCenter = CGPoint(x: 84, y: 62)
            let radius: CGFloat = 36

            let track = CAShapeLayer()
            track.path = UIBezierPath(arcCenter: ringCenter, radius: radius, startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true).cgPath
            track.lineWidth = 6
            track.strokeColor = UIColor.white.withAlphaComponent(0.24).cgColor
            track.fillColor = UIColor.clear.cgColor
            track.lineCap = .round
            card.contentView.layer.addSublayer(track)

            let ring = CAShapeLayer()
            ring.path = track.path
            ring.lineWidth = 6
            ring.strokeColor = UIColor.white.cgColor
            ring.fillColor = UIColor.clear.cgColor
            ring.lineCap = .round
            ring.strokeEnd = 0
            card.contentView.layer.addSublayer(ring)

            let label = UILabel(frame: CGRect(x: 12, y: 94, width: 144, height: 44))
            label.text = text
            label.textColor = .white
            label.textAlignment = .center
            label.font = .monospacedDigitSystemFont(ofSize: 17, weight: .semibold)
            card.contentView.addSubview(label)

            container.addSubview(card)
            window.addSubview(container)
            self.container = container
            self.label = label
            self.progressRing = ring
        }
    }

    func update(percent: Int) {
        DispatchQueue.main.async {
            let value = max(0, min(100, percent))
            self.label?.text = "\(value)%"
            self.progressRing?.strokeEnd = CGFloat(value) / 100.0
        }
    }

    func hide() {
        DispatchQueue.main.async {
            self.container?.removeFromSuperview()
            self.container = nil
            self.label = nil
            self.progressRing = nil
        }
    }
}
