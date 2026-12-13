import UIKit
import UniformTypeIdentifiers

/// Moves sealed backup files in and out of the app, only through system
/// sheets the user drives: the share sheet to keep one, the Files picker to
/// bring one back. Nothing is sent anywhere by ScrollVow itself.
@MainActor
enum BackupFiles {
    /// Offers `file` through the share sheet. `true` if the user completed
    /// an action with it (saved it to Files, for example).
    static func share(_ file: Data, named name: String) async -> Bool {
        guard let presenter = ActivityPickerPresenter.topViewController() else { return false }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try file.write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            return false
        }
        return await withCheckedContinuation { continuation in
            let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            controller.popoverPresentationController?.sourceView = presenter.view
            controller.popoverPresentationController?.sourceRect = CGRect(
                x: presenter.view.bounds.midX,
                y: presenter.view.bounds.midY,
                width: 1,
                height: 1
            )
            controller.completionWithItemsHandler = { _, completed, _, _ in
                try? FileManager.default.removeItem(at: url)
                continuation.resume(returning: completed)
            }
            presenter.present(controller, animated: true)
        }
    }

    /// Lets the user pick a file in Files. `nil` if they cancelled, or the
    /// file is too large or unreadable.
    static func pick() async -> Data? {
        guard let presenter = ActivityPickerPresenter.topViewController() else { return nil }
        let urls: [URL] = await withCheckedContinuation { continuation in
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: true)
            picker.allowsMultipleSelection = false
            let delegate = PickerDelegate(continuation: continuation)
            picker.delegate = delegate
            // The picker holds its delegate weakly; keep it alive with it.
            objc_setAssociatedObject(picker, &PickerDelegate.key, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            presenter.present(picker, animated: true)
        }
        guard let url = urls.first else { return nil }
        defer { try? FileManager.default.removeItem(at: url) }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= BackupSeal.maximumFileBytes
        else { return nil }
        return try? Data(contentsOf: url)
    }

    private final class PickerDelegate: NSObject, UIDocumentPickerDelegate {
        static var key: UInt8 = 0
        private var continuation: CheckedContinuation<[URL], Never>?

        init(continuation: CheckedContinuation<[URL], Never>) {
            self.continuation = continuation
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            continuation?.resume(returning: urls)
            continuation = nil
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            continuation?.resume(returning: [])
            continuation = nil
        }
    }
}
