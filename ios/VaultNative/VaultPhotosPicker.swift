import Foundation
import Photos
import PhotosUI
import UIKit
import UniformTypeIdentifiers

struct VaultPickedPhotoFile {
    let url: URL
    let assetIdentifier: String?
    let typeIdentifier: String
}

final class VaultPhotosPicker: NSObject, PHPickerViewControllerDelegate {
    var onPicked: (([VaultPickedPhotoFile]) -> Void)?
    var onFailed: ((Error) -> Void)?
    private let stagingDirectory: URL
    private let filter: PHPickerFilter

    init(stagingDirectory: URL, filter: PHPickerFilter) {
        self.stagingDirectory = stagingDirectory
        self.filter = filter
        super.init()
    }

    func makeController() -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = filter
        configuration.selectionLimit = 0
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        return picker
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard !results.isEmpty else {
            onPicked?([])
            return
        }
        let fm = FileManager.default
        let batch = stagingDirectory.appendingPathComponent("pick-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: batch, withIntermediateDirectories: true)
        } catch {
            onFailed?(error)
            return
        }
        load(results: results, index: 0, output: [], batch: batch)
    }

    private func load(
        results: [PHPickerResult],
        index: Int,
        output: [VaultPickedPhotoFile],
        batch: URL
    ) {
        if index == results.count {
            DispatchQueue.main.async { self.onPicked?(output) }
            return
        }
        let result = results[index]
        let provider = result.itemProvider
        let type = provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier)
            ? UTType.movie.identifier
            : UTType.image.identifier
        provider.loadFileRepresentation(forTypeIdentifier: type) { [weak self] url, error in
            guard let self = self else { return }
            guard error == nil, let source = url else {
                try? FileManager.default.removeItem(at: batch)
                DispatchQueue.main.async { self.onFailed?(error ?? self.readError()) }
                return
            }
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }
            let suffix = source.pathExtension.isEmpty ? "data" : source.pathExtension
            let destination = batch.appendingPathComponent("item-\(index).\(suffix)")
            do {
                try FileManager.default.copyItem(at: source, to: destination)
                var next = output
                next.append(VaultPickedPhotoFile(
                    url: destination,
                    assetIdentifier: result.assetIdentifier,
                    typeIdentifier: type
                ))
                self.load(results: results, index: index + 1, output: next, batch: batch)
            } catch {
                try? FileManager.default.removeItem(at: batch)
                DispatchQueue.main.async { self.onFailed?(error) }
            }
        }
    }

    private func readError() -> Error {
        NSError(
            domain: "private_vault.photos",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "无法读取所选照片或视频"]
        )
    }
}
