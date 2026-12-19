import Flutter
import UIKit

final class VaultContextMenuController: NSObject {
    private let channel: FlutterMethodChannel

    init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "private_vault/context_menu", binaryMessenger: messenger)
        super.init()
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self = self else {
                result(FlutterMethodNotImplemented)
                return
            }
            if call.method == "show" {
                self.show(call.arguments, result: result)
            } else {
                result(FlutterMethodNotImplemented)
            }
        }
    }

    private func show(_ arguments: Any?, result: @escaping FlutterResult) {
        guard let args = arguments as? [String: Any],
              let x = (args["x"] as? NSNumber)?.doubleValue,
              let y = (args["y"] as? NSNumber)?.doubleValue,
              let rawItems = args["items"] as? [[String: Any]] else {
            result(FlutterError(code: "bad_arguments", message: "Invalid menu request", details: nil))
            return
        }
        let items: [VaultContextMenuItem] = rawItems.map {
            VaultContextMenuItem(
                id: $0["id"] as? String ?? "",
                label: $0["label"] as? String ?? "",
                destructive: ($0["destructive"] as? Bool) ?? false
            )
        }.filter { !$0.id.isEmpty }
        guard !items.isEmpty, let presenter = Self.topViewController() else {
            result(nil)
            return
        }
        DispatchQueue.main.async {
            let host = VaultContextMenuHostController(
                items: items,
                anchor: CGPoint(x: x, y: y),
                onSelect: { id in
                    result(id)
                },
                onCancel: {
                    result(nil)
                }
            )
            presenter.present(host, animated: false)
        }
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}

private struct VaultContextMenuItem {
    let id: String
    let label: String
    let destructive: Bool
}

private final class VaultContextMenuHostController: UIViewController {
    private let items: [VaultContextMenuItem]
    private let anchor: CGPoint
    private let onSelect: (String) -> Void
    private let onCancel: () -> Void
    private let backdrop = UIControl()
    private let menuView = UIVisualEffectView(effect: VaultViewerGlassMaterial.effect())
    private var buttons: [UIButton] = []

    init(items: [VaultContextMenuItem], anchor: CGPoint, onSelect: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.items = items
        self.anchor = anchor
        self.onSelect = onSelect
        self.onCancel = onCancel
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        backdrop.frame = view.bounds
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backdrop.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        view.addSubview(backdrop)

        menuView.layer.cornerRadius = 24
        menuView.layer.cornerCurve = .continuous
        menuView.clipsToBounds = true
        menuView.layer.borderWidth = 0.6
        menuView.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        view.addSubview(menuView)

        let rowHeight: CGFloat = 44
        let width: CGFloat = 232
        let height = CGFloat(items.count) * rowHeight
        let safeTop = view.safeAreaInsets.top + 8
        let safeBottom = view.safeAreaInsets.bottom + 8
        var x = anchor.x - width / 2
        var y = anchor.y + 12
        x = max(12, min(view.bounds.width - width - 12, x))
        if y + height > view.bounds.height - safeBottom {
            y = anchor.y - height - 12
        }
        y = max(safeTop, y)
        menuView.frame = CGRect(x: x, y: y, width: width, height: height)

        for (index, item) in items.enumerated() {
            let button = UIButton(type: .system)
            button.tag = index
            button.setTitle(item.label, for: .normal)
            button.setTitleColor(item.destructive ? .systemRed : .white, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
            button.contentHorizontalAlignment = .center
            button.frame = CGRect(x: 0, y: CGFloat(index) * rowHeight, width: width, height: rowHeight)
            button.addTarget(self, action: #selector(itemTapped(_:)), for: .touchUpInside)
            button.addTarget(self, action: #selector(pressDown(_:)), for: .touchDown)
            button.addTarget(self, action: #selector(pressUp(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])
            menuView.contentView.addSubview(button)
            buttons.append(button)
        }
    }

    @objc private func itemTapped(_ sender: UIButton) {
        let item = items[sender.tag]
        dismiss(animated: false) { [weak self] in self?.onSelect(item.id) }
    }

    @objc private func cancelTapped() {
        dismiss(animated: false) { [weak self] in self?.onCancel() }
    }

    @objc private func pressDown(_ sender: UIButton) {
        UIView.animate(withDuration: 0.12) {
            sender.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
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
