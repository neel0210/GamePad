import SwiftUI

/// Multi-touch controller surface. Every control owns a simultaneous
/// zero-distance drag gesture, so buttons, D-pad, and both sticks can be
/// held at once. Placements are normalized and sizes scale from the
/// available geometry, matching the Android overlay at any aspect ratio
/// (iPhone portrait/landscape, iPad full screen and split view).
struct GamepadOverlayView: View {
    @EnvironmentObject private var model: AppModel

    var editMode: Bool = false
    var linkLost: Bool = false
    var showAssistBar: Bool = false
    var topInset: CGFloat = 0
    @Binding var selectedControl: ControlElementId?

    @State private var pressedButtons: Set<ControlElementId> = []
    @State private var dpadMask: UInt32 = 0
    @State private var leftStickOffset: CGSize = .zero
    @State private var rightStickOffset: CGSize = .zero
    @State private var leftStickAxes: (x: Int16, y: Int16) = (0, 0)
    @State private var rightStickAxes: (x: Int16, y: Int16) = (0, 0)
    @State private var ndsTouchActive = false
    @State private var editStart: [ControlElementId: CGPoint] = [:]
    @State private var lastTouch = Date()
    @State private var dimmed = false
    @State private var showShortcuts = false

    private var placements: [ControlPlacement] {
        ControllerLayoutEngine.applyMirrorOrLeftHanded(
            placements: model.profile.placements,
            leftHanded: model.profile.leftHanded,
            mirrored: model.profile.mirrored
        )
    }

    var body: some View {
        GeometryReader { geometry in
            let safe = geometry.safeAreaInsets
            let layoutTop = max(topInset, safe.top)
            let width = max(1, geometry.size.width - safe.leading - safe.trailing)
            let layoutHeight = max(1, geometry.size.height - layoutTop - safe.bottom)
            let portrait = geometry.size.height > geometry.size.width
            let sizeScale = ControllerLayoutEngine.responsiveControlScale(
                width: width,
                layoutHeight: layoutHeight
            )
            ZStack {
                backdrop
                ForEach(displayPlacements(portrait: portrait)) { placement in
                    controlView(
                        placement: placement,
                        width: width,
                        layoutHeight: layoutHeight,
                        sizeScale: sizeScale,
                        originX: safe.leading,
                        originY: layoutTop
                    )
                }
                if !editMode && showAssistBar {
                    assistBar
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(.leading, 10)
                        .padding(.top, layoutTop + 6)
                }
                if linkLost && !editMode {
                    VStack(spacing: 8) {
                        Image(systemName: "wifi.slash")
                            .font(.title2)
                        Text("Link lost")
                            .font(.headline)
                        Text("Input is paused until the host reconnects.")
                            .font(.subheadline)
                            .foregroundColor(AppPalette.textSecondary)
                    }
                    .foregroundColor(AppPalette.textPrimary)
                    .padding(16)
                    .background(Color.black.opacity(0.55))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .accessibilityElement(children: .combine)
                    .allowsHitTesting(false)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .task(id: editMode) {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                let next = !editMode && Date().timeIntervalSince(lastTouch) > 6
                if next != dimmed { dimmed = next }
            }
        }
        .onChange(of: editMode) { _ in
            resetLocalInput()
            editStart = [:]
        }
        .onChange(of: linkLost) { lost in
            if lost {
                resetLocalInput()
            }
        }
        .onDisappear {
            resetLocalInput()
        }
    }

    /// In portrait the Android client uses portrait placements; keep the
    /// user's saved placements in landscape (the primary play orientation)
    /// and derive portrait positions from the same control set.
    private func displayPlacements(portrait: Bool) -> [ControlPlacement] {
        guard portrait, !editMode else { return placements }
        let defaults = ControllerLayoutEngine.defaultPlacements(
            type: model.profile.consoleType,
            portrait: true
        )
        let savedById = Dictionary(placements.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let merged = defaults.map { placement -> ControlPlacement in
            guard let saved = savedById[placement.id] else { return placement }
            var copy = placement
            copy.scale = saved.scale
            copy.opacity = saved.opacity
            return copy
        }
        return ControllerLayoutEngine.applyMirrorOrLeftHanded(
            placements: merged,
            leftHanded: model.profile.leftHanded,
            mirrored: model.profile.mirrored
        )
    }

    private var backdrop: some View {
        ZStack {
            AppPalette.bgDeep
            RadialGradient(
                colors: [
                    (model.settings.remoteTheme == .rayquaza
                        ? AppPalette.emerald
                        : Color.indigo).opacity(0.20),
                    Color.clear
                ],
                center: .center,
                startRadius: 40,
                endRadius: 520
            )
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    // MARK: - Controls

    @ViewBuilder
    private func controlView(
        placement: ControlPlacement,
        width: CGFloat,
        layoutHeight: CGFloat,
        sizeScale: CGFloat,
        originX: CGFloat = 0,
        originY: CGFloat = 0
    ) -> some View {
        let size = ControllerLayoutEngine.controlSize(
            id: placement.id,
            placementScale: placement.scale,
            sizeScale: sizeScale
        )
        let center = CGPoint(
            x: originX + CGFloat(placement.xNorm) * width,
            y: originY + CGFloat(placement.yNorm) * layoutHeight
        )
        controlVisual(placement: placement, size: size)
            .frame(width: size.width, height: size.height)
            .opacity(dimmed && !editMode ? placement.opacity * 0.45 : placement.opacity)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(
                        editMode && selectedControl == placement.id
                            ? AppPalette.accentRed
                            : Color.clear,
                        lineWidth: 2
                    )
            )
            .contentShape(Rectangle())
            .gesture(controlGesture(placement: placement, size: size, width: width, layoutHeight: layoutHeight))
            .position(center)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(placement.id.accessibilityLabel)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                accessibilityActivate(placement.id)
            }
    }

    private func isPressed(_ id: ControlElementId) -> Bool {
        switch id {
        case .dpad: return dpadMask != 0
        case .leftStick: return leftStickAxes.x != 0 || leftStickAxes.y != 0
        case .rightStick: return rightStickAxes.x != 0 || rightStickAxes.y != 0
        case .fastForward: return model.macroEngine.fastForward
        case .ndsTouch: return ndsTouchActive
        default: return pressedButtons.contains(id)
        }
    }

    @ViewBuilder
    private func controlVisual(placement: ControlPlacement, size: CGSize) -> some View {
        let pressed = isPressed(placement.id)
        let fill = pressed
            ? AppPalette.accentRed.opacity(0.85)
            : AppPalette.cardSurfaceElevated.opacity(0.9)
        switch placement.id {
        case .dpad:
            ZStack {
                Circle().fill(fill)
                Circle().stroke(AppPalette.cardBorder, lineWidth: 1)
                Image(systemName: "chevron.up")
                    .foregroundColor(dpadMask & ButtonMask.dpadUp != 0 ? .white : AppPalette.textSecondary)
                    .offset(y: -size.height * 0.30)
                Image(systemName: "chevron.down")
                    .foregroundColor(dpadMask & ButtonMask.dpadDown != 0 ? .white : AppPalette.textSecondary)
                    .offset(y: size.height * 0.30)
                Image(systemName: "chevron.left")
                    .foregroundColor(dpadMask & ButtonMask.dpadLeft != 0 ? .white : AppPalette.textSecondary)
                    .offset(x: -size.width * 0.30)
                Image(systemName: "chevron.right")
                    .foregroundColor(dpadMask & ButtonMask.dpadRight != 0 ? .white : AppPalette.textSecondary)
                    .offset(x: size.width * 0.30)
            }
            .font(.system(size: max(12, size.width * 0.16), weight: .bold))
        case .leftStick, .rightStick:
            let offset = placement.id == .leftStick ? leftStickOffset : rightStickOffset
            ZStack {
                Circle().fill(AppPalette.cardSurface.opacity(0.9))
                Circle().stroke(AppPalette.cardBorder, lineWidth: 1)
                Circle()
                    .fill(pressed ? AppPalette.accentRed : AppPalette.cardSurfaceElevated)
                    .frame(width: size.width * 0.52, height: size.height * 0.52)
                    .overlay(
                        Circle().stroke(AppPalette.cardBorder, lineWidth: 1)
                    )
                    .offset(offset)
                Text(placement.id == .leftStick ? "L" : "R")
                    .font(.caption.bold())
                    .foregroundColor(AppPalette.textMuted)
                    .offset(offset)
            }
        case .ndsTouch:
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(pressed ? 0.22 : 0.10))
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(AppPalette.cardBorder, lineWidth: 1)
                VStack(spacing: 4) {
                    Image(systemName: "hand.point.up.left.fill")
                    Text("Touch Screen")
                        .font(.caption.bold())
                }
                .foregroundColor(AppPalette.textSecondary)
            }
        default:
            ZStack {
                if placement.id.isPill {
                    Capsule().fill(fill)
                    Capsule().stroke(AppPalette.cardBorder, lineWidth: 1)
                } else {
                    Circle().fill(fill)
                    Circle().stroke(AppPalette.cardBorder, lineWidth: 1)
                }
                Text(placement.id.label)
                    .font(.system(
                        size: placement.id.label.count > 4
                            ? max(9, size.height * 0.24)
                            : max(11, size.height * 0.34),
                        weight: .bold
                    ))
                    .foregroundColor(pressed ? .white : AppPalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 4)
            }
        }
    }

    private func controlGesture(
        placement: ControlPlacement,
        size: CGSize,
        width: CGFloat,
        layoutHeight: CGFloat
    ) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                lastTouch = Date()
                dimmed = false
                if editMode {
                    handleEditDrag(placement: placement, value: value, width: width, layoutHeight: layoutHeight)
                    return
                }
                guard !linkLost else { return }
                switch placement.id {
                case .dpad:
                    let dx = Double((value.location.x - size.width / 2) / max(1, size.width / 2))
                    let dy = Double((value.location.y - size.height / 2) / max(1, size.height / 2))
                    let mask = ControllerLayoutEngine.resolveDpadMask(
                        dx: min(1, max(-1, dx)),
                        dy: min(1, max(-1, dy)),
                        deadZone: model.profile.deadZone
                    )
                    if mask != dpadMask {
                        if dpadMask == 0 && mask != 0 {
                            model.triggerHaptic(.dpad)
                        }
                        dpadMask = mask
                        model.setDpadMask(mask)
                    }
                case .leftStick, .rightStick:
                    handleStick(placement: placement, value: value, size: size)
                case .ndsTouch:
                    let xNorm = min(1, max(0, value.location.x / max(1, size.width)))
                    let yNorm = min(1, max(0, value.location.y / max(1, size.height)))
                    let action = ndsTouchActive
                        ? TouchEventPayload.actionMove
                        : TouchEventPayload.actionDown
                    ndsTouchActive = true
                    model.sendTouch(TouchEventPayload(
                        action: action,
                        pointerId: 0,
                        xNorm: UInt16(xNorm * 65535),
                        yNorm: UInt16(yNorm * 65535)
                    ))
                case .fastForward:
                    if !pressedButtons.contains(.fastForward) {
                        pressedButtons.insert(.fastForward)
                        model.macroEngine.toggleFastForward()
                        model.triggerHaptic(.face)
                    }
                default:
                    if !pressedButtons.contains(placement.id) {
                        pressedButtons.insert(placement.id)
                        model.triggerHaptic(placement.id.isTrigger ? .trigger : .face)
                        sendButtons()
                    }
                }
            }
            .onEnded { _ in
                lastTouch = Date()
                if editMode {
                    editStart[placement.id] = nil
                    return
                }
                switch placement.id {
                case .dpad:
                    dpadMask = 0
                    model.setDpadMask(0)
                case .leftStick:
                    leftStickOffset = .zero
                    leftStickAxes = (0, 0)
                    sendSticks()
                case .rightStick:
                    rightStickOffset = .zero
                    rightStickAxes = (0, 0)
                    sendSticks()
                case .ndsTouch:
                    if ndsTouchActive {
                        ndsTouchActive = false
                        model.sendTouch(TouchEventPayload(
                            action: TouchEventPayload.actionUp,
                            pointerId: 0,
                            xNorm: 0,
                            yNorm: 0
                        ))
                    }
                default:
                    if pressedButtons.remove(placement.id) != nil {
                        sendButtons()
                    }
                }
            }
    }

    private func handleEditDrag(
        placement: ControlPlacement,
        value: DragGesture.Value,
        width: CGFloat,
        layoutHeight: CGFloat
    ) {
        selectedControl = placement.id
        if editStart[placement.id] == nil {
            editStart[placement.id] = CGPoint(x: placement.xNorm, y: placement.yNorm)
        }
        guard let start = editStart[placement.id] else { return }
        let rawX = start.x + value.translation.width / max(1, width)
        let rawY = start.y + value.translation.height / max(1, layoutHeight)
        let snappedX = (rawX * 40).rounded() / 40
        let snappedY = (rawY * 40).rounded() / 40
        let displayX = min(0.95, max(0.05, snappedX))
        let storedX = (model.profile.leftHanded != model.profile.mirrored)
            ? 1 - displayX
            : displayX
        model.moveControlPlacement(
            id: placement.id,
            xNorm: Double(storedX),
            yNorm: Double(min(0.95, max(0.05, snappedY)))
        )
    }

    private func handleStick(
        placement: ControlPlacement,
        value: DragGesture.Value,
        size: CGSize
    ) {
        let radius = max(1, size.width / 2)
        var dx = (value.location.x - size.width / 2) / radius
        var dy = (value.location.y - size.height / 2) / radius
        let magnitude = (dx * dx + dy * dy).squareRoot()
        if magnitude > 1 {
            dx /= magnitude
            dy /= magnitude
        }
        let knobTravel = size.width * 0.24
        let axes = (
            x: Int16(clamping: Int((dx * 32767).rounded())),
            y: Int16(clamping: Int((dy * 32767).rounded()))
        )
        if placement.id == .leftStick {
            leftStickOffset = CGSize(width: dx * knobTravel, height: dy * knobTravel)
            if axes.x != leftStickAxes.x || axes.y != leftStickAxes.y {
                leftStickAxes = axes
                sendSticks()
            }
        } else {
            rightStickOffset = CGSize(width: dx * knobTravel, height: dy * knobTravel)
            if axes.x != rightStickAxes.x || axes.y != rightStickAxes.y {
                rightStickAxes = axes
                sendSticks()
            }
        }
    }

    private func sendButtons() {
        let mask = pressedButtons.reduce(UInt32(0)) { $0 | $1.buttonMask }
        model.setTouchButtonsMask(mask)
    }

    private func sendSticks() {
        model.setSticks(left: leftStickAxes, right: rightStickAxes)
    }

    private func resetLocalInput() {
        if !pressedButtons.isEmpty {
            pressedButtons = []
            model.setTouchButtonsMask(0)
        }
        if dpadMask != 0 {
            dpadMask = 0
            model.setDpadMask(0)
        }
        leftStickOffset = .zero
        rightStickOffset = .zero
        leftStickAxes = (0, 0)
        rightStickAxes = (0, 0)
        model.setSticks(left: (0, 0), right: (0, 0))
        if ndsTouchActive {
            ndsTouchActive = false
            model.sendTouch(TouchEventPayload(
                action: TouchEventPayload.actionCancel,
                pointerId: 0,
                xNorm: 0,
                yNorm: 0
            ))
        }
    }

    private func accessibilityActivate(_ id: ControlElementId) {
        guard !editMode, !linkLost else { return }
        if id == .fastForward {
            model.macroEngine.toggleFastForward()
            return
        }
        guard id.buttonMask != 0, !pressedButtons.contains(id) else { return }
        pressedButtons.insert(id)
        sendButtons()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 140_000_000)
            pressedButtons.remove(id)
            sendButtons()
        }
    }

    // MARK: - Assist bar

    private var assistBar: some View {
        let macro = model.macroEngine
        return VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                assistPill(label: "Dash(L3)", active: macro.autoDashHoldL3) {
                    macro.toggleDashL3()
                }
                assistPill(label: "Run(B)", active: macro.autoRunHoldB) {
                    macro.toggleAutoRun()
                }
                assistPill(label: "Turbo A", active: macro.turboA) {
                    macro.toggleTurboA()
                }
                assistPill(label: "Shortcuts", active: showShortcuts) {
                    showShortcuts.toggle()
                }
                assistPill(
                    label: macro.isRecordingMacro ? "Stop Rec" : "Rec",
                    active: macro.isRecordingMacro
                ) {
                    if macro.isRecordingMacro {
                        macro.stopRecording()
                    } else {
                        macro.startRecording()
                    }
                }
                if macro.isPlayingMacro {
                    assistPill(label: "Stop Macro", active: true) {
                        macro.stopPlayback()
                    }
                } else if macro.recordedStepCount > 0 && !macro.isRecordingMacro {
                    assistPill(label: "Play (\(macro.recordedStepCount))", active: false) {
                        macro.playSteps(macro.recordedMacroSteps(), loop: true)
                    }
                }
            }
            }
            if showShortcuts {
                ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(GameShortcut.allCases) { shortcut in
                        assistPill(label: shortcut.label, active: false) {
                            model.triggerShortcut(shortcut)
                            showShortcuts = false
                        }
                    }
                }
                }
            }
        }
    }

    private func assistPill(
        label: String,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(label)
                .font(.caption.bold())
                .foregroundColor(active ? .white : AppPalette.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(active ? AppPalette.accentRed : AppPalette.cardSurfaceElevated.opacity(0.92))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(AppPalette.cardBorder, lineWidth: 1))
        }
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Layout editor used from Home: drag controls in a landscape preview and
/// adjust the selected control's scale and opacity.
struct LayoutEditorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var selectedControl: ControlElementId?
    @State private var presetName = ""
    @State private var showSavePreset = false
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            ScrollView {
            VStack(spacing: 14) {
                GamepadOverlayView(
                    editMode: true,
                    selectedControl: $selectedControl
                )
                .environmentObject(model)
                .frame(height: 320)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(AppPalette.cardBorder, lineWidth: 1)
                )

                if let selected = selectedControl,
                   let placement = model.profile.placements.first(where: { $0.id == selected }) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(selected.label) · Scale \(String(format: "%.1f", placement.scale)) · Opacity \(Int(placement.opacity * 100))%")
                            .font(.subheadline.bold())
                            .foregroundColor(AppPalette.textPrimary)
                        HStack {
                            Text("Scale")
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
                            .tint(AppPalette.accentRed)
                            .accessibilityLabel("Control scale")
                        }
                        HStack {
                            Text("Opacity")
                                .foregroundColor(AppPalette.textSecondary)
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
                            .tint(AppPalette.accentRed)
                            .accessibilityLabel("Control opacity")
                        }
                    }
                    .padding(14)
                    .background(AppPalette.cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    Text("Drag a control to move it. Select one to adjust size and opacity.")
                        .font(.subheadline)
                        .foregroundColor(AppPalette.textSecondary)
                }

                HStack(spacing: 12) {
                    Button("Save preset") { showSavePreset = true }
                        .buttonStyle(.bordered)
                    Button("Reset layout", role: .destructive) { confirmReset = true }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button("Done") { dismiss() }
                        .buttonStyle(.borderedProminent)
                        .tint(AppPalette.accentRed)
                }
                Spacer()
            }
            .padding(16)
            }
            .background(AppPalette.bgDeep)
            .navigationTitle("Button layout")
            .navigationBarTitleDisplayMode(.inline)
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
    }
}
