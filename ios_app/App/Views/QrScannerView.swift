#if os(iOS)
import AVFoundation
import SwiftUI
import UIKit
import GamePadCore

// Exact Android QrScannerScreen palette constants
private enum ScannerColors {
    static let dark = Color(hexRgb: 0x101216)
    static let card = Color(hexRgb: 0x161A23, opacity: 0.85)
    static let border = Color(hexRgb: 0x2C3344)
    static let gold = Color(hexRgb: 0xFFCA28)
    static let pearl = Color(hexRgb: 0xF1F5F9)
    static let green = Color(hexRgb: 0x66BB6A)
    static let red = Color(hexRgb: 0xEF5350)
    static let scrim = Color(hexRgb: 0x090B10, opacity: 0.73)
}

struct QrScannerView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    let onScanned: (QrPairingPayload) -> Void

    @State private var pasteText = ""
    @State private var showPasteSheet = false
    @State private var scanError: String?
    @State private var captured = false
    @State private var authStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var torchOn = false
    @State private var scanNonce = 0

    private var hasCamera: Bool { AVCaptureDevice.default(for: .video) != nil }
    private var hasTorch: Bool { AVCaptureDevice.default(for: .video)?.hasTorch == true }

    var body: some View {
        ZStack {
            ScannerColors.dark.ignoresSafeArea()

            if authStatus == .authorized && hasCamera {
                QrCameraPreview(torchOn: torchOn, scanNonce: scanNonce) { raw in
                    handleRaw(raw)
                }
                .ignoresSafeArea()

                AndroidScannerReticle(captured: captured, hasError: scanError != nil)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            } else {
                cameraPlaceholder
            }

            VStack {
                topBar
                Spacer()
                bottomHudCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .sheet(isPresented: $showPasteSheet) {
            pasteUriSheet
                .presentationDetents([.height(260)])
                .presentationDragIndicator(.visible)
        }
        .onAppear { refreshCameraStatus() }
        .onDisappear { torchOn = false }
    }

    private var topBar: some View {
        HStack {
            HStack(spacing: 10) {
                LogoBadge(size: 26)
                Text("Scan Host QR")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(ScannerColors.pearl)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(ScannerColors.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ScannerColors.border, lineWidth: 1))

            Spacer()

            HStack(spacing: 8) {
                if authStatus == .authorized && hasTorch {
                    Button {
                        torchOn.toggle()
                    } label: {
                        Image(systemName: torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(torchOn ? ScannerColors.gold : ScannerColors.pearl)
                            .frame(width: 40, height: 40)
                            .background(ScannerColors.card, in: Circle())
                            .overlay(Circle().strokeBorder(ScannerColors.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(torchOn ? "Turn off flashlight" : "Turn on flashlight")
                }

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(ScannerColors.pearl)
                        .frame(width: 40, height: 40)
                        .background(ScannerColors.card, in: Circle())
                        .overlay(Circle().strokeBorder(ScannerColors.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close scanner")
            }
        }
    }

    private var bottomHudCard: some View {
        VStack(spacing: 12) {
            if let scanError {
                Text(scanError)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(ScannerColors.red)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(captured ? ScannerColors.green : ScannerColors.gold)
                        .frame(width: 8, height: 8)
                    Text(captured ? "PAIRED" : "SCANNING")
                        .font(.system(size: 12, weight: .bold))
                        .tracking(0.6)
                        .foregroundColor(captured ? ScannerColors.green : ScannerColors.pearl)
                }

                Spacer()

                Button("Paste URI") {
                    showPasteSheet = true
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(ScannerColors.gold)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(ScannerColors.border, lineWidth: 1)
                )

                Button("Cancel") { dismiss() }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(ScannerColors.pearl)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(ScannerColors.border, lineWidth: 1)
                    )
            }
        }
        .padding(14)
        .frame(maxWidth: 520)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(ScannerColors.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(ScannerColors.border, lineWidth: 1)
        )
    }

    private var cameraPlaceholder: some View {
        VStack(spacing: 12) {
            LogoBadge(size: 46)
            Text(hasCamera ? "Camera Access Needed" : "Camera Unavailable")
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(ScannerColors.pearl)
            Text(hasCamera
                 ? "Allow camera access to scan the Host QR code, or tap Paste URI below."
                 : "Tap Paste URI below to pair manually.")
                .font(.system(size: 13))
                .foregroundColor(AppPalette.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
            if hasCamera {
                if authStatus == .notDetermined {
                    Button("Allow Camera") { requestCamera() }
                        .buttonStyle(AndroidFillButtonStyle(background: AppPalette.accentRed, foreground: .white))
                        .frame(maxWidth: 200)
                } else if authStatus == .denied {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .buttonStyle(AndroidFillButtonStyle(background: AppPalette.indigoBright, foreground: .white))
                    .frame(maxWidth: 200)
                }
            }
        }
        .padding(24)
    }

    private var pasteUriSheet: some View {
        ZStack {
            AppPalette.bgDeep.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Paste pairing URI")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(AppPalette.textPrimary)
                    Spacer()
                    Button("Paste") {
                        if let clip = UIPasteboard.general.string {
                            pasteText = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(AppPalette.indigoBright)
                }

                TextField("gamepad://pair?v=2&…", text: $pasteText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(.horizontal, 12)
                    .frame(height: 48)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(AppPalette.cardInset)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(AppPalette.cardBorder, lineWidth: 1)
                    )
                    .foregroundColor(AppPalette.textPrimary)

                Button("Pair") {
                    showPasteSheet = false
                    handleRaw(pasteText)
                }
                .buttonStyle(AndroidFillButtonStyle(background: AppPalette.accentRed, foreground: .white))
                .disabled(pasteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(20)
        }
    }

    private func refreshCameraStatus() {
        authStatus = AVCaptureDevice.authorizationStatus(for: .video)
        if authStatus == .notDetermined && hasCamera {
            requestCamera()
        }
    }

    private func requestCamera() {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            Task { @MainActor in
                authStatus = granted ? .authorized : AVCaptureDevice.authorizationStatus(for: .video)
            }
        }
    }

    private func handleRaw(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let payload = QrPairingPayload.parse(trimmed) else {
            scanError = "Not a valid GamePad v2 pairing QR code."
            if appState.hapticsEnabled { appState.haptics.tap(.medium) }
            Task {
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                scanNonce += 1
            }
            return
        }
        scanError = nil
        captured = true
        torchOn = false
        if appState.hapticsEnabled { appState.haptics.tap(.light) }
        onScanned(payload)
    }
}

/// Exact Android `LogoScannerOverlay`: dark scrim + rounded cutout + pulsing border + gold sweep + gold brackets.
private struct AndroidScannerReticle: View {
    let captured: Bool
    let hasError: Bool
    @State private var sweepDown = false
    @State private var pulse = false

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height) * 0.72
            let cx = geo.size.width * 0.5
            let cy = geo.size.height * 0.47
            let borderCol = captured ? ScannerColors.green : (hasError ? ScannerColors.red : Color.white)
            let bracketCol = captured ? ScannerColors.green : ScannerColors.gold.opacity(0.9)

            ZStack {
                ScannerColors.scrim
                    .mask(
                        Rectangle()
                            .overlay(
                                RoundedRectangle(cornerRadius: 24, style: .continuous)
                                    .frame(width: side, height: side)
                                    .position(x: cx, y: cy)
                                    .blendMode(.destinationOut)
                            )
                            .compositingGroup()
                    )

                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(borderCol.opacity(pulse ? 0.95 : 0.45), lineWidth: 4)
                    .frame(width: side, height: side)
                    .position(x: cx, y: cy)

                if !captured {
                    Rectangle()
                        .fill(
                            LinearGradient(
                                colors: [.clear, ScannerColors.gold.opacity(0.9), .clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: side * 0.86, height: 3)
                        .position(x: cx, y: cy + (sweepDown ? side * 0.41 : -side * 0.41))
                }

                CornerBrackets(length: 18)
                    .stroke(bracketCol, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .frame(width: side * 0.56, height: side * 0.56)
                    .position(x: cx, y: cy)
            }
            .onAppear {
                withAnimation(.linear(duration: 1.9).repeatForever(autoreverses: true)) {
                    sweepDown = true
                }
                withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
        }
    }
}

private struct CornerBrackets: Shape {
    let length: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let l = length
        // TL
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + l))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + l, y: rect.minY))
        // TR
        p.move(to: CGPoint(x: rect.maxX - l, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + l))
        // BR
        p.move(to: CGPoint(x: rect.maxX, y: rect.maxY - l))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - l, y: rect.maxY))
        // BL
        p.move(to: CGPoint(x: rect.minX + l, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - l))
        return p
    }
}

private struct QrCameraPreview: UIViewControllerRepresentable {
    let torchOn: Bool
    let scanNonce: Int
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> QrCameraVC {
        let vc = QrCameraVC()
        vc.onCode = onCode
        return vc
    }

    func updateUIViewController(_ vc: QrCameraVC, context: Context) {
        vc.onCode = onCode
        vc.setTorch(torchOn)
        vc.updateScanNonce(scanNonce)
    }
}

private final class QrCameraVC: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.gamepad.qr.session", qos: .userInitiated)
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var handled = false
    private var lastNonce = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return }
        session.addInput(input)

        let output = AVCaptureMetadataOutput()
        if session.canAddOutput(output) {
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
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
        syncVideoOrientation()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setTorch(false)
        sessionQueue.async { [weak self] in
            self?.session.stopRunning()
        }
    }

    func updateScanNonce(_ nonce: Int) {
        if nonce != lastNonce {
            lastNonce = nonce
            handled = false
        }
    }

    func setTorch(_ on: Bool) {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else { return }
        do {
            try device.lockForConfiguration()
            device.torchMode = on ? .on : .off
            device.unlockForConfiguration()
        } catch {}
    }

    private func syncVideoOrientation() {
        guard let connection = previewLayer?.connection,
              connection.isVideoOrientationSupported,
              let interfaceOrientation = view.window?.windowScene?.interfaceOrientation else { return }
        switch interfaceOrientation {
        case .portrait: connection.videoOrientation = .portrait
        case .portraitUpsideDown: connection.videoOrientation = .portraitUpsideDown
        case .landscapeLeft: connection.videoOrientation = .landscapeLeft
        case .landscapeRight: connection.videoOrientation = .landscapeRight
        default: break
        }
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !handled,
              let obj = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let str = obj.stringValue else { return }
        handled = true
        onCode?(str)
    }
}
#endif
