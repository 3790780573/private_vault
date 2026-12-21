import Foundation
import UIKit
import UniformTypeIdentifiers

final class VaultExportCoordinator: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    static let shared = VaultExportCoordinator()
    private var completion: ((Bool) -> Void)?
    private var exportSourceURL: URL?

    func exportToFiles(
        backupURL: URL,
        from presenter: UIViewController,
        completion: @escaping (Bool) -> Void
    ) {
        self.completion = completion
        self.exportSourceURL = backupURL
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.delegate = self
        picker.presentationController?.delegate = self
        presenter.present(picker, animated: true)
    }

    func share(
        backupURL: URL,
        from presenter: UIViewController,
        completion: @escaping (Bool) -> Void
    ) {
        let sheet = UIActivityViewController(activityItems: [backupURL], applicationActivities: nil)
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX,
                y: presenter.view.bounds.midY,
                width: 1,
                height: 1
            )
        }
        sheet.completionWithItemsHandler = { _, completed, _, _ in
            DispatchQueue.main.async { completion(completed) }
        }
        presenter.present(sheet, animated: true)
    }

    func documentPicker(
        _ controller: UIDocumentPickerViewController,
        didPickDocumentsAt urls: [URL]
    ) {
        guard let source = exportSourceURL, let folder = urls.first else {
            finish(false)
            return
        }
        exportSourceURL = nil
        let access = folder.startAccessingSecurityScopedResource()
        let destination = folder.appendingPathComponent(source.lastPathComponent)
        VaultProgressOverlay.shared.show(text: "正在保存…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let fm = FileManager.default
            do {
                try? fm.removeItem(at: destination)
                guard fm.createFile(atPath: destination.path, contents: nil),
                      let input = try? FileHandle(forReadingFrom: source),
                      let output = try? FileHandle(forWritingTo: destination) else {
                    throw NSError(domain: "VaultExport", code: 1)
                }
                defer {
                    try? input.close()
                    try? output.close()
                    if access { folder.stopAccessingSecurityScopedResource() }
                }
                let attributes = try? fm.attributesOfItem(atPath: source.path)
                let total = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
                var copied: Int64 = 0
                while true {
                    let data = try input.read(upToCount: 1_048_576) ?? Data()
                    if data.isEmpty { break }
                    try output.write(contentsOf: data)
                    copied += Int64(data.count)
                    VaultProgressOverlay.shared.update(percent: total > 0 ? Int(copied * 100 / total) : 100)
                }
                VaultProgressOverlay.shared.update(percent: 100)
                VaultProgressOverlay.shared.hide()
                DispatchQueue.main.async { self?.finish(true) }
            } catch {
                VaultProgressOverlay.shared.hide()
                DispatchQueue.main.async { self?.finish(false) }
            }
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        finish(false)
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        finish(false)
    }

    private func finish(_ completed: Bool) {
        exportSourceURL = nil
        let callback = completion
        completion = nil
        callback?(completed)
    }
}
