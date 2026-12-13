import AppKit
import Carbon.HIToolbox
import SwiftUI

struct ControlsTabView: View {
    @ObservedObject var controller: HostController
    @State private var selected: MapperTarget = .button(.a)
    @State private var pendingConflict: (keyCode: UInt16, conflictingLabel: String)?
    @State private var keyMonitor: Any?

    private var selectedStickBits: [(bit: Int, title: String)] {
        switch selected {
        case .button(.l3), .leftStickDirection:
            return [(GamepadButton.l3.rawValue, "Click L3"), (21, "Up"), (22, "Down"), (23, "Left"), (24, "Right")]
        case .button(.r3), .rightStickDirection:
            return [(GamepadButton.r3.rawValue, "Click R3"), (25, "Up"), (26, "Down"), (27, "Left"), (28, "Right")]
        default:
            return []
        }
    }

    private var currentKeyCode: UInt16? {
        let bit = selected.rawBit
        if let saved = controller.activeKeyMap.bindings[bit] {
            return saved
        }
        switch bit {
        case 21: return UInt16(kVK_ANSI_W)
        case 22: return UInt16(kVK_ANSI_S)
        case 23: return UInt16(kVK_ANSI_A)
        case 24: return UInt16(kVK_ANSI_D)
        case 25: return UInt16(kVK_UpArrow)
        case 26: return UInt16(kVK_DownArrow)
        case 27: return UInt16(kVK_LeftArrow)
        case 28: return UInt16(kVK_RightArrow)
        default: return nil
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Controls")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundColor(PokeTheme.textPrimary)
                        Text("Click a button, then press the key it should send.")
                            .font(.system(size: 13))
                            .foregroundColor(PokeTheme.textSecondary)
                    }
                    Spacer()
                    Picker("", selection: $controller.selectedEmulator) {
                        ForEach(EmulatorId.allCases) { emu in
                            Text(emu.rawValue).tag(emu)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 176)
                }

                SurfacePanel(padding: 28) {
                    HandheldControllerView(
                        mode: .mapper(
                            keyMap: controller.activeKeyMap,
                            selected: selected,
                            onSelect: { target in
                                pendingConflict = nil
                                selected = target
                            }
                        )
                    )
                }

                SurfacePanel(padding: 18) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .center) {
                            VStack(alignment: .leading, spacing: 4) {
                                let keyName = currentKeyCode.map { KeyMapProfile.keyGlyph(for: $0).full } ?? "Unassigned"
                                Text("\(selected.displayName) sends \(keyName)")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(PokeTheme.textPrimary)
                                Text("Press a new key, or Esc to cancel.")
                                    .font(.system(size: 13))
                                    .foregroundColor(PokeTheme.textSecondary)
                            }
                            Spacer()
                            Button("Reset defaults") {
                                pendingConflict = nil
                                controller.resetKeyMap()
                            }
                            .buttonStyle(CleanSecondaryButtonStyle())
                        }

                        if !selectedStickBits.isEmpty && controller.selectedEmulator == .nxplay {
                            HStack(spacing: 8) {
                                Text("Stick input:")
                                    .font(.system(size: 12))
                                    .foregroundColor(PokeTheme.textSecondary)
                                ForEach(selectedStickBits, id: \.bit) { item in
                                    let isCur = selected.rawBit == item.bit
                                    Button(item.title) {
                                        pendingConflict = nil
                                        if item.bit == GamepadButton.l3.rawValue {
                                            selected = .button(.l3)
                                        } else if item.bit == GamepadButton.r3.rawValue {
                                            selected = .button(.r3)
                                        } else if (21...24).contains(item.bit) {
                                            selected = .leftStickDirection(item.bit)
                                        } else {
                                            selected = .rightStickDirection(item.bit)
                                        }
                                    }
                                    .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(isCur ? PokeTheme.action : Color.clear, lineWidth: 1.5)
                                    )
                                }
                            }
                        }

                        if let conflict = pendingConflict {
                            let newGlyph = KeyMapProfile.keyGlyph(for: conflict.keyCode).full
                            HStack(spacing: 12) {
                                Text("\(newGlyph) is already used by \(conflict.conflictingLabel). Assign anyway?")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(PokeTheme.pokeAmber)
                                Spacer()
                                Button("Assign anyway") {
                                    controller.updateKeyBinding(rawBit: selected.rawBit, keyCode: conflict.keyCode)
                                    pendingConflict = nil
                                }
                                .buttonStyle(CleanActionButtonStyle(compact: true))
                                Button("Cancel") {
                                    pendingConflict = nil
                                }
                                .buttonStyle(CleanSecondaryButtonStyle(compact: true))
                            }
                            .padding(10)
                            .background(PokeTheme.surfaceInset)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 760, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { installKeyCapture() }
        .onDisappear { removeKeyCapture() }
    }

    private func installKeyCapture() {
        removeKeyCapture()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if mods.contains(.command) || mods.contains(.control) || mods.contains(.option) {
                return event
            }
            if let firstResp = NSApp.keyWindow?.firstResponder,
               firstResp is NSTextView || firstResp is NSTextField {
                return event
            }
            let code = UInt16(event.keyCode)
            if Int(code) == kVK_Escape {
                pendingConflict = nil
                return nil
            }
            if let conflicting = findConflict(for: code, excludingRawBit: selected.rawBit) {
                pendingConflict = (code, conflicting)
            } else {
                pendingConflict = nil
                controller.updateKeyBinding(rawBit: selected.rawBit, keyCode: code)
            }
            return nil
        }
    }

    private func removeKeyCapture() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func findConflict(for keyCode: UInt16, excludingRawBit: Int) -> String? {
        for (bit, assigned) in controller.activeKeyMap.bindings where bit != excludingRawBit && assigned == keyCode {
            if let btn = GamepadButton(rawValue: bit) {
                return btn.label
            }
            return MapperTarget.leftStickDirection(bit).displayName
        }
        return nil
    }
}
