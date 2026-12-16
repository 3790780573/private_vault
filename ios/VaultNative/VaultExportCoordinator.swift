import Foundation
import UIKit

final class VaultExportCoordinator: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    static let shared = VaultExportCoordinator()
    private var completion: ((Bool) -> Void)?

    func exportToFiles(
        backupURL: URL,
        from presenter: UIViewController,
        completion: @escaping (Bool) -> Void
    ) {
        self.completion = completion
        let picker = UIDocumentPickerViewController(forExporting: [backupURL], asCopy: true)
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
        finish(true)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        finish(false)
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        finish(false)
    }

    private func finish(_ completed: Bool) {
        let callback = completion
        completion = nil
        callback?(completed)
    }
}
