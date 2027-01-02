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
    var onRawText: ((String) -> Bool)? = nil
    var rawErrorHint: String? = nil
    var onEnterPinInstead: (() -> Void)? = nil

    @State private var pasteText = ""
    @State private var showPasteSheet = false
    @State private var scanError: String?
    @State private var captured = false
    @State private var authStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var torchOn = false
    @State private var scanNonce = 0
    @State private var selectedZoom: CGFloat = 1.0
    @State private var zoomRange: ClosedRange<CGFloat> = 1.0...2.0
    @State private var focusRingPoint: CGPoint?
    @State private var focusRingNonce = 0

    private var hasCamera: Bool { AVCaptureDevice.default(for: .video) != nil }
    private var hasTorch: Bool { AVCaptureDevice.default(for: .video)?.hasTorch == true }

    private var zoomPresets: [CGFloat] {
        let candidates: [CGFloat] = [0.6, 1.0, 2.0]
        let supported = candidates.filter { $0 >= zoomRange.lowerBound - 0.05 && $0 <= zoomRange.upperBound + 0.05 }
        return supported.count >= 2 ? supported : [1.0, min(2.0, zoomRange.upperBound)].filter { $0 >= zoomRange.lowerBound }
    }

    var body: some View {
        ZStack {
            ScannerColors.dark.ignoresSafeArea()

            if authStatus == .authorized && hasCamera {
                QrCameraPreview(
                    torchOn: torchOn,
                    zoomFactor: selectedZoom,
                    scanNonce: scanNonce,
                    onZoomRangeReady: { range in
                        zoomRange = range
                    },
                    onTapFocus: { pt in
                        focusRingPoint = pt
                        focusRingNonce += 1
                        let currentNonce = focusRingNonce
                        Task {
                            try? await Task.sleep(nanoseconds: 1_100_000_000)
                            if focusRingNonce == currentNonce {
                                withAnimation(.easeOut(duration: 0.25)) {
                                    focusRingPoint = nil
                                }
                            }
                        }
                    },
                    onCode: { raw in
                        handleRaw(raw)
                    }
                )
                .ignoresSafeArea()

                AndroidScannerReticle(
                    captured: captured,
                    hasError: scanError != nil,
                    focusPoint: focusRingPoint
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)
            } else {
                cameraPlaceholder
            }

            VStack {
                topBar
                Spacer()
                bottomControlDeck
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

    // MARK: - Top HUD (exact Android: MiniLogoDot + GAMEPAD SCANNER + subtitle; right: close X only)

    private var topBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                LogoBadge(size: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text("GAMEPAD SCANNER")
                        .font(.system(size: 10.5, weight: .bold))
                        .tracking(1.0)
                        .foregroundColor(ScannerColors.gold)
                    Text(statusSubtitle)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(scanError != nil ? ScannerColors.red : ScannerColors.pearl)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(ScannerColors.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(scanError != nil ? ScannerColors.red : ScannerColors.border, lineWidth: 1)
            )

            Spacer(minLength: 8)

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

    private var statusSubtitle: String {
        if let scanError { return scanError }
        if captured { return onRawText != nil ? "License locked!" : "Host locked!" }
        return onRawText != nil ? "Align License QR inside logo" : "Align Host QR inside logo"
    }

    // MARK: - Bottom Floating 24pt Control Deck (Flash + Zoom + Status + Paste URI + Cancel)

    private var bottomControlDeck: some View {
        VStack(spacing: 12) {
            if authStatus == .authorized && hasCamera {
                HStack(spacing: 8) {
                    if hasTorch {
                        Button {
                            torchOn.toggle()
                            appState.tapHaptic(.light)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                Text(torchOn ? "Flash On" : "Flash")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundColor(torchOn ? ScannerColors.gold : ScannerColors.pearl)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(
                                Capsule().fill(torchOn ? ScannerColors.gold.opacity(0.18) : Color.white.opacity(0.06))
                            )
                            .overlay(
                                Capsule().strokeBorder(torchOn ? ScannerColors.gold.opacity(0.75) : ScannerColors.border, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    HStack(spacing: 6) {
                        ForEach(zoomPresets, id: \.self) { z in
                            let isSelected = abs(selectedZoom - z) < 0.08
                            Button {
                                selectedZoom = z
                                appState.tapHaptic(.light)
                            } label: {
                                Text(zoomLabel(z))
                                    .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                                    .foregroundColor(isSelected ? ScannerColors.dark : ScannerColors.pearl)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        Capsule().fill(isSelected ? ScannerColors.gold : Color.white.opacity(0.08))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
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

                if onRawText == nil {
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
                }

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
        .padding(16)
        .frame(maxWidth: 520)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(ScannerColors.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(ScannerColors.border, lineWidth: 1)
        )
    }

    private func zoomLabel(_ z: CGFloat) -> String {
        if abs(z - round(z)) < 0.05 {
            return "\(Int(round(z)))x"
        }
        return String(format: "%.1fx", z)
    }

    // MARK: - Camera Permission Placeholder

    private var cameraPlaceholder: some View {
        VStack(spacing: 12) {
            LogoBadge(size: 46)
            Text(hasCamera ? "Camera Access Needed" : "Camera Unavailable")
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(ScannerColors.pearl)
            Text(hasCamera
                 ? "Allow camera access to scan the QR code, or enter the 6-digit PIN instead."
                 : "Camera is unavailable on this device. Tap Paste URI below or enter a 6-digit PIN.")
                .font(.system(size: 13))
                .foregroundColor(AppPalette.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)

            HStack(spacing: 10) {
                if let onEnterPinInstead {
                    Button("Enter PIN instead") {
                        onEnterPinInstead()
                    }
                    .buttonStyle(AndroidOutlineButtonStyle(minHeight: 44))
                }

                if hasCamera {
                    if authStatus == .notDetermined {
                        Button("Grant Camera") { requestCamera() }
                            .buttonStyle(AndroidFillButtonStyle(background: AppPalette.accentRed, foreground: .white, minHeight: 44))
                    } else if authStatus == .denied {
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        .buttonStyle(AndroidFillButtonStyle(background: AppPalette.accentRed, foreground: .white, minHeight: 44))
                    }
                }
            }
            .frame(maxWidth: 320)
            .padding(.top, 4)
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
        if let onRawText {
            if onRawText(trimmed) {
                scanError = nil
                captured = true
                torchOn = false
                appState.tapHaptic(.light)
            } else {
                scanError = rawErrorHint ?? "Invalid QR code."
                appState.tapHaptic(.medium)
                Task {
                    try? await Task.sleep(nanoseconds: 1_400_000_000)
                    scanNonce += 1
                }
            }
            return
        }

        guard let payload = QrPairingPayload.parse(trimmed) else {
            scanError = "Not a valid GamePad v2 pairing QR code."
            appState.tapHaptic(.medium)
            Task {
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                scanNonce += 1
            }
            return
        }
        scanError = nil
        captured = true
        torchOn = false
        appState.tapHaptic(.light)
        onScanned(payload)
    }
}

/// Exact Android `LogoScannerOverlay`: dark scrim + rounded cutout + pulsing border + gold sweep + gold brackets + focus ring.
private struct AndroidScannerReticle: View {
    let captured: Bool
    let hasError: Bool
    let focusPoint: CGPoint?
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

                if let pt = focusPoint {
                    Circle()
                        .strokeBorder(captured ? ScannerColors.green : ScannerColors.gold, lineWidth: 2)
                        .frame(width: 58, height: 58)
                        .position(pt)
                        .transition(.scale.combined(with: .opacity))
                }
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
    let zoomFactor: CGFloat
    let scanNonce: Int
    let onZoomRangeReady: (ClosedRange<CGFloat>) -> Void
    let onTapFocus: (CGPoint) -> Void
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> QrCameraVC {
        let vc = QrCameraVC()
        vc.onCode = onCode
        vc.onZoomRangeReady = onZoomRangeReady
        vc.onTapFocus = onTapFocus
        return vc
    }

    func updateUIViewController(_ vc: QrCameraVC, context: Context) {
        vc.onCode = onCode
        vc.onZoomRangeReady = onZoomRangeReady
        vc.onTapFocus = onTapFocus
        vc.setTorch(torchOn)
        vc.setZoom(zoomFactor)
        vc.updateScanNonce(scanNonce)
    }
}

private final class QrCameraVC: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    var onZoomRangeReady: ((ClosedRange<CGFloat>) -> Void)?
    var onTapFocus: ((CGPoint) -> Void)?
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.gamepad.qr.session", qos: .userInitiated)
    private var videoDevice: AVCaptureDevice?
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var handled = false
    private var lastNonce = 0
    private var lastZoom: CGFloat = 1.0

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let device = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(for: .video)
        guard let device,
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return }
        videoDevice = device
        session.addInput(input)

        let minZ = max(0.5, device.minAvailableVideoZoomFactor)
        let maxZ = min(5.0, max(minZ, device.maxAvailableVideoZoomFactor))
        DispatchQueue.main.async { [weak self] in
            self?.onZoomRangeReady?(minZ...maxZ)
        }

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

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTapToFocus(_:)))
        view.addGestureRecognizer(tap)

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
        guard let device = videoDevice ?? AVCaptureDevice.default(for: .video), device.hasTorch else { return }
        do {
            try device.lockForConfiguration()
            device.torchMode = on ? .on : .off
            device.unlockForConfiguration()
        } catch {}
    }

    func setZoom(_ factor: CGFloat) {
        guard abs(factor - lastZoom) > 0.02,
              let device = videoDevice else { return }
        lastZoom = factor
        let clamped = max(device.minAvailableVideoZoomFactor, min(device.maxAvailableVideoZoomFactor, factor))
        do {
            try device.lockForConfiguration()
            device.ramp(toVideoZoomFactor: clamped, withRate: 6.0)
            device.unlockForConfiguration()
        } catch {}
    }

    @objc private func handleTapToFocus(_ recognizer: UITapGestureRecognizer) {
        let pt = recognizer.location(in: view)
        onTapFocus?(pt)
        guard let layer = previewLayer, let device = videoDevice else { return }
        let devicePt = layer.captureDevicePointConverted(fromLayerPoint: pt)
        do {
            try device.lockForConfiguration()
            if device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = devicePt
                device.focusMode = .autoFocus
            }
            if device.isExposurePointOfInterestSupported {
                device.exposurePointOfInterest = devicePt
                device.exposureMode = .autoExpose
            }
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
