import FamilyControls
import SwiftUI
import UIKit

/// Presents Apple's `FamilyActivityPicker`.
///
/// The picker is the only way ScrollVow learns what to block. Installed apps
/// are never enumerated, bundle identifiers are never hard-coded, and the
/// tokens the picker returns stay opaque.
@MainActor
final class ActivityPickerPresenter: NSObject, UIAdaptivePresentationControllerDelegate {
    private var continuation: CheckedContinuation<FamilyActivitySelection?, Never>?
    private weak var hostController: UIViewController?

    /// Returns the confirmed selection, or `nil` when the user cancelled.
    func present(initial: FamilyActivitySelection) async -> FamilyActivitySelection? {
        guard continuation == nil, let presenter = ActivityPickerPresenter.topViewController() else {
            return nil
        }

        return await withCheckedContinuation { continuation in
            self.continuation = continuation

            let model = PickerModel(selection: initial)
            let sheet = PickerSheet(
                model: model,
                onCancel: { [weak self] in self?.finish(with: nil) },
                onDone: { [weak self] in self?.finish(with: model.selection) }
            )
            let host = UIHostingController(rootView: sheet)
            host.modalPresentationStyle = .pageSheet
            host.presentationController?.delegate = self
            hostController = host
            presenter.present(host, animated: true)
        }
    }

    private func finish(with selection: FamilyActivitySelection?) {
        guard let continuation else { return }
        self.continuation = nil

        if let host = hostController, host.presentingViewController != nil {
            host.dismiss(animated: true) {
                continuation.resume(returning: selection)
            }
        } else {
            continuation.resume(returning: selection)
        }
        hostController = nil
    }

    // Swiping the sheet away counts as cancelling.
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        finish(with: nil)
    }

    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

private final class PickerModel: ObservableObject {
    @Published var selection: FamilyActivitySelection

    init(selection: FamilyActivitySelection) {
        self.selection = selection
    }
}

private struct PickerSheet: View {
    @ObservedObject var model: PickerModel
    let onCancel: () -> Void
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            FamilyActivityPicker(
                headerText: "Choose the apps, categories and websites that pull you away.",
                footerText: "ScrollVow cannot see which apps you choose. Leave out anything you rely on to reach people.",
                selection: $model.selection
            )
            .navigationTitle("What to block")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onDone)
                }
            }
        }
    }
}
