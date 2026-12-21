import Foundation
import Flutter
import UIKit
import UniformTypeIdentifiers
import Photos
import PhotosUI
final class VaultImportChannel {
    private static var shared: VaultImportChannel?
    private let channel: FlutterMethodChannel
    private let root: URL
    private let coordinator: VaultImportCoordinator
    private var photosPicker: VaultPhotosPicker?
    private var documentPicker: VaultDocumentPicker?
    private var pending: FlutterResult?
    static func register(messenger: FlutterBinaryMessenger) {
        shared = VaultImportChannel(messenger: messenger)
    }
    private init(messenger: FlutterBinaryMessenger) {
        let fm = FileManager.default
        let base = (try? fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? fm.temporaryDirectory
        root = base.appendingPathComponent("PrivateVault", isDirectory: true)
        coordinator = VaultImportCoordinator(root: root)
        channel = FlutterMethodChannel(name: "private_vault/import", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            self?.handle(call, result)
        }
    }
    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        let args = (call.arguments as? [String: Any]) ?? [:]
        guard VaultSessionStore.shared.currentMaterial() != nil else {
            result(FlutterError(code: "not_unlocked", message: "Session is locked", details: nil))
            return
        }
        guard pending == nil else {
            result(FlutterError(code: "import_busy", message: "Import already active", details: nil))
            return
        }
        if call.method == "import.deleteOriginals" {
            deleteOriginals(call, result)
            return
        }
        guard let presenter = topViewController() else {
            result(FlutterError(code: "picker_unavailable", message: "No presenter", details: nil))
            return
        }
        pending = result
        switch call.method {
        case "import.pickPhotos":
            let kind = args["kind"] as? String ?? "both"
            let filter: PHPickerFilter
            switch kind {
            case "photo":
                filter = .images
            case "video":
                filter = .videos
            default:
                filter = PHPickerFilter.any(of: [.images, .videos])
            }
            let picker = VaultPhotosPicker(
                stagingDirectory: root.appendingPathComponent("staging/picked", isDirectory: true),
                filter: filter
            )
            photosPicker = picker
            picker.onPicked = { [weak self] (files: [VaultPickedPhotoFile]) in self?.finishPhotos(files) }
            picker.onFailed = { [weak self] (_: Error) in self?.fail("import_failed") }
            presentPicker(picker.makeController(), from: presenter)
        case "import.pickFiles":
            let picker = VaultDocumentPicker(stagingDirectory: root.appendingPathComponent("staging/picked", isDirectory: true))
            documentPicker = picker
            picker.onPicked = { [weak self] (files: [VaultPickedDocumentFile]) in self?.finishDocuments(files) }
            picker.onFailed = { [weak self] (_: Error) in self?.fail("import_failed") }
            presentPicker(picker.makeController(darkMode: args["darkMode"] as? Bool), from: presenter)
        default:
            fail("unsupported")
        }
    }
    private func finishPhotos(_ files: [VaultPickedPhotoFile]) {
        guard pending != nil else { return }
        guard let material = VaultSessionStore.shared.currentMaterial() else { return fail("not_unlocked") }
        VaultProgressOverlay.shared.show(text: "正在导入…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let batch = files.first?.url.deletingLastPathComponent()
            var output = [[String: Any]]()
            var failed = false
            for (index, file) in files.enumerated() {
                autoreleasepool {
                    do {
                        let isVideo = UTType(file.typeIdentifier)?.conforms(to: .movie) == true
                        let imported = try self.coordinator.importFile(
                            sourceURL: file.url,
                            displayName: file.url.lastPathComponent,
                            uti: file.typeIdentifier,
                            material: material,
                            nowMs: Int64(Date().timeIntervalSince1970 * 1000)
                        )
                        output.append(self.payload(imported, category: isVideo ? "video" : "photo", assetIdentifier: file.assetIdentifier))
                    } catch {
                        failed = true
                    }
                    let percent = Int((Double(index + 1) / Double(max(1, files.count))) * 100)
                    VaultProgressOverlay.shared.update(percent: percent)
                }
                if failed { break }
            }
            if let batch = batch { try? FileManager.default.removeItem(at: batch) }
            DispatchQueue.main.async {
                VaultProgressOverlay.shared.hide()
                if failed || output.count != files.count {
                    self.fail("import_failed")
                } else {
                    self.succeed(output)
                }
            }
        }
    }
    private func finishDocuments(_ files: [VaultPickedDocumentFile]) {
        guard pending != nil else { return }
        guard let material = VaultSessionStore.shared.currentMaterial() else { return fail("not_unlocked") }
        VaultProgressOverlay.shared.show(text: "正在导入…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let batch = files.first?.url.deletingLastPathComponent()
            var output = [[String: Any]]()
            var failed = false
            for (index, file) in files.enumerated() {
                autoreleasepool {
                    do {
                        let imported = try self.coordinator.importFile(
                            sourceURL: file.url,
                            displayName: file.originalName,
                            uti: file.typeIdentifier,
                            material: material,
                            nowMs: Int64(Date().timeIntervalSince1970 * 1000)
                        )
                        output.append(self.payload(imported, category: "file"))
                    } catch {
                        failed = true
                    }
                    let percent = Int((Double(index + 1) / Double(max(1, files.count))) * 100)
                    VaultProgressOverlay.shared.update(percent: percent)
                }
                if failed { break }
            }
            if let batch = batch { try? FileManager.default.removeItem(at: batch) }
            DispatchQueue.main.async {
                VaultProgressOverlay.shared.hide()
                if failed || output.count != files.count {
                    self.fail("import_failed")
                } else {
                    self.succeed(output)
                }
            }
        }
    }
    private func payload(_ imported: VaultImportedObject, category: String, assetIdentifier: String? = nil) -> [String: Any] {
        let digest = imported.plaintextSHA256.map { String(format: "%02x", $0) }.joined()
        return [
            "id": imported.itemId,
            "category": category,
            "blobId": imported.blobId,
            "displayName": imported.displayName,
            "uti": imported.uti,
            "sizeBytes": NSNumber(value: imported.sizeBytes),
            "plaintextSha256": digest,
            "keyEpoch": NSNumber(value: imported.keyEpoch),
            "importedAtUtcMs": NSNumber(value: imported.importedAtUtcMs),
            "thumbnailBlobId": imported.thumbnailBlobId ?? NSNull(),
            "assetIdentifier": assetIdentifier ?? NSNull()
        ]
    }
    private func deleteOriginals(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        guard let args = call.arguments as? [String: Any],
              let identifiers = args["assetIdentifiers"] as? [String] else {
            result(FlutterError(code: "import_bad_arguments", message: "Invalid delete request", details: nil))
            return
        }
        if identifiers.isEmpty { result(["deleted": 0]); return }
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async {
                    result(FlutterError(code: "photo_access_denied", message: "Photos access denied", details: nil))
                }
                return
            }
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.deleteAssets(assets)
            }) { success, _ in
                DispatchQueue.main.async {
                    if success {
                        result(["deleted": identifiers.count])
                    } else {
                        result(FlutterError(code: "original_delete_failed", message: "Could not delete originals", details: nil))
                    }
                }
            }
        }
    }
    private func succeed(_ files: [[String: Any]]) {
        let result = pending
        pending = nil
        photosPicker = nil
        documentPicker = nil
        result?(files)
    }
    private func fail(_ code: String) {
        let result = pending
        pending = nil
        photosPicker = nil
        documentPicker = nil
        result?(FlutterError(code: code, message: "Import failed", details: nil))
    }

    private func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    private func presentPicker(_ controller: UIViewController, from fallback: UIViewController) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self = self else { return }
            guard self.pending != nil,
                  VaultSessionStore.shared.currentMaterial() != nil,
                  UIApplication.shared.applicationState == .active else {
                self.fail("picker_unavailable")
                return
            }
            let top = self.topViewController() ?? fallback
            guard top.viewIfLoaded?.window != nil,
                  !top.isBeingPresented, !top.isBeingDismissed,
                  top.presentedViewController == nil else {
                self.fail("picker_unavailable")
                return
            }
            top.present(controller, animated: true)
        }
    }
}
