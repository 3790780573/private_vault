import Foundation
import Flutter
import UIKit
import UniformTypeIdentifiers
private enum VaultViewerFailure: Error { case badArguments, unsupported, noPresenter }
final class VaultDataChannel {
    private static var shared: VaultDataChannel?
    private let channel: FlutterMethodChannel
    private let messenger: FlutterBinaryMessenger
    private let root: URL
    private let store: VaultEncryptedIndexStore
    private let files: VaultFileStore
    private static let maximumIndexBytes = 64 * 1024 * 1024
    static func register(messenger: FlutterBinaryMessenger) {
        shared = VaultDataChannel(messenger: messenger)
    }
    private init(messenger: FlutterBinaryMessenger) {
        let fm = FileManager.default
        let base = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? fm.temporaryDirectory
        root = base.appendingPathComponent("PrivateVault", isDirectory: true)
        store = VaultEncryptedIndexStore(root: root)
        files = VaultFileStore(root: root)
        self.messenger = messenger
        channel = FlutterMethodChannel(name: "private_vault/data", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            self?.handle(call, result)
        }
    }
    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        do {
            guard let material = VaultSessionStore.shared.currentMaterial() else { throw VaultIndexStoreError.missingKey }
            switch call.method {
            case "library.load":
                result(try decode(try store.loadLibrary(material: material)))
            case "library.save":
                try store.saveLibrary(json: try jsonData(call.arguments), material: material)
                result(nil)
            case "trash.load":
                result(try decode(try store.loadTrash(material: material)))
            case "trash.save":
                try store.saveTrash(json: try jsonData(call.arguments), material: material)
                result(nil)
            case "viewer.open":
                try openViewer(call.arguments, material: material, result: result)
            default:
                result(FlutterMethodNotImplemented)
            }
        } catch {
            result(mapError(error))
        }
    }
    private func jsonData(_ arguments: Any?) throws -> Data {
        let args = arguments as? [String: Any]
        guard let text = args?["json"] as? String else { throw VaultIndexStoreError.malformed }
        let data = Data(text.utf8)
        guard !data.isEmpty, data.count <= Self.maximumIndexBytes else {
            throw VaultIndexStoreError.malformed
        }
        return data
    }
    private func decode(_ data: Data?) throws -> String? {
        guard let data = data else { return nil }
        guard data.count <= Self.maximumIndexBytes, let text = String(data: data, encoding: .utf8) else { throw VaultIndexStoreError.malformed }
        return text
    }
    private func openViewer(_ arguments: Any?, material: VaultKeyMaterial, result: @escaping FlutterResult) throws {
        let args = (arguments as? [String: Any]) ?? [:]
        guard let itemId = args["itemId"] as? String,
              let fileId = VaultImportCoordinator.fileId(forItemId: itemId),
              let blobId = args["blobId"] as? String,
              let uti = args["uti"] as? String,
              let shaHex = args["sha256"] as? String,
              let sha = Self.hexData(shaHex),
              let epoch = args["keyEpoch"] as? NSNumber,
              let displayName = args["displayName"] as? String,
              let category = args["category"] as? String else {
            throw VaultViewerFailure.badArguments
        }
        let nameExtension = (displayName as NSString).pathExtension
        let preferredExtension = nameExtension.isEmpty
            ? (UTType(uti)?.preferredFilenameExtension ?? "")
            : nameExtension
        let temporary = try files.decryptToTemporary(
            blobId: blobId,
            dek: material.dek,
            vaultId: material.vaultId,
            expectedFileId: fileId,
            expectedKeyEpoch: epoch.uint32Value,
            expectedPlaintextSHA256: sha,
            fileExtension: preferredExtension
        )
        var fileSize = (args["sizeBytes"] as? NSNumber)?.int64Value ?? 0
        if fileSize <= 0 {
            let attributes = try? FileManager.default.attributesOfItem(atPath: temporary.path)
            fileSize = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        }
        let metadata = VaultViewerMetadata(
            displayName: displayName,
            uti: uti,
            sizeBytes: fileSize > 0 ? fileSize : nil,
            importedAtUtcMs: (args["importedAtUtcMs"] as? NSNumber)?.int64Value
        )
        let isFavorite = (args["isFavorite"] as? NSNumber)?.boolValue ?? false
        let viewer: UIViewController
        if category == "video" {
            viewer = VaultVideoViewerController(
                fileURL: temporary,
                metadata: metadata,
                onClose: { background in result(background) },
                eventMessenger: messenger,
                isFavorite: isFavorite
            )
        } else if category == "photo" {
            viewer = VaultImageViewerController(
                fileURL: temporary,
                metadata: metadata,
                onClose: { background in result(background) },
                eventMessenger: messenger,
                isFavorite: isFavorite
            )
        } else if category == "file" {
            let type = UTType(uti)
            let kind: VaultReadOnlyDocumentKind
            if type?.conforms(to: .pdf) == true {
                kind = .pdf
            } else if type?.conforms(to: .text) == true {
                kind = .text
            } else { try? FileManager.default.removeItem(at: temporary); throw VaultViewerFailure.unsupported }
            viewer = VaultDocumentViewerController(
                fileURL: temporary,
                displayTitle: displayName,
                kind: kind,
                metadata: metadata,
                onClose: { background in result(background) },
                eventMessenger: messenger,
                isFavorite: isFavorite
            )
        } else { try? FileManager.default.removeItem(at: temporary); throw VaultViewerFailure.unsupported }
        guard let presenter = topViewController() else {
            try? FileManager.default.removeItem(at: temporary)
            throw VaultViewerFailure.noPresenter
        }
        viewer.modalPresentationStyle = .fullScreen
        presenter.present(viewer, animated: true)
    }
    private static func hexData(_ hex: String) -> Data? {
        guard hex.count % 2 == 0 else { return nil }
        var data = Data(capacity: hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(String(hex[index..<next]), radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }
    private func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
    private func mapError(_ error: Error) -> FlutterError {
        if let error = error as? VaultViewerFailure {
            let code = switch error {
            case .badArguments: "viewer_bad_arguments"
            case .unsupported: "viewer_unsupported"
            case .noPresenter: "viewer_no_presenter"
            }
            return FlutterError(code: code, message: "Viewer unavailable", details: nil)
        }
        if let error = error as? VaultIndexStoreError {
            switch error {
            case .missingKey:
                return FlutterError(code: "not_unlocked", message: "Session is locked", details: nil)
            case .integrityFailure:
                return FlutterError(code: "integrity_error", message: "Index integrity failure", details: nil)
            default:
                return FlutterError(code: "index_error", message: "Index operation failed", details: nil)
            }
        }
        return FlutterError(code: "data_error", message: "Data operation failed", details: nil)
    }
}
