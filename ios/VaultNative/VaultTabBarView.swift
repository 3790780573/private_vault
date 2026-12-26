import Flutter
import UIKit

final class VaultTabBarView: NSObject, FlutterPlatformView {
    private let tabBar: UITabBar
    private let channel: FlutterMethodChannel

    init(
        frame: CGRect,
        viewIdentifier viewId: Int64,
        arguments args: Any?,
        messenger: FlutterBinaryMessenger
    ) {
        let channel = FlutterMethodChannel(
            name: "private_vault/tab_bar/\(viewId)",
            binaryMessenger: messenger
        )
        self.channel = channel

        var items: [UITabBarItem] = []
        var selected = 0
        if let values = args as? [String: Any],
           let rawTabs = values["tabs"] as? [[String: Any]] {
            for (index, raw) in rawTabs.enumerated() {
                let title = raw["title"] as? String ?? ""
                let symbol = raw["symbol"] as? String ?? "circle"
                let selectedSymbol = raw["selectedSymbol"] as? String ?? symbol
                let item = UITabBarItem(
                    title: title,
                    image: UIImage(systemName: symbol),
                    selectedImage: UIImage(systemName: selectedSymbol)
                )
                item.tag = index
                items.append(item)
            }
            if let index = values["selected"] as? NSNumber {
                selected = max(0, min(items.count - 1, index.intValue))
            }
        }

        let tabBar = UITabBar()
        tabBar.items = items
        tabBar.selectedItem = selected < items.count ? items[selected] : nil
        tabBar.isTranslucent = true
        tabBar.frame = CGRect(x: 0, y: 0, width: max(frame.width, 360), height: max(frame.height, 56))
        tabBar.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        self.tabBar = tabBar
        super.init()

        tabBar.delegate = self
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self = self else {
                result(FlutterMethodNotImplemented)
                return
            }
            if call.method == "setSelected" {
                if let index = (call.arguments as? NSNumber)?.intValue,
                   index >= 0, index < self.tabBar.items?.count ?? 0 {
                    self.tabBar.selectedItem = self.tabBar.items?[index]
                }
                result(nil)
            } else {
                result(FlutterMethodNotImplemented)
            }
        }
    }

    func view() -> UIView {
        tabBar
    }
}

extension VaultTabBarView: UITabBarDelegate {
    func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
        channel.invokeMethod("changed", arguments: item.tag)
    }
}

final class VaultTabBarFactory: NSObject, FlutterPlatformViewFactory {
    private let messenger: FlutterBinaryMessenger

    init(messenger: FlutterBinaryMessenger) {
        self.messenger = messenger
    }

    func create(
        withFrame frame: CGRect,
        viewIdentifier viewId: Int64,
        arguments args: Any?
    ) -> FlutterPlatformView {
        VaultTabBarView(
            frame: frame,
            viewIdentifier: viewId,
            arguments: args,
            messenger: messenger
        )
    }

    func createArgsCodec() -> FlutterMessageCodec & FlutterStandardMessageCodec {
        FlutterStandardMessageCodec.sharedInstance()
    }
}
