#if os(iOS)
import SwiftUI
import UIKit
import GamePadCore

struct GamepadView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    @State private var editMode = false
    @State private var selectedControlId: ControlElementId?
    @State private var showRemoteSettings = false
    @State private var showFullSettings = false
    @State private var showSavePreset = false
    @State private var showResetConfirm = false
    @State private var showAssistBar = false
    @State private var showActivation = false
    @State private var dragOrigins: [ControlElementId: CGPoint] = [:]
    @State private var rotateHintDismissed = false
    @State private var lastTouchAt = Date()
    @State private var isIdleDimmed = false

    private var pal: ThemePaletteHex { appState.palette }
    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private let gridStep: Double = 1.0 / 40.0

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let isPortrait = size.height > size.width
            let vScale = viewportScale(for: size)
            let compactHud = size.width < 600
            let compactEdit = size.width < 680
            let hideTouch = appState.touchOverlayHidden && !editMode && appState.connectedPhysicalControllerName != nil
            let shownPlacements = appState.displayPlacements

            ZStack {
                ControllerThemeBackdrop(theme: appState.effectiveTheme, palette: pal)
                    .equatable()
                    .ignoresSafeArea()

                if editMode {
                    EditGridOverlay()
                        .contentShape(Rectangle())
                        .onTapGesture { selectedControlId = nil }
                        .transition(.opacity)
                }

                if hideTouch {
                    physicalControllerStandby
                        .transition(.opacity)
                } else {
                    ForEach(shownPlacements) { placement in
                        let pos = clampedPosition(for: placement, in: size, viewportScale: vScale)
                        controlView(for: placement, in: size, viewportScale: vScale)
                            .position(pos)
                    }
                    .transition(.opacity)
                }

                // Exact Android HUD: Top-left Edit actions or Assist bar, Top-right Latency + Layout + Settings + Exit
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: compactHud ? 6 : 10) {
                        if editMode {
                            editActionsBar
                        } else if showAssistBar {
                            GameAssistBar(macroEngine: appState.macroEngine)
                        }
                        Spacer(minLength: 4)
                        topRightHud(compact: compactHud)
                    }

                    if editMode, selectedControlId != nil {
                        selectedControlSliders(compact: compactEdit)
                            .frame(maxWidth: .infinity)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    Spacer()
                }
                .padding(.horizontal, isPad ? 16 : 12)
                .padding(.top, isPad ? 10 : 8)

                if isPhone && isPortrait && !rotateHintDismissed && !editMode && !hideTouch {
                    rotateHint
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: hideTouch)
            .onAppear {
                appState.setLayoutOrientation(isPortrait: isPortrait)
                markTouched()
            }
            .onChange(of: isPortrait) { portrait in
                dragOrigins = [:]
                appState.setLayoutOrientation(isPortrait: portrait)
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: .all)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if !editMode && !isIdleDimmed && Date().timeIntervalSince(lastTouchAt) >= 6.0 {
                    withAnimation(.easeInOut(duration: 0.35)) {
                        isIdleDimmed = true
                    }
                }
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active {
                appState.releaseTouchInputs()
            }
        }
        .sheet(isPresented: $showRemoteSettings) {
            RemoteSettingsDialog(
                showAssistBar: $showAssistBar,
                onStartEditLayout: {
                    showRemoteSettings = false
                    if !editMode { toggleEditMode() }
                },
                onOpenFullSettings: {
                    showRemoteSettings = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                        showFullSettings = true
                    }
                },
                onOpenActivation: {
                    showRemoteSettings = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                        showActivation = true
                    }
                }
            )
            .environmentObject(appState)
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showFullSettings) {
            SettingsView()
                .environmentObject(appState)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showActivation) {
            ActivationView()
                .environmentObject(appState)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showSavePreset) {
            SavePresetSheet { name, game in
                appState.savePreset(name: name, gameTitle: game)
            }
            .presentationDetents([.height(340)])
            .presentationDragIndicator(.visible)
        }
        .alert(
            appState.peerVersionNotice?.localIsOlder == true ? "Remote update recommended" : "Host version mismatch",
            isPresented: Binding(
                get: { appState.peerVersionNotice != nil },
                set: { if !$0 { appState.dismissPeerVersionNotice() } }
            )
        ) {
            if appState.peerVersionNotice?.localIsOlder == true {
                if case let .available(_, releaseUrl, ipaUrl) = appState.updater.status {
                    Button("Update Remote") {
                        openURL(ipaUrl ?? releaseUrl)
                        appState.dismissPeerVersionNotice()
                    }
                } else {
                    Button("Check Update") {
                        appState.updater.checkForUpdates()
                        appState.dismissPeerVersionNotice()
                    }
                }
            }
            Button("Later", role: .cancel) {
                appState.dismissPeerVersionNotice()
            }
        } message: {
            if let notice = appState.peerVersionNotice {
                Text("Remote is v\(notice.localVersion), Host is v\(notice.peerVersion). Update for best compatibility.")
            }
        }
        .confirmationDialog(
            "Reset Button Layout?",
            isPresented: $showResetConfirm,
            titleVisibility: .visible
        ) {
            Button("Reset", role: .destructive) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    appState.resetPlacements()
                }
                selectedControlId = nil
                dragOrigins = [:]
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Restore default control positions for the active console layout.")
        }
    }

    private func markTouched() {
        lastTouchAt = Date()
        if isIdleDimmed {
            withAnimation(.easeOut(duration: 0.12)) {
                isIdleDimmed = false
            }
        }
    }

    // MARK: - Responsive sizing & safe bounds

    private func viewportScale(for size: CGSize) -> CGFloat {
        let shortSide = min(size.width, size.height)
        let widthFactor = size.width / 720.0
        let heightFactor = shortSide / 390.0
        if isPad {
            let raw = min(widthFactor, heightFactor)
            return min(1.24, max(0.78, 0.92 + (raw - 0.85) * 0.36))
        }
        let raw = min(widthFactor * 1.05, heightFactor)
        return min(1.06, max(0.78, raw))
    }

    private func controlSize(for placement: ControlPlacement, viewportScale: CGFloat) -> CGSize {
        let s = CGFloat(placement.scale) * viewportScale
        return ControllerElementVisual.size(for: placement.id, scale: s)
    }

    private func clampedPosition(
        for placement: ControlPlacement,
        in size: CGSize,
        viewportScale: CGFloat
    ) -> CGPoint {
        let dim = controlSize(for: placement, viewportScale: viewportScale)
        let edgePad: CGFloat = isPad ? 12 : 6
        let topClearance: CGFloat = (isPad ? 56 : 46) + dim.height / 2
        let minX = min(size.width / 2, dim.width / 2 + edgePad)
        let maxX = max(minX, size.width - dim.width / 2 - edgePad)
        let minY = min(size.height / 2, topClearance)
        let maxY = max(minY, size.height - dim.height / 2 - edgePad)

        let rawX = CGFloat(placement.xNorm) * size.width
        let rawY = CGFloat(placement.yNorm) * size.height
        return CGPoint(
            x: min(maxX, max(minX, rawX)),
            y: min(maxY, max(minY, rawY))
        )
    }

    // MARK: - Android Top-Left Edit Actions & Top-Right HUD

    private var editActionsBar: some View {
        HStack(spacing: 8) {
            Button("Done") {
                toggleEditMode()
            }
            .font(.system(size: 13, weight: .bold))
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background(AppPalette.accentRed, in: Capsule())

            Button("Save preset") {
                appState.savePlacements()
                showSavePreset = true
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .background(AppPalette.cardSurfaceElevated.opacity(0.9), in: Capsule())
            .overlay(Capsule().strokeBorder(AppPalette.cardBorder, lineWidth: 1))

            Button("Reset") {
                showResetConfirm = true
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(.white)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .background(AppPalette.cardSurfaceElevated.opacity(0.9), in: Capsule())
            .overlay(Capsule().strokeBorder(AppPalette.accentRed.opacity(0.7), lineWidth: 1))
        }
    }

    private func topRightHud(compact: Bool) -> some View {
        HStack(spacing: compact ? 6 : 8) {
            // Latency + optional FPS pill (exact Android RemoteScreen)
            HStack(spacing: 6) {
                Circle()
                    .fill(appState.hostAlive ? AppPalette.appEmeraldBright : AppPalette.accentRed)
                    .frame(width: 8, height: 8)
                Text(hudStatusText)
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundColor(.white)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 34)
            .background(AppPalette.cardSurfaceElevated.opacity(0.90), in: Capsule())
            .overlay(Capsule().strokeBorder(AppPalette.cardBorder, lineWidth: 1))

            if appState.connectedPhysicalControllerName != nil {
                Button {
                    appState.touchOverlayHidden.toggle()
                    if appState.touchOverlayHidden {
                        editMode = false
                        appState.releaseTouchInputs()
                    }
                } label: {
                    Image(systemName: appState.touchOverlayHidden ? "eye" : "eye.slash")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(appState.touchOverlayHidden ? AppPalette.indigoBright : .white)
                        .frame(width: 34, height: 34)
                        .background(AppPalette.cardSurfaceElevated.opacity(0.90), in: Circle())
                        .overlay(Circle().strokeBorder(AppPalette.cardBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(appState.touchOverlayHidden ? "Show touch controls" : "Hide touch controls")
            }

            // Layout toggle pill
            Button {
                toggleEditMode()
            } label: {
                Text(editMode ? "Editing" : "Layout")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 34)
                    .background(AppPalette.cardSurfaceElevated.opacity(0.90), in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(editMode ? AppPalette.accentRed : AppPalette.cardBorder, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)

            // Remote Settings gear circle (opens 3-tab RemoteSettingsDialog)
            Button {
                markTouched()
                showRemoteSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .background(AppPalette.cardSurfaceElevated.opacity(0.90), in: Circle())
                    .overlay(Circle().strokeBorder(AppPalette.cardBorder, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remote Settings")

            // Exit button (exact Android AccentRedBtn)
            Button {
                if editMode { appState.savePlacements() }
                appState.disconnect()
            } label: {
                Text("Exit")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 34)
                    .background(AppPalette.accentRedBtn, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private var hudStatusText: String {
        if !appState.hostAlive {
            return "Reconnecting…"
        }
        let base = appState.rttMs.map { "\($0) ms" } ?? appState.connectedHostName
        if appState.showFpsBadge {
            return "\(base) · \(appState.liveFps) fps"
        }
        return base
    }

    @ViewBuilder
    private func selectedControlSliders(compact: Bool) -> some View {
        if let id = selectedControlId,
           let idx = appState.placements.firstIndex(where: { $0.id == id }) {
            let content = Group {
                if compact {
                    VStack(spacing: 6) {
                        HStack {
                            Text("\(id.editorName) · \(Int(appState.placements[idx].scale * 100))% · \(Int(appState.placements[idx].opacity * 100))%")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(AppPalette.textPrimary)
                            Spacer()
                        }
                        HStack(spacing: 12) {
                            Slider(value: $appState.placements[idx].scale, in: 0.6...1.6)
                            Slider(value: $appState.placements[idx].opacity, in: 0.2...1.0)
                        }
                    }
                } else {
                    HStack(spacing: 12) {
                        Text(id.editorName)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(AppPalette.indigoBright)
                            .frame(minWidth: 64, alignment: .leading)
                        Text("Scale")
                            .font(.system(size: 11))
                            .foregroundColor(AppPalette.textSecondary)
                        Slider(value: $appState.placements[idx].scale, in: 0.6...1.6)
                            .frame(maxWidth: 140)
                        Text("Opacity")
                            .font(.system(size: 11))
                            .foregroundColor(AppPalette.textSecondary)
                        Slider(value: $appState.placements[idx].opacity, in: 0.2...1.0)
                            .frame(maxWidth: 120)
                    }
                }
            }

            content
                .tint(AppPalette.indigoBright)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: 620)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(AppPalette.cardSurface.opacity(0.94))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(AppPalette.cardBorder, lineWidth: 1)
                )
        }
    }

    private func toggleEditMode() {
        withAnimation(.easeInOut(duration: 0.18)) {
            editMode.toggle()
            if editMode {
                isIdleDimmed = false
                appState.touchOverlayHidden = false
                appState.releaseTouchInputs()
            } else {
                selectedControlId = nil
                dragOrigins = [:]
                appState.savePlacements()
                markTouched()
            }
        }
        appState.tapHaptic(.light)
    }

    // MARK: - Controls

    @ViewBuilder
    private func controlView(
        for placement: ControlPlacement,
        in size: CGSize,
        viewportScale: CGFloat
    ) -> some View {
        let isSelected = editMode && selectedControlId == placement.id
        let effectiveOpacity = editMode
            ? 0.95
            : (isIdleDimmed ? placement.opacity * 0.45 : placement.opacity)

        controlBody(for: placement, viewportScale: viewportScale)
            .allowsHitTesting(!editMode)
            .opacity(effectiveOpacity)
            .overlay {
                if editMode {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isSelected ? AppPalette.accentRed.opacity(0.14) : Color.white.opacity(0.001))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(
                                    isSelected ? AppPalette.accentRed : Color.white.opacity(0.4),
                                    style: StrokeStyle(lineWidth: isSelected ? 2 : 1.5, dash: isSelected ? [] : [5, 4])
                                )
                        )
                        .padding(-5)
                        .contentShape(Rectangle())
                        .gesture(editDrag(for: placement, in: size))
                }
            }
            .scaleEffect(isSelected ? 1.04 : 1)
            .animation(.easeOut(duration: 0.12), value: isSelected)
    }

    @ViewBuilder
    private func controlBody(for p: ControlPlacement, viewportScale: CGFloat) -> some View {
        let effectiveScale = CGFloat(p.scale) * viewportScale
        switch p.id {
        case .leftStick:
            AndroidThumbStick(scale: effectiveScale, palette: pal) { x, y in
                markTouched()
                if !editMode || (x == 0 && y == 0) { appState.setLeftStick(x: x, y: y) }
            }
        case .rightStick:
            AndroidThumbStick(scale: effectiveScale, palette: pal) { x, y in
                markTouched()
                if !editMode || (x == 0 && y == 0) { appState.setRightStick(x: x, y: y) }
            }
        case .dpad:
            AndroidDPad(scale: effectiveScale, palette: pal) { dx, dy in
                markTouched()
                if !editMode || (dx == 0 && dy == 0) { appState.setDpad(dx: dx, dy: dy) }
            }
        case .ndsTouch:
            AndroidNdsTouchPad(scale: effectiveScale, palette: pal) { payload in
                markTouched()
                if !editMode { appState.sendNdsTouch(payload) }
            }
        case .fastForward:
            AndroidFastForwardButton(
                macroEngine: appState.macroEngine,
                scale: effectiveScale,
                palette: pal
            ) {
                markTouched()
                if !editMode { appState.toggleFastForward() }
            }
        default:
            AndroidActionButton(id: p.id, scale: effectiveScale, palette: pal) { pressed in
                markTouched()
                if !editMode || !pressed { appState.setButton(p.id.buttonMask, pressed: pressed) }
            }
        }
    }

    private func editDrag(for displayPlacement: ControlPlacement, in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                guard size.width > 0, size.height > 0,
                      let idx = appState.placements.firstIndex(where: { $0.id == displayPlacement.id }) else { return }
                let id = displayPlacement.id
                if selectedControlId != id { selectedControlId = id }

                let origin: CGPoint
                if value.translation == .zero || dragOrigins[id] == nil {
                    origin = CGPoint(x: displayPlacement.xNorm, y: displayPlacement.yNorm)
                    dragOrigins[id] = origin
                } else {
                    origin = dragOrigins[id] ?? .zero
                }

                let rawVisX = min(0.96, max(0.04, origin.x + value.translation.width / size.width))
                let rawVisY = min(0.95, max(0.08, origin.y + value.translation.height / size.height))
                let snappedX = (rawVisX / gridStep).rounded() * gridStep
                let snappedY = (rawVisY / gridStep).rounded() * gridStep
                let storedX = appState.leftHanded ? (1.0 - snappedX) : snappedX
                appState.placements[idx].xNorm = min(0.96, max(0.04, storedX))
                appState.placements[idx].yNorm = min(0.95, max(0.08, snappedY))
            }
            .onEnded { _ in
                dragOrigins[displayPlacement.id] = nil
            }
    }

    // MARK: - Physical controller standby & Portrait hint

    private var physicalControllerStandby: some View {
        SectionCard(padding: 22) {
            VStack(spacing: 12) {
                LogoBadge(size: 44)
                Text(appState.connectedPhysicalControllerName ?? "Hardware Controller")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(AppPalette.textPrimary)
                Text("Touch overlay hidden. Input is streaming from your controller.")
                    .font(.system(size: 13))
                    .foregroundColor(AppPalette.textSecondary)
                    .multilineTextAlignment(.center)
                Button("Show Touch Controls") {
                    appState.touchOverlayHidden = false
                }
                .buttonStyle(AndroidOutlineButtonStyle())
                .padding(.top, 4)
            }
            .frame(maxWidth: 300)
        }
        .frame(maxWidth: 340)
    }

    private var rotateHint: some View {
        ZStack {
            Color.black.opacity(0.65).ignoresSafeArea()
            SectionCard(padding: 22) {
                VStack(spacing: 12) {
                    Image(systemName: "rotate.right")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundColor(AppPalette.indigoBright)
                    Text("Rotate to Landscape")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(AppPalette.textPrimary)
                    Text("Turn your iPhone sideways for the full landscape controller.")
                        .font(.system(size: 13))
                        .foregroundColor(AppPalette.textSecondary)
                        .multilineTextAlignment(.center)
                    Button("Continue in Portrait") {
                        withAnimation { rotateHintDismissed = true }
                    }
                    .buttonStyle(AndroidOutlineButtonStyle())
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: 320)
            .padding(24)
        }
    }
}

// MARK: - Exact Android GameAssistBar (Turbo, Hold, Macro Rec/Play/Loop, Shortcuts)

private struct GameAssistBar: View {
    @EnvironmentObject var appState: AppState
    @ObservedObject var macroEngine: MacroEngine
    @State private var showConfig = false
    @State private var showShortcuts = false

    private let configurableButtons: [(String, UInt32)] = [
        ("A", ButtonMask.a), ("B", ButtonMask.b), ("X", ButtonMask.x), ("Y", ButtonMask.y),
        ("L", ButtonMask.l), ("R", ButtonMask.r), ("ZL", ButtonMask.zl), ("ZR", ButtonMask.zr)
    ]

    private let holdButtons: [(String, UInt32)] = [
        ("A", ButtonMask.a), ("B", ButtonMask.b), ("X", ButtonMask.x), ("Y", ButtonMask.y),
        ("L", ButtonMask.l), ("R", ButtonMask.r), ("ZL", ButtonMask.zl), ("ZR", ButtonMask.zr),
        ("L3", ButtonMask.l3), ("R3", ButtonMask.r3)
    ]

    private let bindOptions: [(String, UInt32)] = [
        ("None", 0), ("L3", ButtonMask.l3), ("R3", ButtonMask.r3),
        ("HOME", ButtonMask.home), ("ZL", ButtonMask.zl), ("ZR", ButtonMask.zr)
    ]

    var body: some View {
        let st = macroEngine.assistState
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    assistChip("Dash(L3)", active: st.autoDashHoldL3) {
                        macroEngine.toggleDashL3()
                        appState.tapHaptic(.light)
                    }
                    assistChip("Run(B)", active: st.autoRunHoldB) {
                        macroEngine.toggleAutoRun()
                        appState.tapHaptic(.light)
                    }
                    assistChip(st.turboEnabled ? "Turbo \(st.turboRateHz)Hz" : "Turbo", active: st.turboEnabled) {
                        macroEngine.toggleTurbo()
                        appState.tapHaptic(.light)
                    }
                    assistChip("Config", active: showConfig) {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            showConfig.toggle()
                            if showConfig { showShortcuts = false }
                        }
                    }
                    assistChip("Shortcuts", active: showShortcuts) {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            showShortcuts.toggle()
                            if showShortcuts { showConfig = false }
                        }
                    }
                    assistChip(st.isRecordingMacro ? "Stop Rec" : "Rec", active: st.isRecordingMacro, tint: AppPalette.accentRed) {
                        if st.isRecordingMacro {
                            macroEngine.stopRecording()
                        } else {
                            macroEngine.startRecording()
                        }
                        appState.tapHaptic(.light)
                    }
                    if st.recordedStepCount > 0 {
                        assistChip(st.isPlayingMacro ? "Stop Macro" : "Play (\(st.recordedStepCount))", active: st.isPlayingMacro, tint: AppPalette.appEmerald) {
                            if st.isPlayingMacro {
                                macroEngine.stopPlayback()
                            } else {
                                macroEngine.playRecorded()
                            }
                            appState.tapHaptic(.light)
                        }
                        assistChip("Loop", active: st.macroLoop) {
                            macroEngine.toggleMacroLoop()
                        }
                    }
                }
            }
            .frame(maxWidth: 460)

            if showConfig {
                assistConfigPanel(st)
                    .transition(.opacity)
            }

            if showShortcuts {
                shortcutsPanel
                    .transition(.opacity)
            }
        }
    }

    private func assistChip(_ title: String, active: Bool, tint: Color = AppPalette.indigoPill, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .frame(minHeight: 30)
                .background(
                    Capsule().fill(active ? tint : AppPalette.cardSurfaceElevated.opacity(0.9))
                )
                .overlay(
                    Capsule().strokeBorder(active ? tint.opacity(0.9) : AppPalette.cardBorder, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func assistConfigPanel(_ st: AssistState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Turbo buttons")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(AppPalette.textSecondary)
                Spacer()
                Button("\(st.turboRateHz) Hz ↻") {
                    macroEngine.cycleTurboRate()
                }
                .font(.system(size: 11.5, weight: .bold))
                .foregroundColor(AppPalette.indigoBright)
                .buttonStyle(.plain)
            }
            FlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                ForEach(configurableButtons, id: \.0) { name, mask in
                    let on = st.turboButtons.contains(mask)
                    Button(name) { macroEngine.toggleTurboButton(mask) }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(on ? .white : AppPalette.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(on ? AppPalette.indigoShell : AppPalette.cardInset))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? AppPalette.indigoBright : AppPalette.cardBorder, lineWidth: 1))
                        .buttonStyle(.plain)
                }
            }

            Text("Hold buttons")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(AppPalette.textSecondary)
            FlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                ForEach(holdButtons, id: \.0) { name, mask in
                    let on = st.heldButtons.contains(mask)
                    Button(name) { macroEngine.toggleHeldButton(mask) }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(on ? .white : AppPalette.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(on ? AppPalette.appEmerald : AppPalette.cardInset))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? AppPalette.appEmeraldBright : AppPalette.cardBorder, lineWidth: 1))
                        .buttonStyle(.plain)
                }
            }

            Text("Macro key bind")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(AppPalette.textSecondary)
            FlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                ForEach(bindOptions, id: \.0) { name, mask in
                    let on = st.macroBindMask == mask
                    Button(name) { macroEngine.setMacroBind(mask) }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(on ? .white : AppPalette.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(on ? AppPalette.indigoShell : AppPalette.cardInset))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? AppPalette.indigoBright : AppPalette.cardBorder, lineWidth: 1))
                        .buttonStyle(.plain)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: 320, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppPalette.cardSurface.opacity(0.95)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(AppPalette.cardBorder, lineWidth: 1))
    }

    private var shortcutsPanel: some View {
        HStack(spacing: 6) {
            ForEach(GameShortcut.allCases) { sc in
                Button(sc.label) {
                    appState.triggerGameShortcut(sc)
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(AppPalette.indigoShell))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(AppPalette.indigoBright, lineWidth: 1))
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppPalette.cardSurface.opacity(0.95)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(AppPalette.cardBorder, lineWidth: 1))
    }
}

// MARK: - Exact Android 3-Tab RemoteSettingsDialog (Controls | Layout | Profile)

private enum RemoteSettingsTab: String, CaseIterable, Identifiable {
    case controls = "Controls"
    case layout = "Layout"
    case profile = "Profile"
    var id: String { rawValue }
}

private struct RemoteSettingsDialog: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @Binding var showAssistBar: Bool
    let onStartEditLayout: () -> Void
    let onOpenFullSettings: () -> Void
    let onOpenActivation: () -> Void

    @State private var tab: RemoteSettingsTab = .controls
    @State private var showSavePreset = false
    @State private var showClipboardAlert = false
    @State private var clipboardInput = ""

    var body: some View {
        ZStack {
            AppPalette.bgDeep.ignoresSafeArea()

            VStack(spacing: 0) {
                // Header
                HStack {
                    Text("Controller Settings")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(AppPalette.textPrimary)
                    Spacer()
                    Button("Done") { dismiss() }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(AppPalette.indigoBright)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 10).fill(AppPalette.cardSurfaceElevated))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(AppPalette.cardBorder, lineWidth: 1))
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 10)

                // 3-tab selector (Controls | Layout | Profile)
                HStack(spacing: 6) {
                    ForEach(RemoteSettingsTab.allCases) { t in
                        let selected = tab == t
                        Button(t.rawValue) {
                            withAnimation(.easeInOut(duration: 0.15)) { tab = t }
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(selected ? .white : AppPalette.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(selected ? AppPalette.indigoShell : AppPalette.cardSurfaceElevated)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(selected ? AppPalette.indigoBright : AppPalette.cardBorder, lineWidth: 1)
                        )
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 12)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch tab {
                        case .controls: controlsTab
                        case .layout: layoutTab
                        case .profile: profileTab
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 22)
                }
            }
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $showSavePreset) {
            SavePresetSheet { name, game in
                appState.savePreset(name: name, gameTitle: game)
            }
            .presentationDetents([.height(340)])
            .presentationDragIndicator(.visible)
        }
        .alert("Send clipboard to host", isPresented: $showClipboardAlert) {
            TextField("Text to send", text: $clipboardInput)
            Button("Send") {
                appState.sendClipboard(clipboardInput)
                clipboardInput = ""
            }
            Button("Cancel", role: .cancel) { clipboardInput = "" }
        }
    }

    private var controlsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionCard(padding: 16) {
                VStack(spacing: 0) {
                    Toggle("Haptic feedback", isOn: $appState.hapticsEnabled)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(AppPalette.textPrimary)
                        .tint(AppPalette.indigoBright)
                        .padding(.vertical, 6)

                    Divider().background(AppPalette.cardBorder)

                    Toggle("Assist & macro bar", isOn: $showAssistBar)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(AppPalette.textPrimary)
                        .tint(AppPalette.indigoBright)
                        .padding(.vertical, 6)

                    Divider().background(AppPalette.cardBorder)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Dead zone").font(.system(size: 13.5, weight: .semibold)).foregroundColor(AppPalette.textPrimary)
                            Spacer()
                            Text("\(Int((appState.deadZone * 100).rounded()))%").font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundColor(AppPalette.indigoBright)
                        }
                        Slider(value: $appState.deadZone, in: 0.05...0.35).tint(AppPalette.indigoBright)
                    }
                    .padding(.vertical, 6)

                    Divider().background(AppPalette.cardBorder)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Stick sensitivity").font(.system(size: 13.5, weight: .semibold)).foregroundColor(AppPalette.textPrimary)
                            Spacer()
                            Text(String(format: "%.1f×", appState.stickSensitivity)).font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundColor(AppPalette.indigoBright)
                        }
                        Slider(value: $appState.stickSensitivity, in: 0.5...2.0).tint(AppPalette.indigoBright)
                    }
                    .padding(.vertical, 6)
                }
            }

            SectionCard(padding: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("Gyro Aiming")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(AppPalette.textPrimary)
                        ProBadge()
                    }
                    if !appState.gyroAvailable {
                        Text("No gyroscope sensor on this device.")
                            .font(.system(size: 12.5))
                            .foregroundColor(AppPalette.textSecondary)
                    } else if !appState.isProUnlocked {
                        Text("Activate GamePad Pro to unlock gyro aiming.")
                            .font(.system(size: 12.5))
                            .foregroundColor(AppPalette.textSecondary)
                        Button("Activate Pro", action: onOpenActivation)
                            .buttonStyle(AndroidFillButtonStyle(background: AppPalette.indigoPill, foreground: .white, minHeight: 40))
                    } else {
                        Toggle("Enable gyro aiming", isOn: $appState.gyroEnabled)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppPalette.textPrimary)
                            .tint(AppPalette.indigoBright)
                        if appState.gyroEnabled {
                            HStack {
                                Text("Sensitivity").font(.system(size: 13)).foregroundColor(AppPalette.textSecondary)
                                Spacer()
                                Text(String(format: "%.1f×", appState.gyroSensitivity)).font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundColor(AppPalette.indigoBright)
                            }
                            Slider(value: $appState.gyroSensitivity, in: 0.2...3.0).tint(AppPalette.indigoBright)
                            Button("Recenter gyro") { appState.recenterGyro() }
                                .buttonStyle(AndroidOutlineButtonStyle(minHeight: 38))
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                Button("Edit button layout", action: onStartEditLayout)
                    .buttonStyle(AndroidFillButtonStyle(background: AppPalette.indigoShell, foreground: .white, minHeight: 42))
                Button("All settings ›", action: onOpenFullSettings)
                    .buttonStyle(AndroidOutlineButtonStyle(foreground: AppPalette.indigoBright, minHeight: 42))
            }
        }
    }

    private var layoutTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionCard(padding: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Console layout")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(AppPalette.textPrimary)
                    FlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(ConsoleLayoutType.allCases) { layout in
                            let selected = appState.consoleLayout == layout
                            Button(layout.shortLabel) {
                                appState.consoleLayout = layout
                                appState.tapHaptic(.light)
                            }
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(selected ? .white : AppPalette.textPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? AppPalette.indigoShell : AppPalette.cardSurfaceElevated))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? AppPalette.indigoBright : AppPalette.cardBorder, lineWidth: selected ? 1.5 : 1))
                            .buttonStyle(.plain)
                        }
                    }

                    Divider().background(AppPalette.cardBorder)

                    Toggle("Left-handed layout", isOn: $appState.leftHanded)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(AppPalette.textPrimary)
                        .tint(AppPalette.indigoBright)
                }
            }

            SectionCard(padding: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Controller Skin")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(AppPalette.textPrimary)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                        ForEach(RemoteThemeId.coreThemes) { theme in
                            ThemeSwatchView(theme: theme, selected: appState.selectedTheme == theme, unlocked: true) {
                                appState.selectedTheme = theme
                                appState.tapHaptic(.light)
                            }
                        }
                    }
                    if appState.hasAccentThemes {
                        HStack(spacing: 8) {
                            Text("Pokémon Editions (10)")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(AppPalette.textPrimary)
                            ProBadge()
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                            ForEach(RemoteThemeId.accentThemes) { theme in
                                ThemeSwatchView(theme: theme, selected: appState.selectedTheme == theme, unlocked: true) {
                                    appState.selectedTheme = theme
                                    appState.tapHaptic(.light)
                                }
                            }
                        }
                    }
                }
            }

            SectionCard(padding: 16) {
                LayoutPresetControlsView(
                    onSaveClick: { showSavePreset = true },
                    onResetClick: { appState.resetPlacements() }
                )
            }
        }
    }

    private var profileTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionCard(padding: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Game profile")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(AppPalette.textPrimary)
                    FlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(GameProfileCatalog.allProfiles) { profile in
                            let selected = appState.activeGameProfile.id == profile.id
                            Button(profile.title) {
                                appState.selectGame(profile.title)
                                appState.tapHaptic(.light)
                            }
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(selected ? .white : AppPalette.textPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? AppPalette.indigoShell : AppPalette.cardSurfaceElevated))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? AppPalette.indigoBright : AppPalette.cardBorder, lineWidth: selected ? 1.5 : 1))
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            SectionCard(padding: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Quick shortcuts (\(appState.activeGameProfile.title))")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(AppPalette.textPrimary)
                    HStack(spacing: 8) {
                        ForEach(GameShortcut.allCases) { sc in
                            Button(sc.label) {
                                appState.triggerGameShortcut(sc)
                            }
                            .buttonStyle(AndroidOutlineButtonStyle(foreground: AppPalette.indigoBright, minHeight: 38))
                        }
                    }
                }
            }

            if appState.clipboardSyncEnabled {
                Button("Send clipboard to host") {
                    clipboardInput = UIPasteboard.general.string ?? ""
                    showClipboardAlert = true
                }
                .buttonStyle(AndroidOutlineButtonStyle(minHeight: 42))
            }
        }
    }
}

// MARK: - Exact Android Theme Backdrop (`ThemeBackdrop` in `GamepadOverlay.kt`)

struct ControllerThemeBackdrop: View, Equatable {
    let theme: RemoteThemeId
    let palette: ThemePaletteHex

    var body: some View {
        if let asset = theme.accentBackdropAsset {
            ZStack {
                palette.bgDeepColor
                Image(asset)
                    .resizable()
                    .scaledToFill()
                    .opacity(0.84)
                LinearGradient(
                    colors: [
                        palette.bgDeepColor.opacity(0.42),
                        palette.bgDeepColor.opacity(0.14),
                        palette.bgDeepColor.opacity(0.50)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        } else {
            Canvas { ctx, size in
                let rect = CGRect(origin: .zero, size: size)
                ctx.fill(
                    Path(rect),
                    with: .linearGradient(
                        Gradient(colors: [palette.bgDeepColor, palette.bgGlowColor, palette.bgDeepColor]),
                        startPoint: .zero,
                        endPoint: CGPoint(x: 0, y: size.height)
                    )
                )

                let glowR = max(size.width, size.height) * 0.55
                let c1 = CGPoint(x: size.width * 0.12, y: size.height * 0.08)
                ctx.fill(
                    Path(ellipseIn: CGRect(x: c1.x - glowR, y: c1.y - glowR, width: glowR * 2, height: glowR * 2)),
                    with: .radialGradient(
                        Gradient(colors: [palette.accentColor.opacity(0.16), .clear]),
                        center: c1,
                        startRadius: 0,
                        endRadius: glowR
                    )
                )
                let c2 = CGPoint(x: size.width * 0.92, y: size.height * 0.95)
                ctx.fill(
                    Path(ellipseIn: CGRect(x: c2.x - glowR, y: c2.y - glowR, width: glowR * 2, height: glowR * 2)),
                    with: .radialGradient(
                        Gradient(colors: [palette.secondaryColor.opacity(0.12), .clear]),
                        center: c2,
                        startRadius: 0,
                        endRadius: glowR
                    )
                )

                // Subtle Android dot grid (36pt spacing, 5% textPrimary)
                let spacing: CGFloat = 36
                let dotColor = palette.textPrimaryColor.opacity(0.05)
                var y = spacing / 2
                while y < size.height {
                    var x = spacing / 2
                    while x < size.width {
                        ctx.fill(
                            Path(ellipseIn: CGRect(x: x - 1.5, y: y - 1.5, width: 3, height: 3)),
                            with: .color(dotColor)
                        )
                        x += spacing
                    }
                    y += spacing
                }
            }
        }
    }
}

// MARK: - Exact Android Control Visuals (`ControlVisual` in `GamepadOverlay.kt`)

struct ControllerElementVisual: View {
    let id: ControlElementId
    let scale: CGFloat
    let palette: ThemePaletteHex
    let isPressed: Bool
    let pressedDpadMask: UInt32
    let stickOffset: CGSize // normalized -1...1

    /// Exact Android `isPill`: ONLY L, R, ZL, ZR, START, SELECT (`HOME`, `Save`, `Load`, `FF`, `L3`, `R3` are circles).
    static func isPill(_ id: ControlElementId) -> Bool {
        switch id {
        case .l, .r, .zl, .zr, .start, .select:
            return true
        default:
            return false
        }
    }

    static func size(for id: ControlElementId, scale: CGFloat) -> CGSize {
        switch id {
        case .dpad:
            let d = 114 * scale
            return CGSize(width: d, height: d)
        case .leftStick, .rightStick:
            let d = 86 * scale
            return CGSize(width: d, height: d)
        case .ndsTouch:
            return CGSize(width: 196 * scale, height: 142 * scale)
        case .home, .l3, .r3, .fastForward, .saveState, .loadState:
            let d = 46 * scale
            return CGSize(width: d, height: d)
        case .start, .select:
            let base = 56 * scale
            return CGSize(width: base * 1.56, height: max(26, base * 0.62))
        case .l, .r, .zl, .zr:
            let base = 56 * scale
            return CGSize(width: base * 1.40, height: max(26, base * 0.62))
        default:
            let d = 56 * scale
            return CGSize(width: d, height: d)
        }
    }

    private func buttonAccentColor() -> Color {
        switch id {
        case .a: return palette.highlightColor
        case .b: return palette.secondaryColor
        case .x: return palette.accentColor
        case .y: return palette.quaternaryColor
        case .l3, .r3: return palette.secondaryColor
        case .fastForward: return palette.highlightColor
        default: return palette.textPrimaryColor
        }
    }

    private var isColorCodedFace: Bool {
        switch id {
        case .a, .b, .x, .y, .l3, .r3, .fastForward: return true
        default: return false
        }
    }

    var body: some View {
        let dim = Self.size(for: id, scale: scale)
        switch id {
        case .ndsTouch:
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(palette.surfaceColor.opacity(isPressed ? 0.55 : 0.35))
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isPressed ? palette.secondaryColor : palette.borderColor, lineWidth: isPressed ? 2 : 1.2)
                Text("Touch")
                    .font(.system(size: max(10, 13 * scale), weight: .semibold))
                    .foregroundColor(palette.textSecondaryColor.opacity(0.85))
            }
            .frame(width: dim.width, height: dim.height)

        case .leftStick, .rightStick:
            Canvas { ctx, size in
                let r = min(size.width, size.height) / 2
                let cx = size.width / 2
                let cy = size.height / 2
                let outer = Path(ellipseIn: CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1))
                ctx.fill(outer, with: .color(palette.surfaceColor.opacity(0.86)))
                ctx.stroke(
                    outer,
                    with: .color(isPressed ? palette.secondaryColor.opacity(0.9) : palette.borderColor),
                    lineWidth: isPressed ? 2 : 1.5
                )

                let maxTravel = r * 0.42
                let kx = cx + max(-1, min(1, stickOffset.width)) * maxTravel
                let ky = cy + max(-1, min(1, stickOffset.height)) * maxTravel
                let kr = r * 0.48
                let knob = Path(ellipseIn: CGRect(x: kx - kr, y: ky - kr, width: kr * 2, height: kr * 2))
                ctx.fill(knob, with: .color(isPressed ? palette.accentColor.opacity(0.35) : palette.elevatedColor))
                ctx.stroke(
                    knob,
                    with: .color(isPressed ? palette.secondaryColor : palette.textSecondaryColor.opacity(0.65)),
                    lineWidth: 1.6
                )
            }
            .frame(width: dim.width, height: dim.height)

        case .dpad:
            Canvas { ctx, size in
                let r = min(size.width, size.height) / 2
                let cx = size.width / 2
                let cy = size.height / 2
                let outer = Path(ellipseIn: CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1))
                ctx.fill(outer, with: .color(palette.surfaceColor.opacity(0.86)))
                ctx.stroke(
                    outer,
                    with: .color(isPressed ? palette.secondaryColor.opacity(0.85) : palette.borderColor),
                    lineWidth: isPressed ? 2 : 1.5
                )

                let w = size.width * 0.145
                let l = size.width * 0.39
                var cross = Path()
                cross.move(to: CGPoint(x: cx - w, y: cy - l))
                cross.addLine(to: CGPoint(x: cx + w, y: cy - l))
                cross.addLine(to: CGPoint(x: cx + w, y: cy - w))
                cross.addLine(to: CGPoint(x: cx + l, y: cy - w))
                cross.addLine(to: CGPoint(x: cx + l, y: cy + w))
                cross.addLine(to: CGPoint(x: cx + w, y: cy + w))
                cross.addLine(to: CGPoint(x: cx + w, y: cy + l))
                cross.addLine(to: CGPoint(x: cx - w, y: cy + l))
                cross.addLine(to: CGPoint(x: cx - w, y: cy + w))
                cross.addLine(to: CGPoint(x: cx - l, y: cy + w))
                cross.addLine(to: CGPoint(x: cx - l, y: cy - w))
                cross.addLine(to: CGPoint(x: cx - w, y: cy - w))
                cross.closeSubpath()

                ctx.fill(cross, with: .color(palette.elevatedColor))
                ctx.stroke(cross, with: .color(palette.textPrimaryColor.opacity(0.16)), lineWidth: 1.2)

                let pipR = r * 0.055
                let pipD = l * 0.72
                let pips: [(CGPoint, UInt32)] = [
                    (CGPoint(x: cx, y: cy - pipD), ButtonMask.dpadUp),
                    (CGPoint(x: cx, y: cy + pipD), ButtonMask.dpadDown),
                    (CGPoint(x: cx - pipD, y: cy), ButtonMask.dpadLeft),
                    (CGPoint(x: cx + pipD, y: cy), ButtonMask.dpadRight),
                ]
                for (pt, mask) in pips {
                    let lit = (pressedDpadMask & mask) != 0
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: pt.x - pipR, y: pt.y - pipR, width: pipR * 2, height: pipR * 2)),
                        with: .color(lit ? palette.secondaryColor : Color.white.opacity(0.22))
                    )
                }

                let pitR = r * 0.12
                ctx.fill(
                    Path(ellipseIn: CGRect(x: cx - pitR, y: cy - pitR, width: pitR * 2, height: pitR * 2)),
                    with: .color(palette.bgDeepColor)
                )
            }
            .frame(width: dim.width, height: dim.height)

        default:
            let accent = buttonAccentColor()
            let fillCol = isPressed ? accent.opacity(0.30) : palette.elevatedColor.opacity(0.90)
            let borderCol = isPressed
                ? accent.opacity(0.95)
                : (isColorCodedFace ? accent.opacity(0.55) : palette.borderColor)
            let textCol = isPressed ? Color.white : (isColorCodedFace ? accent : palette.textPrimaryColor)

            if Self.isPill(id) {
                Text(id.label)
                    .font(.system(size: max(9, 11.5 * scale), weight: .semibold))
                    .tracking(0.2)
                    .foregroundColor(textCol)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: dim.width, height: dim.height)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fillCol)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(borderCol, lineWidth: isPressed ? 1.5 : 1)
                    )
            } else {
                let smallCircle = (id == .home || id == .l3 || id == .r3 || id == .fastForward || id == .saveState || id == .loadState)
                Text(id.label)
                    .font(.system(size: max(9, (smallCircle ? 11.5 : 16) * scale), weight: .semibold))
                    .foregroundColor(textCol)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .padding(.horizontal, 4)
                    .frame(width: dim.width, height: dim.height)
                    .background(Circle().fill(fillCol))
                    .overlay(Circle().strokeBorder(borderCol, lineWidth: isPressed ? 1.5 : 1))
            }
        }
    }
}

// MARK: - Interactive Wrappers

private struct AndroidActionButton: View {
    let id: ControlElementId
    let scale: CGFloat
    let palette: ThemePaletteHex
    let onPress: (Bool) -> Void
    @GestureState private var pressed = false

    var body: some View {
        ControllerElementVisual(
            id: id,
            scale: scale,
            palette: palette,
            isPressed: pressed,
            pressedDpadMask: 0,
            stickOffset: .zero
        )
        .scaleEffect(pressed ? 0.94 : 1.0)
        .animation(.easeOut(duration: 0.07), value: pressed)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($pressed) { _, state, _ in state = true }
        )
        .onChange(of: pressed) { onPress($0) }
        .accessibilityLabel(id.label)
        .accessibilityAddTraits(.isButton)
    }
}

private struct AndroidFastForwardButton: View {
    @ObservedObject var macroEngine: MacroEngine
    let scale: CGFloat
    let palette: ThemePaletteHex
    let onToggle: () -> Void

    var body: some View {
        let active = macroEngine.assistState.fastForward
        Button(action: onToggle) {
            ControllerElementVisual(
                id: .fastForward,
                scale: scale,
                palette: palette,
                isPressed: active,
                pressedDpadMask: 0,
                stickOffset: .zero
            )
            .scaleEffect(active ? 0.95 : 1.0)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Fast Forward")
    }
}

private struct AndroidNdsTouchPad: View {
    let scale: CGFloat
    let palette: ThemePaletteHex
    let onTouch: (TouchEventPayload) -> Void
    @State private var isTouching = false

    var body: some View {
        let dim = ControllerElementVisual.size(for: .ndsTouch, scale: scale)
        ControllerElementVisual(
            id: .ndsTouch,
            scale: scale,
            palette: palette,
            isPressed: isTouching,
            pressedDpadMask: 0,
            stickOffset: .zero
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let nx = max(0, min(1, value.location.x / max(1, dim.width)))
                    let ny = max(0, min(1, value.location.y / max(1, dim.height)))
                    let x16 = UInt16((nx * 65535.0).rounded())
                    let y16 = UInt16((ny * 65535.0).rounded())
                    let action = isTouching ? TouchEventPayload.actionMove : TouchEventPayload.actionDown
                    if !isTouching { isTouching = true }
                    onTouch(TouchEventPayload(action: action, pointerId: 0, xNorm: x16, yNorm: y16))
                }
                .onEnded { value in
                    let nx = max(0, min(1, value.location.x / max(1, dim.width)))
                    let ny = max(0, min(1, value.location.y / max(1, dim.height)))
                    let x16 = UInt16((nx * 65535.0).rounded())
                    let y16 = UInt16((ny * 65535.0).rounded())
                    isTouching = false
                    onTouch(TouchEventPayload(action: TouchEventPayload.actionUp, pointerId: 0, xNorm: x16, yNorm: y16))
                }
        )
        .accessibilityLabel("Touch Screen")
    }
}

private struct AndroidThumbStick: View {
    let scale: CGFloat
    let palette: ThemePaletteHex
    let onMove: (Double, Double) -> Void

    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.16, dampingFraction: 0.72)))
    private var normOffset: CGSize = .zero
    @GestureState private var isActive = false

    var body: some View {
        let dim = ControllerElementVisual.size(for: .leftStick, scale: scale)
        let radius = dim.width / 2
        let travelRadius = radius * 0.56

        ControllerElementVisual(
            id: .leftStick,
            scale: scale,
            palette: palette,
            isPressed: isActive,
            pressedDpadMask: 0,
            stickOffset: normOffset
        )
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($normOffset) { value, state, _ in
                    guard travelRadius > 0 else { return }
                    let dx = (value.location.x - radius) / travelRadius
                    let dy = (value.location.y - radius) / travelRadius
                    let mag = hypot(dx, dy)
                    state = mag > 1 ? CGSize(width: dx / mag, height: dy / mag) : CGSize(width: dx, height: dy)
                }
                .updating($isActive) { _, state, _ in state = true }
        )
        .onChange(of: normOffset) { offset in
            onMove(Double(offset.width), Double(offset.height))
        }
        .accessibilityLabel("Thumbstick")
    }
}

private struct AndroidDPad: View {
    let scale: CGFloat
    let palette: ThemePaletteHex
    let onMove: (Double, Double) -> Void

    @GestureState private var vector: CGSize = .zero
    @GestureState private var isActive = false

    var body: some View {
        let dim = ControllerElementVisual.size(for: .dpad, scale: scale)
        let radius = dim.width / 2
        let mask: UInt32 = isActive
            ? ControllerLayoutEngine.resolveDpadMask(dx: Double(vector.width), dy: Double(vector.height), deadZone: 0.20)
            : 0

        ControllerElementVisual(
            id: .dpad,
            scale: scale,
            palette: palette,
            isPressed: isActive && mask != 0,
            pressedDpadMask: mask,
            stickOffset: .zero
        )
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($vector) { value, state, _ in
                    guard radius > 0 else { return }
                    state = CGSize(
                        width: (value.location.x - radius) / radius,
                        height: (value.location.y - radius) / radius
                    )
                }
                .updating($isActive) { _, state, _ in state = true }
        )
        .onChange(of: vector) { v in
            onMove(Double(v.width), Double(v.height))
        }
        .accessibilityLabel("D-Pad")
    }
}

private extension ControlElementId {
    var editorName: String {
        switch self {
        case .leftStick: return "Left Stick"
        case .rightStick: return "Right Stick"
        case .dpad: return "D-Pad"
        case .ndsTouch: return "Touch Screen"
        case .fastForward: return "Fast Forward"
        case .saveState: return "Save State"
        case .loadState: return "Load State"
        default: return label
        }
    }
}

private struct EditGridOverlay: View {
    var body: some View {
        Canvas { ctx, size in
            var path = Path()
            let cols = 12
            let rows = 8
            for i in 1..<cols {
                let x = size.width * CGFloat(i) / CGFloat(cols)
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
            }
            for j in 1..<rows {
                let y = size.height * CGFloat(j) / CGFloat(rows)
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
            ctx.stroke(path, with: .color(AppPalette.cardBorder.opacity(0.45)), lineWidth: 0.5)
        }
    }
}
#endif
