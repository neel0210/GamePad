import SwiftUI
import UIKit

public struct RemoteView: View {
    @ObservedObject var viewModel: GamePadViewModel
    @ObservedObject private var macroEngine: MacroEngine
    public let onExit: () -> Void

    @State private var editLayoutMode = false
    @State private var showAssistBar = false
    @State private var showShortcutWheel = false
    @State private var showRemoteSettings = false
    @State private var showSavePreset = false
    @State private var presetName = ""
    @State private var confirmReset = false
    @State private var lastRawMask: UInt32 = 0
    @State private var lastSentMask: UInt32 = 0
    @State private var turboTimer: Timer?
    @State private var displayLink: CADisplayLink?
    @State private var fpsCounter = FpsCounter()

    public init(viewModel: GamePadViewModel, onExit: @escaping () -> Void) {
        self.viewModel = viewModel
        self.macroEngine = viewModel.macroEngine
        self.onExit = onExit
    }

    public var body: some View {
        let linkLost = !viewModel.hostAlive || viewModel.connectionState != .connected

        ZStack {
            // Backdrop clipped strictly to viewport (prevents Image .fill from expanding ZStack on iPad)
            GeometryReader { geo in
                ZStack {
                    AppPalette.bgDeep
                    Image("RayquazaBg")
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .opacity(0.32)
                    LinearGradient(
                        colors: [
                            AppPalette.bgDeep.opacity(0.50),
                            AppPalette.bgDeep.opacity(0.28),
                            AppPalette.bgDeep.opacity(0.62)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
            .ignoresSafeArea()

            // Multi-touch controller canvas (keeps horizontal safe area so Dynamic Island never steals touches)
            GamepadOverlayView(
                profile: viewModel.controllerProfile,
                editMode: editLayoutMode,
                linkLost: linkLost,
                topInset: 58,
                deadZone: CGFloat(viewModel.settings.stickDeadzone),
                sensitivity: CGFloat(viewModel.settings.stickSensitivity),
                onPlacementMoved: { id, x, y in
                    viewModel.moveControlPlacement(id, xNorm: x, yNorm: y)
                },
                onControlSelected: { _ in },
                onButtonMaskChanged: { raw in
                    lastRawMask = raw
                    pushEffectiveMask()
                },
                onStickChanged: { lx, ly, rx, ry in
                    viewModel.sendStickAxes(lx: lx, ly: ly, rx: rx, ry: ry)
                },
                onNdsTouch: { touch in
                    viewModel.sendNdsTouch(touch)
                },
                onToggleFastForward: {
                    macroEngine.toggleFastForward()
                },
                onHaptic: {
                    viewModel.triggerHaptic()
                },
                onUserInputSample: { raw in
                    macroEngine.recordInputSample(raw)
                }
            )
            .ignoresSafeArea(edges: .vertical)

            // Top HUD overlay
            VStack(spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    if editLayoutMode {
                        HStack(spacing: 8) {
                            hudButton("Done", bg: AppPalette.accentRed) {
                                editLayoutMode = false
                            }
                            hudButton("Save preset", bg: AppPalette.cardSurfaceElevated.opacity(0.92), border: .white.opacity(0.35)) {
                                showSavePreset = true
                            }
                            hudButton("Reset", bg: AppPalette.cardSurfaceElevated.opacity(0.92), border: AppPalette.accentRed.opacity(0.75)) {
                                confirmReset = true
                            }
                        }
                    } else if showAssistBar {
                        assistBar
                    }

                    Spacer(minLength: 8)

                    // Top-right HUD cluster
                    HStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(linkLost ? AppPalette.accentRed : AppPalette.appEmeraldBright)
                                .frame(width: 8, height: 8)
                            let fpsText = viewModel.settings.showFpsBadge ? " · \(viewModel.liveFps) fps" : ""
                            Text(linkLost ? "Reconnecting…" : "\(Int(viewModel.wifiRttMs.rounded())) ms\(fpsText)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 38)
                        .background(AppPalette.cardSurfaceElevated.opacity(0.90))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(AppPalette.cardBorder, lineWidth: 1))

                        hudButton(
                            editLayoutMode ? "Editing" : "Layout",
                            bg: AppPalette.cardSurfaceElevated.opacity(0.90),
                            border: editLayoutMode ? AppPalette.accentRed : AppPalette.cardBorder
                        ) {
                            editLayoutMode.toggle()
                        }

                        Button {
                            showRemoteSettings = true
                        } label: {
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                                .background(AppPalette.cardSurfaceElevated.opacity(0.90))
                                .clipShape(Circle())
                                .overlay(Circle().stroke(AppPalette.cardBorder, lineWidth: 1))
                        }
                        .accessibilityLabel("Remote Settings")

                        hudButton("Exit", bg: AppPalette.accentRed) {
                            macroEngine.stopPlayback()
                            viewModel.disconnect()
                            onExit()
                        }
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            OrientationCoordinator.shared.lockLandscape = true
            UIApplication.shared.isIdleTimerDisabled = viewModel.settings.keepScreenOn
            startTurboLoop()
            if viewModel.settings.showFpsBadge {
                startFpsMonitor()
            }
        }
        .onDisappear {
            OrientationCoordinator.shared.lockLandscape = false
            UIApplication.shared.isIdleTimerDisabled = false
            turboTimer?.invalidate()
            turboTimer = nil
            stopFpsMonitor()
            macroEngine.stopPlayback()
            macroEngine.resetTurboPhase()
        }
        .onChange(of: viewModel.settings.showFpsBadge) { show in
            if show { startFpsMonitor() } else { stopFpsMonitor() }
        }
        .onChange(of: viewModel.settings.keepScreenOn) { keep in
            UIApplication.shared.isIdleTimerDisabled = keep
        }
        .onChange(of: macroEngine.autoRunHoldB) { _ in pushEffectiveMask() }
        .onChange(of: macroEngine.autoDashHoldL3) { _ in pushEffectiveMask() }
        .onChange(of: macroEngine.turboA) { _ in
            if !macroEngine.turboA { macroEngine.resetTurboPhase() }
            pushEffectiveMask()
        }
        .sheet(isPresented: $showRemoteSettings) {
            RemoteSettingsSheet(
                viewModel: viewModel,
                showAssistBar: $showAssistBar,
                editLayoutMode: $editLayoutMode,
                onSavePreset: { showSavePreset = true },
                onResetLayout: { confirmReset = true }
            )
            .presentationDetents([.medium, .large])
            .preferredColorScheme(.dark)
        }
        .alert("Save Preset", isPresented: $showSavePreset) {
            TextField("Preset name", text: $presetName)
            Button("Save") {
                viewModel.savePreset(name: presetName)
                presetName = ""
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Reset Button Layout?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { viewModel.resetLayout() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Restore default control positions for the active console layout.")
        }
    }

    private var assistBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    assistPill("Dash(L3)", active: macroEngine.autoDashHoldL3, activeColor: AppPalette.appEmerald) {
                        macroEngine.toggleDashL3()
                    }
                    assistPill("Run(B)", active: macroEngine.autoRunHoldB, activeColor: AppPalette.appBlue) {
                        macroEngine.toggleAutoRun()
                    }
                    assistPill("Turbo A", active: macroEngine.turboA, activeColor: AppPalette.appGold) {
                        macroEngine.toggleTurboA()
                    }
                    assistPill("Shortcuts", active: showShortcutWheel, activeColor: AppPalette.appBlue) {
                        showShortcutWheel.toggle()
                    }
                    assistPill(macroEngine.isRecording ? "Stop Rec" : "Rec", active: macroEngine.isRecording, activeColor: AppPalette.accentRed) {
                        if macroEngine.isRecording { macroEngine.stopRecording() } else { macroEngine.startRecording() }
                    }
                    if macroEngine.isPlaying {
                        assistPill("Stop Macro", active: true, activeColor: AppPalette.accentRed) {
                            macroEngine.stopPlayback()
                        }
                    } else if macroEngine.recordedStepCount > 0 && !macroEngine.isRecording {
                        assistPill("Play (\(macroEngine.recordedStepCount))", active: false, activeColor: AppPalette.appBlue) {
                            macroEngine.playSteps(macroEngine.getRecordedSteps(), loop: true) { mask in
                                viewModel.sendButtonMask(mask)
                            }
                        }
                    }
                }
            }

            if showShortcutWheel {
                HStack(spacing: 6) {
                    ForEach(GameShortcut.allCases) { sc in
                        Button(sc.label) {
                            let steps = viewModel.activeGameProfile?.shortcuts[sc] ?? []
                            macroEngine.playSteps(steps, loop: false) { mask in
                                viewModel.sendButtonMask(mask)
                            }
                            showShortcutWheel = false
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppPalette.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(AppPalette.cardSurfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(AppPalette.cardBorder, lineWidth: 1))
                    }
                }
            }
        }
    }

    private func assistPill(_ label: String, active: Bool, activeColor: Color, action: @escaping () -> Void) -> some View {
        let fg: Color = (active && activeColor == AppPalette.appGold) ? Color(hex: 0x0A1B14) : AppPalette.textPrimary
        return Button(action: action) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(fg)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(active ? activeColor : AppPalette.cardSurface.opacity(0.90))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(active ? Color.clear : AppPalette.cardBorder, lineWidth: 1)
                )
        }
    }

    private func hudButton(_ title: String, bg: Color, border: Color = .clear, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(minHeight: 38)
                .background(bg)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(border, lineWidth: 1))
        }
    }

    private func pushEffectiveMask() {
        let effective = macroEngine.composeEffectiveMask(lastRawMask)
        if effective != lastSentMask {
            lastSentMask = effective
            viewModel.sendButtonMask(effective)
        }
    }

    private func startTurboLoop() {
        turboTimer?.invalidate()
        turboTimer = Timer.scheduledTimer(withTimeInterval: 0.085, repeats: true) { _ in
            guard macroEngine.turboA else { return }
            macroEngine.tickTurboPhase()
            pushEffectiveMask()
        }
    }

    private func startFpsMonitor() {
        stopFpsMonitor()
        fpsCounter.onUpdate = { fps in
            Task { @MainActor in
                viewModel.updateLiveFps(fps)
            }
        }
        let link = CADisplayLink(target: fpsCounter, selector: #selector(FpsCounter.tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopFpsMonitor() {
        displayLink?.invalidate()
        displayLink = nil
    }
}

private final class FpsCounter {
    var onUpdate: ((Int) -> Void)?
    private var frames = 0
    private var windowStart: CFTimeInterval = 0

    @objc func tick(_ link: CADisplayLink) {
        if windowStart == 0 {
            windowStart = link.timestamp
            return
        }
        frames += 1
        let elapsed = link.timestamp - windowStart
        if elapsed >= 0.5 {
            let fps = max(1, Int((Double(frames) / elapsed).rounded()))
            onUpdate?(fps)
            frames = 0
            windowStart = link.timestamp
        }
    }
}

private struct RemoteSettingsSheet: View {
    @ObservedObject var viewModel: GamePadViewModel
    @Binding var showAssistBar: Bool
    @Binding var editLayoutMode: Bool
    let onSavePreset: () -> Void
    let onResetLayout: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Controls") {
                    Toggle("Macro & turbo bar", isOn: $showAssistBar)
                    Toggle("Haptic feedback", isOn: Binding(
                        get: { !viewModel.settings.vibrationDisabled },
                        set: { viewModel.settings.vibrationDisabled = !$0 }
                    ))
                    if !viewModel.settings.vibrationDisabled {
                        VStack(alignment: .leading) {
                            Text("Strength: \(Int((viewModel.settings.hapticStrength * 100).rounded()))%")
                            Slider(value: $viewModel.settings.hapticStrength, in: 0.1...1.0)
                        }
                    }
                }

                Section("Layout") {
                    Toggle("Edit button positions", isOn: Binding(
                        get: { editLayoutMode },
                        set: {
                            editLayoutMode = $0
                            if $0 { dismiss() }
                        }
                    ))
                    Button("Save preset") {
                        dismiss()
                        onSavePreset()
                    }
                    Button("Reset layout", role: .destructive) {
                        dismiss()
                        onResetLayout()
                    }
                    ForEach(viewModel.savedPresets) { preset in
                        HStack {
                            Button("\(preset.name) (\(preset.consoleType.label))") {
                                viewModel.applyPreset(preset)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                viewModel.deletePreset(preset.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                        }
                    }
                }

                Section("Game Profile") {
                    ForEach(GameProfileCatalog.allProfiles) { gp in
                        Button {
                            viewModel.selectGameProfile(gp)
                        } label: {
                            HStack {
                                Text(gp.title)
                                    .foregroundStyle(AppPalette.textPrimary)
                                Spacer()
                                if viewModel.activeGameProfile?.id == gp.id {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(AppPalette.indigoBright)
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppPalette.bgDeep)
            .navigationTitle("Remote Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(AppPalette.accentRed)
                }
            }
        }
    }
}
