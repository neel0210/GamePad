import QuartzCore
import SwiftUI
import UIKit

/// Full-screen controller: HUD, layout editing, macro/turbo assist bar,
/// mouse trackpad, and session settings. Landscape is requested on appear
/// (best-effort; iPad split view keeps whatever size the system gives).
struct RemoteView: View {
    @EnvironmentObject private var model: AppModel
    var onExit: () -> Void

    @State private var editLayoutMode = false
    @State private var showAssistBar = false
    @State private var showSettings = false
    @State private var showMousePad = false
    @State private var selectedControl: ControlElementId?
    @State private var presetName = ""
    @State private var showSavePreset = false
    @State private var confirmReset = false
    @StateObject private var fpsCounter = FPSCounter()

    private var linkLost: Bool {
        model.connectionState != .connected
    }

    var body: some View {
        ZStack {
            GamepadOverlayView(
                editMode: editLayoutMode,
                linkLost: linkLost,
                showAssistBar: showAssistBar,
                topInset: 64,
                selectedControl: $selectedControl
            )
            .environmentObject(model)
            .ignoresSafeArea()

            VStack(spacing: 0) {
                hud
                Spacer()
            }

            if editLayoutMode {
                VStack {
                    Spacer()
                    editBar
                        .padding(12)
                }
            }
        }
        .background(AppPalette.bgDeep)
        .statusBarHidden(model.settings.immersiveFullscreen)
        .persistentSystemOverlays(model.settings.immersiveFullscreen ? .hidden : .automatic)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = model.settings.keepScreenOn
            requestLandscape()
            if model.settings.showFpsBadge {
                fpsCounter.start()
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            fpsCounter.stop()
            model.resetInputState(sendZero: model.connectionState == .connected)
        }
        .onChange(of: model.settings.keepScreenOn) { keepOn in
            UIApplication.shared.isIdleTimerDisabled = keepOn
        }
        .onChange(of: model.settings.showFpsBadge) { show in
            if show {
                fpsCounter.start()
            } else {
                fpsCounter.stop()
            }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                SettingsView()
                    .environmentObject(model)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showSettings = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showMousePad) {
            MousePadView()
                .environmentObject(model)
        }
        .alert("Save preset", isPresented: $showSavePreset) {
            TextField("Preset name", text: $presetName)
            Button("Save") {
                model.savePreset(rawName: presetName)
                presetName = ""
            }
            Button("Cancel", role: .cancel) { presetName = "" }
        }
        .confirmationDialog(
            "Reset Button Layout?",
            isPresented: $confirmReset,
            titleVisibility: .visible
        ) {
            Button("Reset", role: .destructive) {
                model.resetLayout()
                selectedControl = nil
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Restore default control positions for the active console layout.")
        }
    }

    private var hud: some View {
        ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 10) {
            Circle()
                .fill(linkLost ? AppPalette.accentRed : AppPalette.emerald)
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.activeHostName ?? "GamePad Remote")
                    .font(.subheadline.bold())
                    .foregroundColor(AppPalette.textPrimary)
                    .lineLimit(1)
                Text(hudSubtitle)
                    .font(.caption)
                    .foregroundColor(AppPalette.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            if model.settings.showFpsBadge {
                Text("\(fpsCounter.fps) FPS")
                    .font(.caption.bold().monospacedDigit())
                    .foregroundColor(AppPalette.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(AppPalette.cardSurfaceElevated.opacity(0.9))
                    .clipShape(Capsule())
                    .accessibilityLabel("\(fpsCounter.fps) frames per second")
            }
            hudButton(
                label: editLayoutMode ? "Editing" : "Layout",
                systemImage: "move.3d",
                active: editLayoutMode
            ) {
                editLayoutMode.toggle()
                if editLayoutMode {
                    model.resetInputState(sendZero: model.connectionState == .connected)
                }
            }
            hudButton(
                label: "Macro",
                systemImage: "bolt.fill",
                active: showAssistBar
            ) {
                showAssistBar.toggle()
            }
            hudButton(label: "Mouse", systemImage: "computermouse.fill", active: false) {
                showMousePad = true
            }
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .foregroundColor(AppPalette.textPrimary)
                    .padding(10)
                    .background(AppPalette.cardSurfaceElevated.opacity(0.9))
                    .clipShape(Circle())
                    .accessibilityLabel("Remote settings")
            }
            Button {
                model.disconnect()
                onExit()
            } label: {
                Text("Exit")
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(AppPalette.accentRed)
                    .clipShape(Capsule())
            }
            .accessibilityLabel("Disconnect and exit controller")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        }
        .background(Color.black.opacity(0.28))
    }

    private var hudSubtitle: String {
        switch model.connectionState {
        case .connected:
            return "\(model.profile.consoleType.label) · \(String(format: "%.0f", model.latencyMs)) ms"
        case .connecting:
            return "Connecting…"
        case .reconnecting:
            return "Reconnecting…"
        case .disconnected:
            return "Disconnected"
        }
    }

    private func hudButton(
        label: String,
        systemImage: String,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(label, systemImage: systemImage)
                .font(.caption.bold())
                .foregroundColor(active ? .white : AppPalette.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    active
                        ? AppPalette.accentRed
                        : AppPalette.cardSurfaceElevated.opacity(0.9)
                )
                .clipShape(Capsule())
                .overlay(Capsule().stroke(AppPalette.cardBorder, lineWidth: 1))
        }
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var editBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 12) {
            Button("Done") { editLayoutMode = false }
                .buttonStyle(.borderedProminent)
                .tint(AppPalette.accentRed)
            Button("Save preset") { showSavePreset = true }
                .buttonStyle(.bordered)
                .tint(.white)
            Button("Reset", role: .destructive) { confirmReset = true }
                .buttonStyle(.bordered)
            if let selected = selectedControl,
               let placement = model.profile.placements.first(where: { $0.id == selected }) {
                Text("\(selected.label) · \(String(format: "%.1f", placement.scale))x · \(Int(placement.opacity * 100))%")
                    .font(.caption)
                    .foregroundColor(AppPalette.textSecondary)
                Slider(
                    value: Binding(
                        get: { placement.scale },
                        set: {
                            model.updateControlScaleAndOpacity(
                                id: selected, scale: $0, opacity: placement.opacity
                            )
                        }
                    ),
                    in: 0.5...1.6
                )
                .frame(maxWidth: 160)
                .tint(AppPalette.accentRed)
                .accessibilityLabel("Selected control scale")
                Slider(
                    value: Binding(
                        get: { placement.opacity },
                        set: {
                            model.updateControlScaleAndOpacity(
                                id: selected, scale: placement.scale, opacity: $0
                            )
                        }
                    ),
                    in: 0.2...1
                )
                .frame(maxWidth: 160)
                .tint(AppPalette.accentRed)
                .accessibilityLabel("Selected control opacity")
            } else {
                Text("Drag controls to reposition them.")
                    .font(.caption)
                    .foregroundColor(AppPalette.textSecondary)
            }
            Spacer()
        }
        .padding(12)
        }
        .background(Color.black.opacity(0.45))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func requestLandscape() {
        guard let scene = UIApplication.shared.connectedScenes
            .first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene else {
            return
        }
        let preferences = UIWindowScene.GeometryPreferences.iOS(
            interfaceOrientations: .landscape
        )
        scene.requestGeometryUpdate(preferences) { _ in
            // Best-effort: iPad split view and rotation lock may decline.
        }
    }
}

/// Mouse trackpad: drag to move, tap buttons to click, two-finger-style
/// scroll buttons send wheel events. Uses the same MOUSE_EVENT payloads the
/// Android client defines (action 0 move, 3 click, 4 scroll).
struct MousePadView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var lastLocation: CGPoint?
    @State private var accumulated: CGSize = .zero

    var body: some View {
        NavigationStack {
            ScrollView {
            VStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(AppPalette.cardSurface)
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(AppPalette.cardBorder, lineWidth: 1)
                    VStack(spacing: 8) {
                        Image(systemName: "computermouse.fill")
                            .font(.largeTitle)
                            .foregroundColor(AppPalette.textMuted)
                        Text("Drag to move the pointer")
                            .font(.subheadline)
                            .foregroundColor(AppPalette.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 260)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if let last = lastLocation {
                                accumulated.width += value.location.x - last.x
                                accumulated.height += value.location.y - last.y
                                let dx = Int16(clamping: Int(accumulated.width.rounded()))
                                let dy = Int16(clamping: Int(accumulated.height.rounded()))
                                if dx != 0 || dy != 0 {
                                    model.sendMouseMove(dx: dx, dy: dy)
                                    accumulated.width -= CGFloat(dx)
                                    accumulated.height -= CGFloat(dy)
                                }
                            }
                            lastLocation = value.location
                        }
                        .onEnded { _ in
                            lastLocation = nil
                            accumulated = .zero
                        }
                )
                .accessibilityLabel("Mouse trackpad")
                .accessibilityHint("Drag to move the computer pointer")

                HStack(spacing: 12) {
                    Button("Left click") {
                        model.sendMouseClick(button: MouseEventPayload.buttonLeft)
                        model.triggerHaptic(.face)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppPalette.accentRed)
                    .frame(maxWidth: .infinity)
                    Button("Right click") {
                        model.sendMouseClick(button: MouseEventPayload.buttonRight)
                        model.triggerHaptic(.face)
                    }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                }
                HStack(spacing: 12) {
                    Button {
                        model.sendMouseScroll(dx: 0, dy: 120)
                    } label: {
                        Label("Scroll up", systemImage: "chevron.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button {
                        model.sendMouseScroll(dx: 0, dy: -120)
                    } label: {
                        Label("Scroll down", systemImage: "chevron.down")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                Spacer()
            }
            .padding(16)
            }
            .background(AppPalette.bgDeep)
            .navigationTitle("Mouse")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

@MainActor
final class FPSCounter: ObservableObject {
    @Published private(set) var fps: Int = 0

    private var displayLink: CADisplayLink?
    private var frameCount = 0
    private var windowStart: CFTimeInterval = 0

    func start() {
        guard displayLink == nil else { return }
        frameCount = 0
        windowStart = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc nonisolated private func tick(_ link: CADisplayLink) {
        // CADisplayLink fires on the main run loop it was added to.
        MainActor.assumeIsolated {
            frameCount += 1
            let elapsed = link.timestamp - windowStart
            if elapsed >= 0.5 {
                fps = max(1, Int((Double(frameCount) / elapsed).rounded()))
                frameCount = 0
                windowStart = link.timestamp
            }
        }
    }
}
