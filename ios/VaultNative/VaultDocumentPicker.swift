import Foundation
import UIKit
import UniformTypeIdentifiers

struct VaultPickedDocumentFile {
    let url: URL
    let originalName: String
    let typeIdentifier: String
}

final class VaultDocumentPicker: NSObject, UIDocumentPickerDelegate {
    var onPicked: (([VaultPickedDocumentFile]) -> Void)?
    var onFailed: ((Error) -> Void)?
    private let stagingDirectory: URL

    init(stagingDirectory: URL) {
        self.stagingDirectory = stagingDirectory
        super.init()
    }

    func makeController(darkMode: Bool? = nil) -> UIDocumentPickerViewController {
        let types: [UTType] = [.pdf, .plainText, .text, .image, .data]
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: types,
            asCopy: true
        )
        picker.delegate = self
        picker.allowsMultipleSelection = true
        picker.shouldShowFileExtensions = true
        if let darkMode = darkMode {
            picker.overrideUserInterfaceStyle = darkMode ? .dark : .light
        }
        picker.view.backgroundColor = .systemBackground
        return picker
    }

    func documentPicker(
        _ controller: UIDocumentPickerViewController,
        didPickDocumentsAt urls: [URL]
    ) {
        controller.dismiss(animated: true)
        guard !urls.isEmpty else {
            onPicked?([])
            return
        }
        let fm = FileManager.default
        let batch = stagingDirectory.appendingPathComponent("file-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: batch, withIntermediateDirectories: true)
            var result = [VaultPickedDocumentFile]()
            for (index, source) in urls.enumerated() {
                let scoped = source.startAccessingSecurityScopedResource()
                defer { if scoped { source.stopAccessingSecurityScopedResource() } }
                let suffix = source.pathExtension.isEmpty ? "data" : source.pathExtension
                let destination = batch.appendingPathComponent("item-\(index).\(suffix)")
                try fm.copyItem(at: source, to: destination)
                let type = (try? source.resourceValues(forKeys: [.contentTypeKey]))?.contentType?
                    .identifier ?? UTType.data.identifier
                result.append(VaultPickedDocumentFile(
                    url: destination,
                    originalName: source.lastPathComponent,
                    typeIdentifier: type
                ))
            }
            onPicked?(result)
        } catch {
            try? fm.removeItem(at: batch)
            onFailed?(error)
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        controller.dismiss(animated: true)
        onPicked?([])
    }
}
