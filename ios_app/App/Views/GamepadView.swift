#if os(iOS)
import SwiftUI
import UIKit
import GamePadCore

struct GamepadView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.scenePhase) private var scenePhase

    @State private var editMode = false
    @State private var selectedControlId: ControlElementId?
    @State private var showSettings = false
    @State private var showResetConfirm = false
    @State private var dragOrigins: [ControlElementId: CGPoint] = [:]
    @State private var rotateHintDismissed = false

    private var pal: ThemePaletteHex { appState.palette }
    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let isPortrait = size.height > size.width
            let vScale = viewportScale(for: size)
            let compactHud = size.width < 600
            let compactEdit = size.width < 680
            let hideTouch = appState.touchOverlayHidden && !editMode && appState.connectedPhysicalControllerName != nil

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
                    ForEach($appState.placements) { $placement in
                        let pos = clampedPosition(for: placement, in: size, viewportScale: vScale)
                        controlView(for: $placement, in: size, viewportScale: vScale)
                            .position(pos)
                    }
                    .transition(.opacity)
                }

                // Exact Android HUD: Top-left Edit actions, Top-right Latency + Layout + Settings + Exit
                VStack(spacing: 8) {
                    HStack(spacing: compactHud ? 6 : 10) {
                        if editMode {
                            editActionsBar
                        }
                        Spacer(minLength: 4)
                        topRightHud(compact: compactHud)
                    }

                    if editMode, selectedControlId != nil {
                        selectedControlSliders(compact: compactEdit)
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
            }
            .onChange(of: isPortrait) { portrait in
                dragOrigins = [:]
                appState.setLayoutOrientation(isPortrait: portrait)
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: .all)
        .onChange(of: scenePhase) { phase in
            if phase != .active {
                appState.releaseTouchInputs()
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(appState)
                .presentationDragIndicator(.visible)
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
        HStack(spacing: compact ? 6 : 10) {
            // Latency pill (exact Android: #1C1F26 90%, #2A2D36 border, #4CC38A dot)
            HStack(spacing: 6) {
                Circle()
                    .fill(AppPalette.appEmeraldBright)
                    .frame(width: 8, height: 8)
                Text(appState.rttMs.map { "\($0) ms" } ?? appState.connectedHostName)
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

            // Remote Settings gear circle
            Button {
                showSettings = true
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
                appState.touchOverlayHidden = false
                appState.releaseTouchInputs()
            } else {
                selectedControlId = nil
                dragOrigins = [:]
                appState.savePlacements()
            }
        }
        if appState.hapticsEnabled { appState.haptics.tap(.light) }
    }

    // MARK: - Controls

    @ViewBuilder
    private func controlView(
        for placement: Binding<ControlPlacement>,
        in size: CGSize,
        viewportScale: CGFloat
    ) -> some View {
        let p = placement.wrappedValue
        let isSelected = editMode && selectedControlId == p.id

        controlBody(for: p, viewportScale: viewportScale)
            .allowsHitTesting(!editMode)
            .opacity(editMode ? 0.95 : p.opacity)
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
                if !editMode || (x == 0 && y == 0) { appState.setLeftStick(x: x, y: y) }
            }
        case .rightStick:
            AndroidThumbStick(scale: effectiveScale, palette: pal) { x, y in
                if !editMode || (x == 0 && y == 0) { appState.setRightStick(x: x, y: y) }
            }
        case .dpad:
            AndroidDPad(scale: effectiveScale, palette: pal) { dx, dy in
                if !editMode || (dx == 0 && dy == 0) { appState.setDpad(dx: dx, dy: dy) }
            }
        default:
            AndroidActionButton(id: p.id, scale: effectiveScale, palette: pal) { pressed in
                if !editMode || !pressed { appState.setButton(p.id.buttonMask, pressed: pressed) }
            }
        }
    }

    private func editDrag(for placement: Binding<ControlPlacement>, in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                guard size.width > 0, size.height > 0 else { return }
                let id = placement.wrappedValue.id
                if selectedControlId != id { selectedControlId = id }

                let origin: CGPoint
                if value.translation == .zero || dragOrigins[id] == nil {
                    origin = CGPoint(x: placement.wrappedValue.xNorm, y: placement.wrappedValue.yNorm)
                    dragOrigins[id] = origin
                } else {
                    origin = dragOrigins[id] ?? .zero
                }

                let nx = origin.x + value.translation.width / size.width
                let ny = origin.y + value.translation.height / size.height
                placement.wrappedValue.xNorm = min(0.96, max(0.04, nx))
                placement.wrappedValue.yNorm = min(0.95, max(0.08, ny))
            }
            .onEnded { _ in
                dragOrigins[placement.wrappedValue.id] = nil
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

// MARK: - Exact Android Theme Backdrop (`ThemeBackdrop` in `GamepadOverlay.kt`)

struct ControllerThemeBackdrop: View, Equatable {
    let theme: RemoteThemeId
    let palette: ThemePaletteHex

    var body: some View {
        if let asset = theme.pokemonBackdropAsset {
            ZStack {
                palette.bgDeepColor
                Image(asset)
                    .resizable()
                    .scaledToFill()
                    .opacity(0.84)
                LinearGradient(
                    colors: [
                        palette.bgDeepColor.opacity(0.62),
                        palette.bgDeepColor.opacity(0.24),
                        palette.bgDeepColor.opacity(0.58)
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
                        Gradient(colors: [palette.bgGlowColor.opacity(0.55), palette.bgDeepColor, palette.bgDeepColor]),
                        startPoint: .zero,
                        endPoint: CGPoint(x: 0, y: size.height)
                    )
                )

                let glowR = max(size.width, size.height) * 0.65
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

    static func isPill(_ id: ControlElementId) -> Bool {
        switch id {
        case .l, .r, .zl, .zr, .start, .select, .home, .saveState, .loadState:
            return true
        default:
            return false
        }
    }

    static func size(for id: ControlElementId, scale: CGFloat) -> CGSize {
        switch id {
        case .leftStick, .rightStick:
            let d = 96 * scale
            return CGSize(width: d, height: d)
        case .dpad:
            let d = 122 * scale
            return CGSize(width: d, height: d)
        case .l, .r, .zl, .zr, .start, .select, .home, .saveState, .loadState:
            return CGSize(width: 74 * scale, height: 34 * scale)
        default:
            let d = 58 * scale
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
        default: return palette.textPrimaryColor
        }
    }

    private var isColorCodedFace: Bool {
        switch id {
        case .a, .b, .x, .y, .l3, .r3: return true
        default: return false
        }
    }

    var body: some View {
        let dim = Self.size(for: id, scale: scale)
        switch id {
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
                Text(id.label)
                    .font(.system(size: max(11, 16 * scale), weight: .semibold))
                    .foregroundColor(textCol)
                    .frame(width: dim.width, height: dim.height)
                    .background(Circle().fill(fillCol))
                    .overlay(Circle().strokeBorder(borderCol, lineWidth: isPressed ? 1.5 : 1))
            }
        }
    }
}

// MARK: - Interactive Wrappers (with @GestureState for zero stuck inputs)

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
