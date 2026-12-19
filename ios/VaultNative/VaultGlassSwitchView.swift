import Flutter
import UIKit

final class VaultGlassSwitchView: NSObject, FlutterPlatformView {
    private let toggle = UISwitch()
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
        super.init()
        if let values = args as? [String: Any],
           let initial = values["value"] as? NSNumber {
            toggle.setOn(initial.boolValue, animated: false)
        }
        toggle.frame = CGRect(x: 0, y: 0, width: 51, height: 31)
        toggle.addTarget(self, action: #selector(valueChanged), for: .valueChanged)
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self = self else {
                result(FlutterMethodNotImplemented)
                return
            }
            if call.method == "setValue" {
                self.toggle.setOn((call.arguments as? Bool) ?? false, animated: true)
                result(nil)
            } else {
                result(FlutterMethodNotImplemented)
            }
        }
    }

    func view() -> UIView {
        toggle
    }

    @objc private func valueChanged() {
        channel.invokeMethod("changed", arguments: toggle.isOn)
    }
}

final class VaultGlassSwitchFactory: NSObject, FlutterPlatformViewFactory {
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
        VaultGlassSwitchView(
            frame: frame,
            viewIdentifier: viewId,
            arguments: args,
            messenger: messenger,
            channelName: "private_vault/glass_switch"
        )
    }

    func createArgsCodec() -> FlutterMessageCodec & FlutterStandardMessageCodec {
        FlutterStandardMessageCodec.sharedInstance()
    }
}
