import AVFoundation
import SwiftUI

public struct QrScannerView: View {
    public let onScanned: (QrPairingPayload) -> Void
    public let onCancel: () -> Void
    public let onFallbackPin: () -> Void

    @State private var permissionStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var invalidBanner: String?
    @State private var isHandlingScan = false

    public var body: some View {
        ZStack {
            AppPalette.bgDeep.ignoresSafeArea()

            if permissionStatus == .authorized {
                QrCameraPreview { raw in
                    guard !isHandlingScan else { return }
                    if let payload = QrPairingParser.parse(raw) {
                        isHandlingScan = true
                        onScanned(payload)
                    } else {
                        invalidBanner = "Not a valid GamePad v2 pairing QR code"
                    }
                }
                .ignoresSafeArea()

                // Reticle
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(AppPalette.accentRed.opacity(0.9), lineWidth: 3)
                    .frame(width: 240, height: 240)
                    .shadow(color: .black.opacity(0.6), radius: 12)
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(AppPalette.textSecondary)
                    Text(permissionStatus == .denied || permissionStatus == .restricted
                         ? "Camera access is disabled"
                         : "Allow camera to scan pairing QR")
                        .font(.headline)
                        .foregroundStyle(AppPalette.textPrimary)
                    Text("You can also pair using the 6-digit PIN shown on your computer.")
                        .font(.subheadline)
                        .foregroundStyle(AppPalette.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    if permissionStatus == .notDetermined {
                        Button("Enable Camera") {
                            AVCaptureDevice.requestAccess(for: .video) { granted in
                                DispatchQueue.main.async {
                                    permissionStatus = granted ? .authorized : .denied
                                }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AppPalette.accentRed)
                    } else {
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        .buttonStyle(.bordered)
                        .tint(AppPalette.indigoBright)
                    }
                    Button("Enter 6-digit PIN instead") {
                        onFallbackPin()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppPalette.indigoBright)
                    .padding(.top, 4)
                }
            }

            VStack {
                HStack {
                    Button(action: onCancel) {
                        HStack(spacing: 6) {
                            Image(systemName: "xmark")
                            Text("Close")
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(AppPalette.cardSurfaceElevated.opacity(0.9))
                        .clipShape(Capsule())
                    }
                    Spacer()
                    Button(action: onFallbackPin) {
                        Text("Use PIN")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(AppPalette.cardSurfaceElevated.opacity(0.9))
                            .clipShape(Capsule())
                    }
                }
                .padding(20)
                Spacer()
                if let invalidBanner {
                    Text(invalidBanner)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(AppPalette.accentRed.opacity(0.92))
                        .clipShape(Capsule())
                        .padding(.bottom, 12)
                }
                Text("Point at the QR code on GamePad Host")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.65))
                    .clipShape(Capsule())
                    .padding(.bottom, 32)
            }
        }
        .onAppear {
            if permissionStatus == .notDetermined {
                AVCaptureDevice.requestAccess(for: .video) { granted in
                    DispatchQueue.main.async {
                        permissionStatus = granted ? .authorized : .denied
                    }
                }
            }
        }
    }
}

private struct QrCameraPreview: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> QrScannerViewController {
        let vc = QrScannerViewController()
        vc.onCode = onCode
        return vc
    }

    func updateUIViewController(_ uiViewController: QrScannerViewController, context: Context) {
        uiViewController.onCode = onCode
    }
}

private final class QrScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    private let session = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private let sessionQueue = DispatchQueue(label: "com.gamepad.ios.qr")

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            return
        }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        if output.availableMetadataObjectTypes.contains(.qr) {
            output.metadataObjectTypes = [.qr]
        }
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer
        sessionQueue.async { [weak self] in
            self?.session.startRunning()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
        if let connection = previewLayer?.connection,
           let orientation = view.window?.windowScene?.interfaceOrientation {
            if #available(iOS 17.0, *) {
                let angle: CGFloat
                switch orientation {
                case .landscapeLeft: angle = 180
                case .landscapeRight: angle = 0
                case .portraitUpsideDown: angle = 270
                default: angle = 90
                }
                if connection.isVideoRotationAngleSupported(angle) {
                    connection.videoRotationAngle = angle
                }
            } else if connection.isVideoOrientationSupported {
                switch orientation {
                case .landscapeLeft: connection.videoOrientation = .landscapeLeft
                case .landscapeRight: connection.videoOrientation = .landscapeRight
                case .portraitUpsideDown: connection.videoOrientation = .portraitUpsideDown
                default: connection.videoOrientation = .portrait
                }
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        sessionQueue.async { [weak self] in
            if self?.session.isRunning == true {
                self?.session.stopRunning()
            }
        }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let obj = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              obj.type == .qr,
              let str = obj.stringValue else {
            return
        }
        onCode?(str)
    }
}
