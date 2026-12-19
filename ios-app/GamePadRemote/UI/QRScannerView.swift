import AVFoundation
import SwiftUI
import UIKit

/// Camera QR scanner. Camera permission is requested only when the scanner
/// opens, matching the Android client; manual PIN entry stays available on
/// denial.
struct QRScannerView: View {
    var onScanned: (QrPairingPayload) -> Void
    var onCancel: () -> Void

    @State private var authorization: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var torchOn = false
    @State private var scanError: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch authorization {
            case .authorized:
                CameraPreview(
                    torchOn: $torchOn,
                    onCode: { raw in
                        if let payload = QrPairingParser.parse(raw) {
                            onScanned(payload)
                        } else {
                            scanError = "That is not a GamePad v2 pairing code."
                        }
                    }
                )
                .ignoresSafeArea()
                VStack {
                    HStack {
                        Button {
                            onCancel()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title)
                                .foregroundColor(.white)
                                .accessibilityLabel("Close scanner")
                        }
                        Spacer()
                        Button {
                            torchOn.toggle()
                        } label: {
                            Image(systemName: torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                                .font(.title2)
                                .foregroundColor(.white)
                                .accessibilityLabel("Toggle flash")
                        }
                    }
                    .padding()
                    Spacer()
                    GeometryReader { geo in
                        let side = min(260, max(140, geo.size.height * 0.45))
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(Color.white.opacity(0.85), lineWidth: 3)
                            .frame(width: side, height: side)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(height: 280)
                        .accessibilityHidden(true)
                    Spacer()
                    VStack(spacing: 8) {
                        Text("Scan the QR code on your computer")
                            .font(.headline)
                            .foregroundColor(.white)
                        Text(scanError ?? "Open pairing on GamePad Host first (New PIN).")
                            .font(.subheadline)
                            .foregroundColor(scanError == nil ? .white.opacity(0.8) : AppPalette.accentRed)
                            .multilineTextAlignment(.center)
                        Button("Enter PIN instead") { onCancel() }
                            .buttonStyle(.borderedProminent)
                            .tint(AppPalette.accentRed)
                    }
                    .padding()
                }
            case .notDetermined:
                VStack(spacing: 16) {
                    ProgressView()
                        .tint(.white)
                    Text("Requesting camera access…")
                        .foregroundColor(.white)
                }
                .onAppear {
                    AVCaptureDevice.requestAccess(for: .video) { granted in
                        DispatchQueue.main.async {
                            authorization = granted ? .authorized : .denied
                        }
                    }
                }
            default:
                VStack(spacing: 16) {
                    Image(systemName: "camera.fill")
                        .font(.largeTitle)
                        .foregroundColor(.white)
                    Text("Camera access is off")
                        .font(.headline)
                        .foregroundColor(.white)
                    Text("Allow camera access in Settings to scan pairing codes, or enter the 6-digit PIN instead.")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppPalette.accentRed)
                    Button("Enter PIN instead") { onCancel() }
                        .buttonStyle(.bordered)
                        .tint(.white)
                }
                .padding()
            }
        }
    }
}

private struct CameraPreview: UIViewControllerRepresentable {
    @Binding var torchOn: Bool
    var onCode: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerViewController {
        let controller = ScannerViewController()
        controller.onCode = onCode
        return controller
    }

    func updateUIViewController(_ controller: ScannerViewController, context: Context) {
        controller.onCode = onCode
        controller.setTorch(on: torchOn)
    }
}

private final class ScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?

    private let session = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var didReportCode = false
    private var lastInvalidValue: String?
    private var lastInvalidReportAt = Date.distantPast
    private let sessionQueue = DispatchQueue(label: "gamepad.qr.session")

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        sessionQueue.async { [weak self] in
            self?.configureSession()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        sessionQueue.async { [weak self] in
            guard let self, !self.session.isRunning else { return }
            self.session.startRunning()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        sessionQueue.async { [weak self] in
            guard let self, self.session.isRunning else { return }
            self.session.stopRunning()
        }
        setTorch(on: false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
        if let connection = previewLayer?.connection,
           connection.isVideoOrientationSupported {
            connection.videoOrientation = currentVideoOrientation()
        }
    }

    private func currentVideoOrientation() -> AVCaptureVideoOrientation {
        switch view.window?.windowScene?.interfaceOrientation {
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        case .portraitUpsideDown: return .portraitUpsideDown
        default: return .portrait
        }
    }

    private func configureSession() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            return
        }
        session.beginConfiguration()
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        if session.canAddOutput(output) {
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
        }
        session.commitConfiguration()

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let layer = AVCaptureVideoPreviewLayer(session: self.session)
            layer.videoGravity = .resizeAspectFill
            layer.frame = self.view.bounds
            self.view.layer.insertSublayer(layer, at: 0)
            self.previewLayer = layer
        }
        if !session.isRunning {
            session.startRunning()
        }
    }

    func setTorch(on: Bool) {
        guard let device = AVCaptureDevice.default(for: .video),
              device.hasTorch else {
            return
        }
        sessionQueue.async {
            do {
                try device.lockForConfiguration()
                device.torchMode = on ? .on : .off
                device.unlockForConfiguration()
            } catch {
                // Torch is best-effort; scanning works without it.
            }
        }
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !didReportCode,
              let object = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              object.type == .qr,
              let value = object.stringValue else {
            return
        }
        // Only accept codes that parse as GamePad pairing payloads; keep
        // scanning (and let the view show its hint) for anything else.
        if QrPairingParser.parse(value) != nil {
            didReportCode = true
            onCode?(value)
        } else if value != lastInvalidValue || Date().timeIntervalSince(lastInvalidReportAt) > 2 {
            // Throttle repeated reports of the same non-GamePad code so the
            // hint does not churn SwiftUI state at camera frame rate.
            lastInvalidValue = value
            lastInvalidReportAt = Date()
            onCode?(value)
        }
    }
}
