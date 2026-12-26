import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
    private var startupGuard: VaultBootstrapGuard?
    private var contextMenu: VaultContextMenuController?

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        _ = VaultPrivacyShield.shared
        _ = VaultScreenshotMonitor.shared
        let fm = FileManager.default
        let base = (try? fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? fm.temporaryDirectory
        let guardEngine = VaultBootstrapGuard(
            vaultRoot: base.appendingPathComponent("PrivateVault", isDirectory: true)
        )
        startupGuard = guardEngine
        _ = try? guardEngine.onColdStart()

        GeneratedPluginRegistrant.register(with: self)
        if let registrar = self.registrar(forPlugin: "VaultLiquidGlassView") {
            for kind in ["card", "capsule", "circle"] {
                registrar.register(
                    VaultLiquidGlassViewFactory(kind: kind),
                    withId: "private_vault/liquid_glass_\(kind)"
                )
            }
            registrar.register(
                VaultGlassSwitchFactory(messenger: registrar.messenger()),
                withId: "private_vault/glass_switch"
            )
            registrar.register(
                VaultGlassSegmentFactory(messenger: registrar.messenger()),
                withId: "private_vault/glass_segment"
            )
        }
        if let registrar = self.registrar(forPlugin: "VaultContextMenu") {
            contextMenu = VaultContextMenuController(messenger: registrar.messenger())
        }
        if let registrar = self.registrar(forPlugin: "VaultTabBlur") {
            registrar.register(
                VaultTabBlurFactory(),
                withId: "private_vault/tab_blur"
            )
        }
        if let registrar = self.registrar(forPlugin: "VaultTabBar") {
            registrar.register(
                VaultTabBarFactory(messenger: registrar.messenger()),
                withId: "private_vault/tab_bar"
            )
        }
        if let base = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) {
            try? VaultFileStore(root: base.appendingPathComponent("PrivateVault", isDirectory: true)).purgeTemporaryFiles()
        }
        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }
}
