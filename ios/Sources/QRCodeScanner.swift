import AVFoundation
import CoreImage
import Foundation
import SwiftUI
import UIKit
import Vision

enum QRScannerError: LocalizedError {
    case noImageInClipboard
    case invalidImage
    case noQRCodeFound
    case invalidQRPayload
    case cameraUnavailable
    case cameraPermissionDenied

    var errorDescription: String? {
        switch self {
        case .noImageInClipboard:
            return "Aucune image ou JSON de QR Code trouvé dans le presse-papiers."
        case .invalidImage:
            return "Impossible de lire l'image fournie."
        case .noQRCodeFound:
            return "Aucun QR Code détecté dans cette image."
        case .invalidQRPayload:
            return "Le QR Code détecté n'est pas un QR Code Pronote valide."
        case .cameraUnavailable:
            return "La caméra n'est pas disponible sur cet appareil."
        case .cameraPermissionDenied:
            return "Accès à la caméra refusé. Autorisez la caméra dans Réglages."
        }
    }
}

enum QRCodeScanner {
    @MainActor
    static func decodeFromClipboard() throws -> QRCodePayload {
        let pasteboard = UIPasteboard.general

        // 1. Si le presse-papiers contient directement du texte JSON
        if let text = pasteboard.string,
           let payload = try? decodeJSONString(text) {
            return payload
        }

        // 2. Sinon, chercher une image copiée dans le presse-papiers
        if let image = pasteboard.image {
            return try decode(image: image)
        }

        throw QRScannerError.noImageInClipboard
    }

    static func decode(data: Data) throws -> QRCodePayload {
        guard let image = UIImage(data: data) else {
            throw QRScannerError.invalidImage
        }
        return try decode(image: image)
    }

    static func decode(url: URL) throws -> QRCodePayload {
        guard let data = try? Data(contentsOf: url) else {
            throw QRScannerError.invalidImage
        }
        return try decode(data: data)
    }

    static func decode(image: UIImage) throws -> QRCodePayload {
        let cgImage: CGImage
        if let existing = image.cgImage {
            cgImage = existing
        } else if let ciImage = image.ciImage,
                  let rendered = CIContext().createCGImage(ciImage, from: ciImage.extent) {
            cgImage = rendered
        } else {
            throw QRScannerError.invalidImage
        }

        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])

        guard let results = request.results, !results.isEmpty else {
            throw QRScannerError.noQRCodeFound
        }

        for observation in results {
            if let raw = observation.payloadStringValue,
               let payload = try? decodeJSONString(raw) {
                return payload
            }
        }

        throw QRScannerError.invalidQRPayload
    }

    static func decodeJSONString(_ string: String) throws -> QRCodePayload {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8) else {
            throw QRScannerError.invalidQRPayload
        }
        let payload = try JSONDecoder().decode(QRCodePayload.self, from: data)
        guard SafeURL.validatedPronoteServerURL(payload.url) != nil,
              !payload.login.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !payload.jeton.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw QRScannerError.invalidQRPayload
        }
        return payload
    }
}

private final class CaptureSessionBox: @unchecked Sendable {
    let session = AVCaptureSession()
}

private final class MetadataDelegateProxy: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
    var onStringDetected: (@Sendable (String) -> Void)?

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        for obj in metadataObjects {
            if let readable = obj as? AVMetadataMachineReadableCodeObject,
               let stringValue = readable.stringValue {
                onStringDetected?(stringValue)
                return
            }
        }
    }
}

struct CameraQRScannerView: UIViewControllerRepresentable {
    let onCodeScanned: (QRCodePayload) -> Void
    var onError: ((String) -> Void)?
    var onCancel: (() -> Void)?

    init(
        onCodeScanned: @escaping (QRCodePayload) -> Void,
        onError: ((String) -> Void)? = nil,
        onCancel: (() -> Void)? = nil
    ) {
        self.onCodeScanned = onCodeScanned
        self.onError = onError
        self.onCancel = onCancel
    }

    func makeUIViewController(context: Context) -> CameraQRScannerViewController {
        let vc = CameraQRScannerViewController()
        vc.onCodeScanned = onCodeScanned
        vc.onError = onError
        vc.onCancel = onCancel
        return vc
    }

    func updateUIViewController(_ uiViewController: CameraQRScannerViewController, context: Context) {
        uiViewController.onCodeScanned = onCodeScanned
        uiViewController.onError = onError
        uiViewController.onCancel = onCancel
    }
}

@MainActor
final class CameraQRScannerViewController: UIViewController {
    var onCodeScanned: ((QRCodePayload) -> Void)?
    var onError: ((String) -> Void)?
    var onCancel: (() -> Void)?

    private let sessionBox = CaptureSessionBox()
    private let sessionQueue = DispatchQueue(label: "PronoteNative.CameraSession")
    private let metadataQueue = DispatchQueue(label: "PronoteNative.CameraMetadata")
    private let metadataDelegate = MetadataDelegateProxy()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var hasHandledResult = false
    private var isConfigured = false
    private var isConfiguring = false

    private let reticleView: UIView = {
        let v = UIView()
        v.layer.borderColor = UIColor.white.withAlphaComponent(0.9).cgColor
        v.layer.borderWidth = 2.5
        v.layer.cornerRadius = 20
        v.backgroundColor = .clear
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    private let hintLabel: UILabel = {
        let label = UILabel()
        label.text = "Placez le QR Code Pronote dans le cadre"
        label.textColor = .white
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.textAlignment = .center
        label.numberOfLines = 2
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private let closeButton: UIButton = {
        var config = UIButton.Configuration.filled()
        config.image = UIImage(systemName: "xmark")
        config.baseBackgroundColor = UIColor.black.withAlphaComponent(0.55)
        config.baseForegroundColor = .white
        config.cornerStyle = .capsule
        let btn = UIButton(configuration: config)
        btn.translatesAutoresizingMaskIntoConstraints = false
        return btn
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let layer = AVCaptureVideoPreviewLayer(session: sessionBox.session)
        layer.frame = view.bounds
        layer.videoGravity = .resizeAspectFill
        view.layer.insertSublayer(layer, at: 0)
        previewLayer = layer

        metadataDelegate.onStringDetected = { [weak self] stringValue in
            Task { @MainActor [weak self] in
                self?.handleDetectedString(stringValue)
            }
        }

        setupOverlay()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        hasHandledResult = false
        checkPermissionAndConfigure()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopSession()
    }

    private func setupOverlay() {
        view.addSubview(reticleView)
        view.addSubview(hintLabel)
        view.addSubview(closeButton)

        closeButton.addTarget(self, action: #selector(handleClose), for: .touchUpInside)

        NSLayoutConstraint.activate([
            reticleView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            reticleView.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -20),
            reticleView.widthAnchor.constraint(equalToConstant: 240),
            reticleView.heightAnchor.constraint(equalToConstant: 240),

            hintLabel.topAnchor.constraint(equalTo: reticleView.bottomAnchor, constant: 24),
            hintLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            hintLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),

            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            closeButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            closeButton.widthAnchor.constraint(equalToConstant: 40),
            closeButton.heightAnchor.constraint(equalToConstant: 40)
        ])
    }

    @objc private func handleClose() {
        stopSession()
        if let onCancel {
            onCancel()
        } else {
            dismiss(animated: true)
        }
    }

    private func failAndClose(with error: QRScannerError) {
        hintLabel.text = error.localizedDescription
        onError?(error.localizedDescription)
        handleClose()
    }

    private func checkPermissionAndConfigure() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndStartSession()
        case .notDetermined:
            Task { @MainActor [weak self] in
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                guard let self else { return }
                if granted {
                    self.configureAndStartSession()
                } else {
                    self.failAndClose(with: .cameraPermissionDenied)
                }
            }
        default:
            failAndClose(with: .cameraPermissionDenied)
        }
    }

    private func configureAndStartSession() {
        if isConfigured {
            startSession()
            return
        }
        guard !isConfiguring else { return }
        isConfiguring = true

        let box = sessionBox
        let delegate = metadataDelegate
        let metaQueue = metadataQueue

        sessionQueue.async { [weak self] in
            let session = box.session
            guard let videoCaptureDevice = AVCaptureDevice.default(for: .video) else {
                Task { @MainActor [weak self] in
                    self?.isConfiguring = false
                    self?.failAndClose(with: .cameraUnavailable)
                }
                return
            }

            session.beginConfiguration()

            do {
                let videoInput = try AVCaptureDeviceInput(device: videoCaptureDevice)
                guard session.canAddInput(videoInput) else {
                    session.commitConfiguration()
                    Task { @MainActor [weak self] in
                        self?.isConfiguring = false
                        self?.failAndClose(with: .cameraUnavailable)
                    }
                    return
                }
                session.addInput(videoInput)
            } catch {
                session.commitConfiguration()
                Task { @MainActor [weak self] in
                    self?.isConfiguring = false
                    self?.failAndClose(with: .cameraUnavailable)
                }
                return
            }

            let metadataOutput = AVCaptureMetadataOutput()
            guard session.canAddOutput(metadataOutput) else {
                session.commitConfiguration()
                Task { @MainActor [weak self] in
                    self?.isConfiguring = false
                    self?.failAndClose(with: .cameraUnavailable)
                }
                return
            }
            session.addOutput(metadataOutput)
            metadataOutput.setMetadataObjectsDelegate(delegate, queue: metaQueue)

            guard metadataOutput.availableMetadataObjectTypes.contains(.qr) else {
                session.commitConfiguration()
                Task { @MainActor [weak self] in
                    self?.isConfiguring = false
                    self?.failAndClose(with: .cameraUnavailable)
                }
                return
            }
            metadataOutput.metadataObjectTypes = [.qr]

            session.commitConfiguration()

            if !session.isRunning {
                session.startRunning()
            }

            Task { @MainActor [weak self] in
                self?.isConfiguring = false
                self?.isConfigured = true
            }
        }
    }

    private func startSession() {
        let box = sessionBox
        sessionQueue.async {
            if !box.session.isRunning {
                box.session.startRunning()
            }
        }
    }

    private func stopSession() {
        let box = sessionBox
        sessionQueue.async {
            if box.session.isRunning {
                box.session.stopRunning()
            }
        }
    }

    private func handleDetectedString(_ stringValue: String) {
        guard !hasHandledResult else { return }
        do {
            let payload = try QRCodeScanner.decodeJSONString(stringValue)
            hasHandledResult = true
            Haptics.play(.success)
            stopSession()
            onCodeScanned?(payload)
        } catch {
            // Ignore non-Pronote QR codes and keep scanning
        }
    }
}
