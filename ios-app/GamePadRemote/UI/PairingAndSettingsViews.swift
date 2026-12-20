import SwiftUI

public struct PairingView: View {
    @ObservedObject var viewModel: GamePadViewModel
    public let host: DiscoveredHost
    public let onDone: () -> Void

    @State private var pin = ""
    @State private var isPairing = false
    @State private var errorMsg: String?
    @FocusState private var pinFocused: Bool

    public var body: some View {
        ZStack {
            AppPalette.bgDeep.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Pair with \(host.name)")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(AppPalette.textPrimary)
                        Text("\(host.address):\(host.port)")
                            .font(.subheadline)
                            .foregroundStyle(AppPalette.textSecondary)
                    }

                    SectionCard {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("6-digit PIN")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(AppPalette.textSecondary)

                            SecureField("••••••", text: $pin)
                                .keyboardType(.numberPad)
                                .focused($pinFocused)
                                .font(.title2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(AppPalette.textPrimary)
                                .padding(14)
                                .background(AppPalette.cardSurfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(AppPalette.cardBorder, lineWidth: 1)
                                )
                                .onChange(of: pin) { newValue in
                                    let filtered = String(newValue.filter(\.isNumber).prefix(6))
                                    if filtered != newValue { pin = filtered }
                                    errorMsg = nil
                                }

                            if let errorMsg {
                                Text(errorMsg)
                                    .font(.footnote)
                                    .foregroundStyle(AppPalette.accentRed)
                            }

                            HStack(spacing: 12) {
                                Button("Cancel") {
                                    viewModel.cancelPairing()
                                    onDone()
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppPalette.textPrimary)
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(AppPalette.cardSurfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                                Button {
                                    submitPin()
                                } label: {
                                    Text(isPairing ? "Pairing…" : "Verify")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity, minHeight: 46)
                                        .background(pin.count == 6 && !isPairing ? AppPalette.accentRed : AppPalette.cardBorder)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .disabled(pin.count != 6 || isPairing)
                            }
                        }
                        .padding(18)
                    }

                    Text("Pairing is encrypted with SPAKE2-P256 and never sends your PIN over the network.")
                        .font(.caption)
                        .foregroundStyle(AppPalette.textMuted)
                }
                .padding(20)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear { pinFocused = true }
        .onDisappear { viewModel.cancelPairing() }
    }

    private func submitPin() {
        guard pin.count == 6, !isPairing else { return }
        isPairing = true
        errorMsg = nil
        let submitted = pin
        pin = ""
        Task {
            let res = await viewModel.pairWithPin(
                address: host.address,
                port: host.port,
                pin: submitted,
                hostName: host.name
            )
            await MainActor.run {
                isPairing = false
                switch res {
                case .success:
                    onDone()
                case .failure(let err):
                    errorMsg = err.localizedDescription
                }
            }
        }
    }
}

public struct PinHostChooserSheet: View {
    @ObservedObject var viewModel: GamePadViewModel
    @Binding var manualIp: String
    @Binding var manualPort: String
    let onSelectHost: (DiscoveredHost) -> Void
    let onCancel: () -> Void

    public var body: some View {
        NavigationStack {
            ZStack {
                AppPalette.bgDeep.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text(viewModel.localWifiIp.map { "Wi-Fi: \($0)" } ?? "Local Wi-Fi")
                                .font(.footnote)
                                .foregroundStyle(AppPalette.textSecondary)
                            Spacer()
                            Button("Refresh") {
                                viewModel.refreshWifiDevices()
                            }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(AppPalette.indigoBright)
                        }

                        if !viewModel.hosts.isEmpty {
                            ForEach(viewModel.hosts) { host in
                                Button {
                                    onSelectHost(host)
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(host.name)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(AppPalette.textPrimary)
                                            Text("\(host.address):\(host.port)")
                                                .font(.caption)
                                                .foregroundStyle(AppPalette.textSecondary)
                                        }
                                        Spacer()
                                        Text("Pair ›")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(AppPalette.indigoBright)
                                    }
                                    .padding(14)
                                    .background(AppPalette.cardSurface)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .stroke(AppPalette.cardBorder, lineWidth: 1)
                                    )
                                }
                            }
                        } else {
                            Text("No hosts discovered yet. Enter your computer's LAN IP below.")
                                .font(.footnote)
                                .foregroundStyle(AppPalette.textMuted)
                        }

                        Divider().background(AppPalette.cardBorder).padding(.vertical, 4)

                        Text("Manual Host IP")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(AppPalette.textSecondary)

                        HStack(spacing: 10) {
                            TextField("192.168.1.100", text: $manualIp)
                                .keyboardType(.numbersAndPunctuation)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .padding(12)
                                .background(AppPalette.cardSurfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .foregroundStyle(AppPalette.textPrimary)

                            TextField("47890", text: $manualPort)
                                .keyboardType(.numberPad)
                                .frame(width: 84)
                                .padding(12)
                                .background(AppPalette.cardSurfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .foregroundStyle(AppPalette.textPrimary)
                        }

                        Button {
                            let port = UInt16(max(1, min(65535, Int(manualPort) ?? 47890)))
                            let ip = manualIp.trimmingCharacters(in: .whitespacesAndNewlines)
                            onSelectHost(DiscoveredHost(id: "manual:\(ip):\(port)", name: ip, address: ip, port: port))
                        } label: {
                            Text("Continue")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(QrPairingParser.isValidIpOrHost(manualIp) ? AppPalette.accentRed : AppPalette.cardBorder)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .disabled(!QrPairingParser.isValidIpOrHost(manualIp))
                    }
                    .padding(18)
                }
            }
            .navigationTitle("Enter 6-digit PIN")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
            }
        }
    }
}

public struct ConsolePickerSheet: View {
    @ObservedObject var viewModel: GamePadViewModel
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.adaptive(minimum: 120), spacing: 10)]

    public var body: some View {
        NavigationStack {
            ZStack {
                AppPalette.bgDeep.ignoresSafeArea()
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(ConsoleLayoutType.allCases) { layout in
                        let selected = viewModel.controllerProfile.consoleType == layout
                        Button {
                            viewModel.setConsoleLayout(layout)
                            dismiss()
                        } label: {
                            Text(layout.label)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(selected ? .white : AppPalette.textPrimary)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(selected ? AppPalette.indigoShell : AppPalette.cardSurface)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(selected ? AppPalette.indigoBright : AppPalette.cardBorder, lineWidth: 1)
                                )
                        }
                    }
                }
                .padding(20)
            }
            .navigationTitle("Console Layout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}

public struct LayoutEditorSheet: View {
    @ObservedObject var viewModel: GamePadViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedControl: ControlElementId?
    @State private var showSavePreset = false
    @State private var presetName = ""

    public var body: some View {
        NavigationStack {
            ZStack {
                AppPalette.bgDeep.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ZStack {
                            AppPalette.cardSurface
                            GamepadOverlayView(
                                profile: viewModel.controllerProfile,
                                editMode: true,
                                linkLost: false,
                                topInset: 0,
                                deadZone: CGFloat(viewModel.settings.stickDeadzone),
                                sensitivity: CGFloat(viewModel.settings.stickSensitivity),
                                onPlacementMoved: { id, x, y in viewModel.moveControlPlacement(id, xNorm: x, yNorm: y) },
                                onControlSelected: { selectedControl = $0 },
                                onButtonMaskChanged: { _ in },
                                onStickChanged: { _, _, _, _ in },
                                onNdsTouch: { _ in },
                                onToggleFastForward: {},
                                onHaptic: {},
                                onUserInputSample: { _ in }
                            )
                        }
                        .frame(height: viewModel.isPad ? 340 : 230)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(AppPalette.cardBorder, lineWidth: 1)
                        )

                        if let id = selectedControl,
                           let p = viewModel.controllerProfile.placements.first(where: { $0.id == id }) {
                            SectionCard {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("\(id.label) · Scale \(String(format: "%.1f", p.scale)) · Opacity \(Int(p.opacity * 100))%")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppPalette.textPrimary)
                                    Slider(
                                        value: Binding(
                                            get: { Double(p.scale) },
                                            set: { viewModel.updateControlScaleAndOpacity(id, scale: CGFloat($0), opacity: p.opacity) }
                                        ),
                                        in: 0.6...1.6
                                    )
                                    Slider(
                                        value: Binding(
                                            get: { Double(p.opacity) },
                                            set: { viewModel.updateControlScaleAndOpacity(id, scale: p.scale, opacity: CGFloat($0)) }
                                        ),
                                        in: 0.2...1.0
                                    )
                                }
                                .padding(14)
                            }
                        } else {
                            Text("Drag any control to reposition. Tap to adjust scale and opacity.")
                                .font(.footnote)
                                .foregroundStyle(AppPalette.textSecondary)
                        }

                        HStack(spacing: 10) {
                            Button("Save Preset") {
                                showSavePreset = true
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AppPalette.indigoShell)

                            Button("Reset") {
                                viewModel.resetLayout()
                            }
                            .buttonStyle(.bordered)
                            .tint(AppPalette.accentRed)
                        }

                        if !viewModel.savedPresets.isEmpty {
                            SectionCard {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("Saved Presets")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(AppPalette.textSecondary)
                                    ForEach(viewModel.savedPresets) { preset in
                                        HStack {
                                            Button("\(preset.name) (\(preset.consoleType.label))") {
                                                viewModel.applyPreset(preset)
                                            }
                                            .font(.subheadline)
                                            .foregroundStyle(AppPalette.indigoBright)
                                            Spacer()
                                            Button(role: .destructive) {
                                                viewModel.deletePreset(preset.id)
                                            } label: {
                                                Image(systemName: "trash")
                                                    .foregroundStyle(AppPalette.accentRed)
                                            }
                                        }
                                    }
                                }
                                .padding(14)
                            }
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Button Layout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(AppPalette.accentRed)
                }
            }
            .alert("Save Preset", isPresented: $showSavePreset) {
                TextField("Preset name", text: $presetName)
                Button("Save") {
                    viewModel.savePreset(name: presetName)
                    presetName = ""
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}

public struct SettingsSheetView: View {
    @ObservedObject var viewModel: GamePadViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var clipboardText = ""
    @State private var showClipboardAlert = false

    public var body: some View {
        NavigationStack {
            Form {
                Section("Controller Feel") {
                    Toggle("Haptic feedback", isOn: Binding(
                        get: { !viewModel.settings.vibrationDisabled },
                        set: { viewModel.settings.vibrationDisabled = !$0 }
                    ))
                    if !viewModel.settings.vibrationDisabled {
                        VStack(alignment: .leading) {
                            Text("Vibration strength: \(Int((viewModel.settings.hapticStrength * 100).rounded()))%")
                                .font(.subheadline)
                            Slider(value: $viewModel.settings.hapticStrength, in: 0.1...1.0)
                        }
                    }
                    VStack(alignment: .leading) {
                        Text("Stick & D-Pad dead zone: \(Int((viewModel.settings.stickDeadzone * 100).rounded()))%")
                            .font(.subheadline)
                        Slider(value: $viewModel.settings.stickDeadzone, in: 0.0...0.35)
                    }
                    VStack(alignment: .leading) {
                        Text("Stick sensitivity: \(String(format: "%.1fx", viewModel.settings.stickSensitivity))")
                            .font(.subheadline)
                        Slider(value: $viewModel.settings.stickSensitivity, in: 0.6...1.8)
                    }
                    Toggle("Left-handed layout", isOn: $viewModel.controllerProfile.leftHanded)
                    Toggle("Mirror layout", isOn: $viewModel.controllerProfile.mirrored)
                }

                Section("Display & Session") {
                    Toggle("Keep screen awake", isOn: $viewModel.settings.keepScreenOn)
                    Toggle("Show FPS badge", isOn: $viewModel.settings.showFpsBadge)
                    Toggle("Auto-reconnect on launch", isOn: $viewModel.settings.autoReconnect)
                }

                Section("Clipboard Sync (Opt-in)") {
                    Toggle("Enable clipboard sync", isOn: $viewModel.settings.clipboardSyncEnabled)
                    if viewModel.settings.clipboardSyncEnabled && viewModel.connectionState == .connected {
                        Button("Send text to host") {
                            showClipboardAlert = true
                        }
                    }
                }

                Section("About") {
                    LabeledContent("Version", value: "v\(viewModel.appVersion)")
                    LabeledContent("Protocol", value: "v2 (SPAKE2-P256 + ChaCha20-Poly1305)")
                    Link("GitHub: neel0210/GamePad", destination: URL(string: "https://github.com/neel0210/GamePad")!)
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppPalette.bgDeep)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(AppPalette.accentRed)
                }
            }
            .alert("Send Clipboard Text", isPresented: $showClipboardAlert) {
                TextField("Text to send", text: $clipboardText)
                Button("Send") {
                    viewModel.sendClipboard(clipboardText)
                    clipboardText = ""
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}
