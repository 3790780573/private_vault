import Flutter
import SwiftUI
import UIKit

@available(iOS 26.0, *)
private struct VaultGlassSurface: View {
    let kind: String

    var body: some View {
        let shape: AnyShape = switch kind {
        case "card": AnyShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        case "circle": AnyShape(Circle())
        default: AnyShape(Capsule())
        }
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glassEffect(.regular, in: shape)
    }
}

final class VaultLiquidGlassView: NSObject, FlutterPlatformView {
    private let root = UIView()
    private var host: UIViewController?

    init(frame: CGRect, arguments: Any?) {
        super.init()
        let params = arguments as? [String: Any] ?? [:]
        let kind = params["kind"] as? String ?? "capsule"
        root.frame = frame
        root.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        root.backgroundColor = .clear
        root.isUserInteractionEnabled = false
        if #available(iOS 26.0, *) {
            let controller = UIHostingController(
                rootView: AnyView(VaultGlassSurface(kind: kind))
            )
            controller.view.backgroundColor = .clear
            controller.view.frame = root.bounds
            controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            root.addSubview(controller.view)
            host = controller
        } else {
            let fallback = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
            fallback.frame = root.bounds
            fallback.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            root.addSubview(fallback)
        }
    }

    func view() -> UIView {
        root
    }
}

final class VaultLiquidGlassViewFactory: NSObject, FlutterPlatformViewFactory {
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
        VaultLiquidGlassView(frame: frame, arguments: args)
    }

    func createArgsCodec() -> FlutterMessageCodec & FlutterStandardMessageCodec {
        FlutterStandardMessageCodec.sharedInstance()
    }
}
