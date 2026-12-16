import AVFoundation
import CoreNFC
import UIKit

/// Reads a VowKey: a QR code through the camera, or an NFC tag through
/// Core NFC. Returns the raw bytes; deciding what they mean is for the
/// `VowKeyRing`.
///
/// Nothing read here is logged, stored or sent anywhere. The bytes are
/// hashed by the ring and then dropped.
@MainActor
final class VowKeyScanner: NSObject {
    enum Result {
        case payload(Data)
        case cancelled
        case unavailable(String)
        case failed(String)
    }

    private var qrSheet: QRScannerController?
    private var nfcReader: NFCPayloadReader?

    static var isNFCAvailable: Bool { NFCNDEFReaderSession.readingAvailable }

    static var isCameraAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    func scan(_ kind: VowKeyKind) async -> Result {
        switch kind {
        case .qr: return await scanQR()
        case .nfc: return await scanNFC()
        }
    }

    // MARK: QR

    private func scanQR() async -> Result {
        guard qrSheet == nil else { return .failed("A scan is already in progress.") }
        guard Self.isCameraAvailable else { return .unavailable("This device has no camera ScrollVow can use.") }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            if !granted { return .unavailable("Camera access was not allowed. You can allow it in Settings.") }
        default:
            return .unavailable("Camera access is off for ScrollVow. You can allow it in Settings.")
        }

        guard let presenter = ActivityPickerPresenter.topViewController() else {
            return .failed("The scanner could not be shown.")
        }
        return await withCheckedContinuation { continuation in
            let sheet = QRScannerController { [weak self] result in
                self?.qrSheet = nil
                continuation.resume(returning: result)
            }
            qrSheet = sheet
            presenter.present(sheet, animated: true)
        }
    }

    // MARK: NFC

    private func scanNFC() async -> Result {
        guard nfcReader == nil else { return .failed("A scan is already in progress.") }
        guard Self.isNFCAvailable else { return .unavailable("This iPhone cannot read NFC tags.") }
        return await withCheckedContinuation { continuation in
            let reader = NFCPayloadReader { [weak self] result in
                continuation.resume(returning: result)
                Task { @MainActor in self?.nfcReader = nil }
            }
            nfcReader = reader
            reader.begin()
        }
    }
}

// MARK: - The QR sheet

/// A full-screen camera view that reports the first QR code it sees.
@MainActor
private final class QRScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate,
    UIAdaptivePresentationControllerDelegate {
    private let session = AVCaptureSession()
    private var finished = false
    private let completion: (VowKeyScanner.Result) -> Void

    init(completion: @escaping (VowKeyScanner.Result) -> Void) {
        self.completion = completion
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .pageSheet
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        presentationController?.delegate = self

        guard
            let camera = AVCaptureDevice.default(for: .video),
            let input = try? AVCaptureDeviceInput(device: camera),
            session.canAddInput(input)
        else {
            finish(.unavailable("The camera could not be started."))
            return
        }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else {
            finish(.unavailable("The camera could not read codes."))
            return
        }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]

        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = view.layer.bounds
        view.layer.addSublayer(preview)

        let label = UILabel()
        label.text = "Point the camera at your VowKey code"
        label.textColor = .white
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)

        let cancel = UIButton(type: .system)
        cancel.setTitle("Cancel", for: .normal)
        cancel.titleLabel?.font = .preferredFont(forTextStyle: .body)
        cancel.tintColor = .white
        cancel.translatesAutoresizingMaskIntoConstraints = false
        cancel.addAction(UIAction { [weak self] _ in self?.finish(.cancelled) }, for: .touchUpInside)
        view.addSubview(cancel)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            label.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 24),
            cancel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            cancel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
        ])

        let running = session
        DispatchQueue.global(qos: .userInitiated).async { running.startRunning() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        view.layer.sublayers?.compactMap { $0 as? AVCaptureVideoPreviewLayer }.forEach { $0.frame = view.layer.bounds }
    }

    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard
            let code = metadataObjects.compactMap({ $0 as? AVMetadataMachineReadableCodeObject }).first,
            let text = code.stringValue
        else { return }
        let payload = Data(text.utf8)
        MainActor.assumeIsolated { self.finish(.payload(payload)) }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        finish(.cancelled)
    }

    private func finish(_ result: VowKeyScanner.Result) {
        guard !finished else { return }
        finished = true
        let running = session
        DispatchQueue.global(qos: .userInitiated).async { running.stopRunning() }
        if presentingViewController != nil {
            dismiss(animated: true) { self.completion(result) }
        } else {
            completion(result)
        }
    }
}

// MARK: - The NFC reader

/// Reads one NDEF message and reports its records' types and payloads,
/// concatenated, as the tag's bytes.
private final class NFCPayloadReader: NSObject, NFCNDEFReaderSessionDelegate {
    private var session: NFCNDEFReaderSession?
    private var completion: ((VowKeyScanner.Result) -> Void)?
    private let lock = NSLock()

    init(completion: @escaping (VowKeyScanner.Result) -> Void) {
        self.completion = completion
    }

    func begin() {
        let session = NFCNDEFReaderSession(delegate: self, queue: nil, invalidateAfterFirstRead: true)
        session.alertMessage = "Hold the top of your iPhone near your VowKey tag."
        self.session = session
        session.begin()
    }

    private func finish(_ result: VowKeyScanner.Result) {
        lock.lock()
        let completion = self.completion
        self.completion = nil
        lock.unlock()
        completion?(result)
    }

    func readerSession(_ session: NFCNDEFReaderSession, didDetectNDEFs messages: [NFCNDEFMessage]) {
        var bytes = Data()
        for message in messages {
            for record in message.records {
                bytes.append(record.type)
                bytes.append(record.payload)
            }
        }
        finish(bytes.isEmpty ? .failed("That tag holds nothing ScrollVow can read.") : .payload(bytes))
    }

    func readerSession(_ session: NFCNDEFReaderSession, didInvalidateWithError error: Error) {
        let code = (error as? NFCReaderError)?.code
        switch code {
        case .readerSessionInvalidationErrorFirstNDEFTagRead:
            // Expected after a successful read; the result was already sent.
            finish(.cancelled)
        case .readerSessionInvalidationErrorUserCanceled:
            finish(.cancelled)
        default:
            finish(.failed("The tag could not be read. Try holding it still for a moment."))
        }
    }
}
