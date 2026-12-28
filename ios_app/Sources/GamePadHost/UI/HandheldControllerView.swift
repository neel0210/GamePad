#if os(macOS)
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
    let mask: UInt32
    let gamepad: GamepadState
    var keyMap: KeyMapProfile? = nil
    var selected: MapperTarget? = nil
    var onSelect: ((MapperTarget) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var effectiveMask: UInt32 {
        var eff = mask
        if gamepad.leftTrigger > 64 { eff |= GamepadButton.zl.bitMask }
        if gamepad.rightTrigger > 64 { eff |= GamepadButton.zr.bitMask }
        return eff
    }

    private func isButtonHighlighted(_ btn: GamepadButton) -> Bool {
        (effectiveMask & btn.bitMask) != 0 || selected == .button(btn)
    }

    private func displayText(for btn: GamepadButton, defaultText: String) -> String {
        if selected != nil, let keyMap, let code = keyMap.bindings[btn.rawValue] {
            return KeyMapProfile.keyGlyph(for: code).short
        }
        return defaultText
    }

    private func tap(_ target: MapperTarget) {
        onSelect?(target)
    }

    var body: some View {
        let interactive = onSelect != nil
        let eff = effectiveMask

        VStack(spacing: 12) {
            HStack {
                shoulderPill(.zl, label: displayText(for: .zl, defaultText: "ZL"), active: isButtonHighlighted(.zl), interactive: interactive)
                    .offset(y: -4)
                shoulderPill(.l, label: displayText(for: .l, defaultText: "L"), active: isButtonHighlighted(.l), interactive: interactive)
                    .offset(y: 4)
                Spacer().frame(width: 48)
                shoulderPill(.r, label: displayText(for: .r, defaultText: "R"), active: isButtonHighlighted(.r), interactive: interactive)
                    .offset(y: 4)
                shoulderPill(.zr, label: displayText(for: .zr, defaultText: "ZR"), active: isButtonHighlighted(.zr), interactive: interactive)
                    .offset(y: -4)
            }
            .frame(maxWidth: 380)

            ZStack {
                RoundedRectangle(cornerRadius: 96, style: .continuous)
                    .fill(HostTheme.shell)

                HStack(spacing: 0) {
                    dpadView(interactive: interactive)
                        .frame(width: 96, height: 96)
                        .padding(.leading, 32)

                    Spacer()

                    VStack(spacing: 22) {
                        HStack(spacing: 10) {
                            centerPill(.select, label: displayText(for: .select, defaultText: "SELECT"), active: isButtonHighlighted(.select), interactive: interactive)
                            centerPill(.start, label: displayText(for: .start, defaultText: "START"), active: isButtonHighlighted(.start), interactive: interactive)
                        }

                        HStack(spacing: 38) {
                            stickWell(
                                title: "Left Stick",
                                sx: gamepad.leftStickX,
                                sy: gamepad.leftStickY,
                                pressed: isButtonHighlighted(.l3) || isLeftStickDirSelected,
                                interactive: interactive,
                                onTap: { tap(.button(.l3)) }
                            )
                            stickWell(
                                title: "Right Stick",
                                sx: gamepad.rightStickX,
                                sy: gamepad.rightStickY,
                                pressed: isButtonHighlighted(.r3) || isRightStickDirSelected,
                                interactive: interactive,
                                onTap: { tap(.button(.r3)) }
                            )
                        }
                    }
                    .offset(y: 12)

                    Spacer()

                    faceDiamond(interactive: interactive)
                        .frame(width: 108, height: 108)
                        .padding(.trailing, 32)
                }
            }
            .frame(maxWidth: 454, minHeight: 196, maxHeight: 196)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: eff)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: selected)
    }

    private var isLeftStickDirSelected: Bool {
        if case .leftStickDirection = selected { return true }
        return false
    }

    private var isRightStickDirSelected: Bool {
        if case .rightStickDirection = selected { return true }
        return false
    }

    @ViewBuilder
    private func shoulderPill(_ btn: GamepadButton, label: String, active: Bool, interactive: Bool) -> some View {
        let view = Text(label)
            .font(.system(size: 11.5, weight: .bold))
            .foregroundColor(.white)
            .frame(width: 72, height: 26)
            .background(active ? HostTheme.action : HostTheme.shellAccent)
            .clipShape(Capsule())
            .accessibilityLabel("\(btn.label) button")

        if interactive {
            Button { tap(.button(btn)) } label: { view }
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
            .background(active ? HostTheme.action : HostTheme.shellAccent)
            .clipShape(Capsule())
            .accessibilityLabel("\(btn.label) button")

        if interactive {
            Button { tap(.button(btn)) } label: { view }
                .buttonStyle(.plain)
        } else {
            view
        }
    }

    @ViewBuilder
    private func dpadView(interactive: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.white)
                .frame(width: 28, height: 28)

            dpadArm(btn: .dpadUp, active: isButtonHighlighted(.dpadUp), interactive: interactive)
                .frame(width: 28, height: 30)
                .offset(y: -26)
            dpadArm(btn: .dpadDown, active: isButtonHighlighted(.dpadDown), interactive: interactive)
                .frame(width: 28, height: 30)
                .offset(y: 26)
            dpadArm(btn: .dpadLeft, active: isButtonHighlighted(.dpadLeft), interactive: interactive)
                .frame(width: 30, height: 28)
                .offset(x: -26)
            dpadArm(btn: .dpadRight, active: isButtonHighlighted(.dpadRight), interactive: interactive)
                .frame(width: 30, height: 28)
                .offset(x: 26)
        }
    }

    @ViewBuilder
    private func dpadArm(btn: GamepadButton, active: Bool, interactive: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(active ? HostTheme.action : Color.white)
            .accessibilityLabel(btn.label)
        if interactive {
            Button { tap(.button(btn)) } label: { shape }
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
                .fill(HostTheme.shellWell)
                .frame(width: 56, height: 56)
            Circle()
                .fill(capActive ? HostTheme.action : Color.white)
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
    private func faceDiamond(interactive: Bool) -> some View {
        ZStack {
            faceCircle(.x, label: displayText(for: .x, defaultText: "X"), active: isButtonHighlighted(.x), interactive: interactive)
                .offset(y: -31)
            faceCircle(.y, label: displayText(for: .y, defaultText: "Y"), active: isButtonHighlighted(.y), interactive: interactive)
                .offset(x: -31)
            faceCircle(.b, label: displayText(for: .b, defaultText: "B"), active: isButtonHighlighted(.b), interactive: interactive)
                .offset(y: 31)
            faceCircle(.a, label: displayText(for: .a, defaultText: "A"), active: isButtonHighlighted(.a), interactive: interactive)
                .offset(x: 31)
        }
    }

    @ViewBuilder
    private func faceCircle(_ btn: GamepadButton, label: String, active: Bool, interactive: Bool) -> some View {
        let view = ZStack {
            Circle()
                .fill(active ? HostTheme.action : Color.white)
                .frame(width: 34, height: 34)
            Text(label)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(active ? .white : HostTheme.shell)
        }
        .accessibilityLabel("\(btn.label) button")

        if interactive {
            Button { tap(.button(btn)) } label: { view }
                .buttonStyle(.plain)
        } else {
            view
        }
    }
}
#endif
