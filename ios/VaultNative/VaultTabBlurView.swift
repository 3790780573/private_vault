import Flutter
import UIKit

final class VaultTabBlurView: NSObject, FlutterPlatformView {
    private let blurView: UIVisualEffectView

    init(frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) {
        blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
        blurView.frame = CGRect(x: 0, y: 0, width: max(frame.width, 360), height: max(frame.height, 6))
        blurView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        super.init()
    }

    func view() -> UIView {
        blurView
    }
}

final class VaultTabBlurFactory: NSObject, FlutterPlatformViewFactory {
    func create(
        withFrame frame: CGRect,
        viewIdentifier viewId: Int64,
        arguments args: Any?
    ) -> FlutterPlatformView {
        VaultTabBlurView(frame: frame, viewIdentifier: viewId, arguments: args)
    }

    func createArgsCodec() -> FlutterMessageCodec & FlutterStandardMessageCodec {
        FlutterStandardMessageCodec.sharedInstance()
    }
}
