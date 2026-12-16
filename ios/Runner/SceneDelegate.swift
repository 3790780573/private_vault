import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
    override func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        super.scene(scene, willConnectTo: session, options: connectionOptions)
        guard let controller = window?.rootViewController as? FlutterViewController else { return }
        VaultChannelHandler.register(messenger: controller.binaryMessenger)
        VaultDataChannel.register(messenger: controller.binaryMessenger)
        VaultImportChannel.register(messenger: controller.binaryMessenger)
        VaultBackupChannel.register(messenger: controller.binaryMessenger)
        VaultBackupActionsChannel.register(messenger: controller.binaryMessenger)
        VaultBlobChannel.register(messenger: controller.binaryMessenger)
        VaultBackupImportChannel.register(messenger: controller.binaryMessenger)
        VaultBackupRestoreChannel.register(messenger: controller.binaryMessenger)
        VaultRekeyChannel.register(messenger: controller.binaryMessenger)
        VaultPrivacyNoticeChannel.register(messenger: controller.binaryMessenger)
    }
}
