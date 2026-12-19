import Flutter
import SwiftUI
import UIKit

@available(iOS 26.0, *)
private struct VaultGlassSurface: View {
    let kind: String

    var body: some View {
        let shape: AnyShape = switch kind {
        case "card": AnyShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        case "circle": AnyShape(Circle())
        default: AnyShape(Capsule())
        }
        let rim = kind == "card" ? Color.white.opacity(0.10) : Color.white.opacity(0.16)
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glassEffect(.regular.interactive(), in: shape)
            .overlay(shape.stroke(rim, lineWidth: 0.8))
    }
}

private final class VaultGlassHostView: UIView {
    weak var hostedView: UIView?

    override func layoutSubviews() {
        super.layoutSubviews()
        hostedView?.frame = bounds
    }
}

final class VaultLiquidGlassView: NSObject, FlutterPlatformView {
    private let root = VaultGlassHostView()
    private let kind: String
    private var host: UIHostingController<AnyView>?

    init(frame: CGRect, kind: String) {
        self.kind = kind
        super.init()
        root.frame = frame
        root.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        root.backgroundColor = .clear
        root.clipsToBounds = true
        root.isUserInteractionEnabled = false
        if #available(iOS 26.0, *) {
            let controller = UIHostingController<AnyView>(
                rootView: AnyView(VaultGlassSurface(kind: kind))
            )
            controller.safeAreaRegions = []
            controller.view.backgroundColor = .clear
            controller.view.frame = root.bounds
            controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            root.addSubview(controller.view)
            root.hostedView = controller.view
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
    private let kind: String

    init(kind: String) {
        self.kind = kind
        super.init()
    }

    func create(
        withFrame frame: CGRect,
        viewIdentifier viewId: Int64,
        arguments args: Any?
    ) -> FlutterPlatformView {
        VaultLiquidGlassView(frame: frame, kind: kind)
    }

    func createArgsCodec() -> FlutterMessageCodec & FlutterStandardMessageCodec {
        FlutterStandardMessageCodec.sharedInstance()
    }
}
