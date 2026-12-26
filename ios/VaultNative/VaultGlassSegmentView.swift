import Flutter
import UIKit

final class VaultGlassSegmentView: NSObject, FlutterPlatformView {
    private let control: UISegmentedControl
    private let container: UIVisualEffectView
    private let channel: FlutterMethodChannel

    init(
        frame: CGRect,
        viewIdentifier viewId: Int64,
        arguments args: Any?,
        messenger: FlutterBinaryMessenger,
        channelName: String
    ) {
        let channel = FlutterMethodChannel(
            name: "\(channelName)/\(viewId)",
            binaryMessenger: messenger
        )
        self.channel = channel
        var items: [String] = []
        var selected = 0
        if let values = args as? [String: Any] {
            if let labels = values["labels"] as? [String] {
                items = labels
            }
            if let index = values["selected"] as? NSNumber {
                selected = max(0, min(items.count - 1, index.intValue))
            }
        }
        let control = UISegmentedControl(items: items.isEmpty ? [" "] : items)
        control.selectedSegmentIndex = selected
        control.apportionsSegmentWidthsByContent = true
        control.frame = CGRect(x: 0, y: 0, width: max(frame.width, 300), height: 34)
        control.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        self.control = control
        let container = UIVisualEffectView(effect: VaultViewerGlassMaterial.effect())
        container.layer.cornerRadius = 17
        container.layer.cornerCurve = .continuous
        container.clipsToBounds = true
        container.layer.borderWidth = 0.6
        container.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        container.frame = CGRect(x: 0, y: 0, width: max(frame.width, 300), height: 34)
        container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        control.frame = container.contentView.bounds
        control.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.contentView.addSubview(control)
        self.container = container
        super.init()
        control.addTarget(self, action: #selector(valueChanged), for: .valueChanged)
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self = self else {
                result(FlutterMethodNotImplemented)
                return
            }
            if call.method == "setSelected" {
                if let index = (call.arguments as? NSNumber)?.intValue,
                   index >= 0, index < self.control.numberOfSegments {
                    self.control.selectedSegmentIndex = index
                }
                result(nil)
            } else {
                result(FlutterMethodNotImplemented)
            }
        }
    }

    func view() -> UIView {
        container
    }

    @objc private func valueChanged() {
        channel.invokeMethod("changed", arguments: control.selectedSegmentIndex)
    }
}

final class VaultGlassSegmentFactory: NSObject, FlutterPlatformViewFactory {
    private let messenger: FlutterBinaryMessenger

    init(messenger: FlutterBinaryMessenger) {
        self.messenger = messenger
        super.init()
    }

    func create(
        withFrame frame: CGRect,
        viewIdentifier viewId: Int64,
        arguments args: Any?
    ) -> FlutterPlatformView {
        VaultGlassSegmentView(
            frame: frame,
            viewIdentifier: viewId,
            arguments: args,
            messenger: messenger,
            channelName: "private_vault/glass_segment"
        )
    }

    func createArgsCodec() -> FlutterMessageCodec & FlutterStandardMessageCodec {
        FlutterStandardMessageCodec.sharedInstance()
    }
}
