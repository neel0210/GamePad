import Carbon.HIToolbox
import SwiftUI

enum MapperTarget: Equatable {
    case button(GamepadButton)
    case leftStickDirection(Int)   // 21..24
    case rightStickDirection(Int)  // 25..28

    var rawBit: Int {
        switch self {
        case .button(let b): return b.rawValue
        case .leftStickDirection(let bit), .rightStickDirection(let bit): return bit
        }
    }

    var displayName: String {
        switch self {
        case .button(let b): return b.label
        case .leftStickDirection(21): return "Left Stick Up"
        case .leftStickDirection(22): return "Left Stick Down"
        case .leftStickDirection(23): return "Left Stick Left"
        case .leftStickDirection(24): return "Left Stick Right"
        case .rightStickDirection(25): return "Right Stick Up"
        case .rightStickDirection(26): return "Right Stick Down"
        case .rightStickDirection(27): return "Right Stick Left"
        case .rightStickDirection(28): return "Right Stick Right"
        default: return "Control"
        }
    }
}

struct HandheldControllerView: View {
    enum Mode {
        case live(mask: UInt32, gamepad: GamepadState)
        case mapper(keyMap: KeyMapProfile, selected: MapperTarget?, onSelect: (MapperTarget) -> Void)
    }

    let mode: Mode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func isButtonActive(_ btn: GamepadButton, effectiveMask: UInt32) -> Bool {
        switch mode {
        case .live:
            return (effectiveMask & btn.bitMask) != 0
        case .mapper(_, let selected, _):
            return selected == .button(btn)
        }
    }

    private func glyph(for btn: GamepadButton, defaultText: String, keyMap: KeyMapProfile?) -> String {
        guard let keyMap, let code = keyMap.bindings[btn.rawValue] else { return defaultText }
        return KeyMapProfile.keyGlyph(for: code).short
    }

    private func selectTarget(_ target: MapperTarget) {
        if case .mapper(_, _, let onSelect) = mode {
            onSelect(target)
        }
    }

    var body: some View {
        let (effMask, gp, keyMap, selected): (UInt32, GamepadState, KeyMapProfile?, MapperTarget?) = {
            switch mode {
            case .live(let m, let g):
                var eff = m
                if g.leftTrigger > 64 { eff |= GamepadButton.zl.bitMask }
                if g.rightTrigger > 64 { eff |= GamepadButton.zr.bitMask }
                return (eff, g, nil, nil)
            case .mapper(let km, let sel, _):
                return (0, GamepadState(), km, sel)
            }
        }()

        let interactive: Bool = {
            if case .mapper = mode { return true }
            return false
        }()

        VStack(spacing: 12) {
            // Shoulder row: ZL, L ... R, ZR
            HStack {
                shoulderPill(.zl, label: glyph(for: .zl, defaultText: "ZL", keyMap: keyMap), active: isButtonActive(.zl, effectiveMask: effMask), interactive: interactive)
                    .offset(y: -4)
                shoulderPill(.l, label: glyph(for: .l, defaultText: "L", keyMap: keyMap), active: isButtonActive(.l, effectiveMask: effMask), interactive: interactive)
                    .offset(y: 4)
                Spacer().frame(width: 48)
                shoulderPill(.r, label: glyph(for: .r, defaultText: "R", keyMap: keyMap), active: isButtonActive(.r, effectiveMask: effMask), interactive: interactive)
                    .offset(y: 4)
                shoulderPill(.zr, label: glyph(for: .zr, defaultText: "ZR", keyMap: keyMap), active: isButtonActive(.zr, effectiveMask: effMask), interactive: interactive)
                    .offset(y: -4)
            }
            .frame(maxWidth: 380)

            // Main indigo handheld shell
            ZStack {
                RoundedRectangle(cornerRadius: 96, style: .continuous)
                    .fill(PokeTheme.shell)

                HStack(spacing: 0) {
                    dpadView(effMask: effMask, interactive: interactive)
                        .frame(width: 96, height: 96)
                        .padding(.leading, 32)

                    Spacer()

                    VStack(spacing: 22) {
                        HStack(spacing: 10) {
                            centerPill(.select, label: glyph(for: .select, defaultText: "SELECT", keyMap: keyMap), active: isButtonActive(.select, effectiveMask: effMask), interactive: interactive)
                            centerPill(.start, label: glyph(for: .start, defaultText: "START", keyMap: keyMap), active: isButtonActive(.start, effectiveMask: effMask), interactive: interactive)
                        }

                        HStack(spacing: 38) {
                            stickWell(
                                title: "Left Stick",
                                sx: gp.leftStickX,
                                sy: gp.leftStickY,
                                pressed: isButtonActive(.l3, effectiveMask: effMask) || isLeftStickDirSelected(selected),
                                interactive: interactive,
                                onTap: { selectTarget(.button(.l3)) }
                            )
                            stickWell(
                                title: "Right Stick",
                                sx: gp.rightStickX,
                                sy: gp.rightStickY,
                                pressed: isButtonActive(.r3, effectiveMask: effMask) || isRightStickDirSelected(selected),
                                interactive: interactive,
                                onTap: { selectTarget(.button(.r3)) }
                            )
                        }
                    }
                    .offset(y: 12)

                    Spacer()

                    faceDiamond(effMask: effMask, keyMap: keyMap, interactive: interactive)
                        .frame(width: 108, height: 108)
                        .padding(.trailing, 32)
                }
            }
            .frame(maxWidth: 454, minHeight: 196, maxHeight: 196)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: effMask)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: selected)
    }

    private func isLeftStickDirSelected(_ sel: MapperTarget?) -> Bool {
        if case .leftStickDirection = sel { return true }
        return false
    }

    private func isRightStickDirSelected(_ sel: MapperTarget?) -> Bool {
        if case .rightStickDirection = sel { return true }
        return false
    }

    @ViewBuilder
    private func shoulderPill(_ btn: GamepadButton, label: String, active: Bool, interactive: Bool) -> some View {
        let view = Text(label)
            .font(.system(size: 11.5, weight: .bold))
            .foregroundColor(.white)
            .frame(width: 72, height: 26)
            .background(active ? PokeTheme.action : PokeTheme.shellAccent)
            .clipShape(Capsule())
            .accessibilityLabel("\(btn.label) button")

        if interactive {
            Button { selectTarget(.button(btn)) } label: { view }
                .buttonStyle(.plain)
        } else {
            view
        }
    }

    @ViewBuilder
    private func centerPill(_ btn: GamepadButton, label: String, active: Bool, interactive: Bool) -> some View {
        let view = Text(label)
            .font(.system(size: 10.5, weight: .bold))
            .foregroundColor(.white)
            .frame(width: 56, height: 22)
            .background(active ? PokeTheme.action : PokeTheme.shellAccent)
            .clipShape(Capsule())
            .accessibilityLabel("\(btn.label) button")

        if interactive {
            Button { selectTarget(.button(btn)) } label: { view }
                .buttonStyle(.plain)
        } else {
            view
        }
    }

    @ViewBuilder
    private func dpadView(effMask: UInt32, interactive: Bool) -> some View {
        let upOn = isButtonActive(.dpadUp, effectiveMask: effMask)
        let downOn = isButtonActive(.dpadDown, effectiveMask: effMask)
        let leftOn = isButtonActive(.dpadLeft, effectiveMask: effMask)
        let rightOn = isButtonActive(.dpadRight, effectiveMask: effMask)

        ZStack {
            // Core cross block
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.white)
                .frame(width: 28, height: 28)

            dpadArm(btn: .dpadUp, active: upOn, interactive: interactive)
                .frame(width: 28, height: 30)
                .offset(y: -26)
            dpadArm(btn: .dpadDown, active: downOn, interactive: interactive)
                .frame(width: 28, height: 30)
                .offset(y: 26)
            dpadArm(btn: .dpadLeft, active: leftOn, interactive: interactive)
                .frame(width: 30, height: 28)
                .offset(x: -26)
            dpadArm(btn: .dpadRight, active: rightOn, interactive: interactive)
                .frame(width: 30, height: 28)
                .offset(x: 26)
        }
    }

    @ViewBuilder
    private func dpadArm(btn: GamepadButton, active: Bool, interactive: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(active ? PokeTheme.action : Color.white)
            .accessibilityLabel(btn.label)
        if interactive {
            Button { selectTarget(.button(btn)) } label: { shape }
                .buttonStyle(.plain)
        } else {
            shape
        }
    }

    @ViewBuilder
    private func stickWell(
        title: String,
        sx: Int16,
        sy: Int16,
        pressed: Bool,
        interactive: Bool,
        onTap: @escaping () -> Void
    ) -> some View {
        let nx = max(-1.0, min(1.0, Double(sx) / 32767.0)) * 9.0
        let ny = max(-1.0, min(1.0, Double(sy) / 32767.0)) * 9.0
        let moved = abs(nx) > 1.2 || abs(ny) > 1.2
        let capActive = pressed || moved

        let stick = ZStack {
            Circle()
                .fill(PokeTheme.shellWell)
                .frame(width: 56, height: 56)
            Circle()
                .fill(capActive ? PokeTheme.action : Color.white)
                .frame(width: 32, height: 32)
                .offset(x: nx, y: ny)
        }
        .accessibilityLabel(title)

        if interactive {
            Button(action: onTap) { stick }
                .buttonStyle(.plain)
        } else {
            stick
        }
    }

    @ViewBuilder
    private func faceDiamond(effMask: UInt32, keyMap: KeyMapProfile?, interactive: Bool) -> some View {
        ZStack {
            faceCircle(.x, label: glyph(for: .x, defaultText: "X", keyMap: keyMap), active: isButtonActive(.x, effectiveMask: effMask), interactive: interactive)
                .offset(y: -31)
            faceCircle(.y, label: glyph(for: .y, defaultText: "Y", keyMap: keyMap), active: isButtonActive(.y, effectiveMask: effMask), interactive: interactive)
                .offset(x: -31)
            faceCircle(.b, label: glyph(for: .b, defaultText: "B", keyMap: keyMap), active: isButtonActive(.b, effectiveMask: effMask), interactive: interactive)
                .offset(y: 31)
            faceCircle(.a, label: glyph(for: .a, defaultText: "A", keyMap: keyMap), active: isButtonActive(.a, effectiveMask: effMask), interactive: interactive)
                .offset(x: 31)
        }
    }

    @ViewBuilder
    private func faceCircle(_ btn: GamepadButton, label: String, active: Bool, interactive: Bool) -> some View {
        let view = ZStack {
            Circle()
                .fill(active ? PokeTheme.action : Color.white)
                .frame(width: 34, height: 34)
            Text(label)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(active ? .white : PokeTheme.shell)
        }
        .accessibilityLabel("\(btn.label) button")

        if interactive {
            Button { selectTarget(.button(btn)) } label: { view }
                .buttonStyle(.plain)
        } else {
            view
        }
    }
}
