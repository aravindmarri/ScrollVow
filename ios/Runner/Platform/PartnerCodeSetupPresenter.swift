import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// Shows the partner the secret to add to their authenticator app, as a QR
/// code and as text, and waits until their app produces a matching code.
///
/// The secret is drawn here and nowhere else: it never crosses the bridge,
/// never reaches a log, and is kept only in the Keychain afterwards.
@MainActor
final class PartnerCodeSetupPresenter {
    private var sheet: PartnerCodeSetupController?

    /// Returns the code the partner's app showed, already checked against
    /// [secret], or `nil` when the setup was cancelled.
    func present(secret: Data) async -> String? {
        guard sheet == nil, let presenter = ActivityPickerPresenter.topViewController() else { return nil }
        return await withCheckedContinuation { continuation in
            let controller = PartnerCodeSetupController(secret: secret) { [weak self] code in
                self?.sheet = nil
                continuation.resume(returning: code)
            }
            sheet = controller
            presenter.present(controller, animated: true)
        }
    }
}

@MainActor
private final class PartnerCodeSetupController: UIViewController, UIAdaptivePresentationControllerDelegate,
    UITextFieldDelegate {
    private let secret: Data
    private let completion: (String?) -> Void
    private var finished = false
    private let field = UITextField()
    private let errorLabel = UILabel()

    init(secret: Data, completion: @escaping (String?) -> Void) {
        self.secret = secret
        self.completion = completion
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .pageSheet
        isModalInPresentation = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        presentationController?.delegate = self

        let title = label("Set up partner codes", style: .title2)
        let steps = label(
            "Hand this iPhone to your accountability partner, or show them the screen. "
                + "In their authenticator app (such as Apple Passwords, Google Authenticator or 1Password) "
                + "they add a code by scanning this QR code or typing the key below. "
                + "Then they read you the six-digit code their app shows.",
            style: .body
        )
        let image = UIImageView(image: qrImage())
        image.contentMode = .scaleAspectFit
        image.layer.magnificationFilter = .nearest
        image.isAccessibilityElement = true
        image.accessibilityLabel = "QR code for your partner's authenticator app"
        image.translatesAutoresizingMaskIntoConstraints = false

        let key = label(PartnerCode.grouped(secret), style: .headline)
        key.font = .monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .headline).pointSize, weight: .semibold)
        key.accessibilityLabel = "Setup key: " + PartnerCode.base32(secret).map(String.init).joined(separator: " ")
        let warning = label(
            "Only your partner should keep this key. Once set up, ScrollVow never shows it again.",
            style: .footnote
        )
        warning.textColor = .secondaryLabel

        field.placeholder = "Code from their app"
        field.keyboardType = .numberPad
        field.textContentType = .oneTimeCode
        field.borderStyle = .roundedRect
        field.font = .preferredFont(forTextStyle: .title3)
        field.adjustsFontForContentSizeCategory = true
        field.textAlignment = .center
        field.delegate = self
        field.accessibilityLabel = "Six-digit code from your partner's app"

        errorLabel.textColor = .systemRed
        errorLabel.font = .preferredFont(forTextStyle: .footnote)
        errorLabel.adjustsFontForContentSizeCategory = true
        errorLabel.numberOfLines = 0

        var confirmConfiguration = UIButton.Configuration.filled()
        confirmConfiguration.title = "Confirm"
        let confirm = UIButton(configuration: confirmConfiguration)
        confirm.addAction(UIAction { [weak self] _ in self?.confirm() }, for: .touchUpInside)
        var cancelConfiguration = UIButton.Configuration.plain()
        cancelConfiguration.title = "Cancel"
        let cancel = UIButton(configuration: cancelConfiguration)
        cancel.addAction(UIAction { [weak self] _ in self?.finish(nil) }, for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [title, steps, image, key, warning, field, errorLabel, confirm, cancel])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.keyboardDismissMode = .interactive
        scroll.addSubview(stack)
        view.addSubview(scroll)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20),
            image.heightAnchor.constraint(equalToConstant: 220),
        ])
    }

    private func label(_ text: String, style: UIFont.TextStyle) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        return label
    }

    private func qrImage() -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(PartnerCode.provisioningURI(secret: secret).utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private func confirm() {
        let code = field.text ?? ""
        if PartnerCode.matchingCounter(code, secret: secret, at: Date(), after: nil) != nil {
            finish(code)
        } else {
            errorLabel.text = "That code does not match. Check that the code in their app is the one named ScrollVow, and that both phones show the right time."
            UIAccessibility.post(notification: .announcement, argument: errorLabel.text)
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        confirm()
        return true
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        finish(nil)
    }

    private func finish(_ code: String?) {
        guard !finished else { return }
        finished = true
        if presentingViewController != nil {
            dismiss(animated: true) { self.completion(code) }
        } else {
            completion(code)
        }
    }
}
