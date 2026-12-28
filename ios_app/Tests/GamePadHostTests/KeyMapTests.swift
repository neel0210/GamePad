#if os(macOS)
import XCTest
@testable import GamePadHost

final class KeyMapTests: XCTestCase {
    func testTransitionsOnlyEmitChangedButtons() {
        let injector = InputInjector()
        injector.activeProfile = .defaultProfile(for: .mgba)

        let t1 = injector.computeTransitions(from: 0, to: GamepadButton.a.bitMask | GamepadButton.dpadRight.bitMask)
        XCTAssertEqual(t1.count, 2)
        XCTAssertTrue(t1.allSatisfy { $0.isDown })

        // Holding A, releasing DpadRight
        let t2 = injector.computeTransitions(
            from: GamepadButton.a.bitMask | GamepadButton.dpadRight.bitMask,
            to: GamepadButton.a.bitMask
        )
        XCTAssertEqual(t2.count, 1)
        XCTAssertEqual(t2.first?.isDown, false)
    }

    func testNxPlayDefaultBindingsMatchSpec() {
        let nx = KeyMapProfile.defaultProfile(for: .nxplay)
        XCTAssertEqual(nx.bindings[GamepadButton.a.rawValue], 38)
        XCTAssertEqual(nx.bindings[GamepadButton.b.rawValue], 40)
        XCTAssertEqual(nx.bindings[GamepadButton.x.rawValue], 32)
        XCTAssertEqual(nx.bindings[GamepadButton.y.rawValue], 34)
        XCTAssertEqual(nx.bindings[GamepadButton.l.rawValue], 12)
        XCTAssertEqual(nx.bindings[GamepadButton.r.rawValue], 14)
        XCTAssertEqual(nx.bindings[GamepadButton.zl.rawValue], 6)
        XCTAssertEqual(nx.bindings[GamepadButton.zr.rawValue], 8)
        XCTAssertEqual(nx.bindings[GamepadButton.l3.rawValue], 3)
        XCTAssertEqual(nx.bindings[GamepadButton.r3.rawValue], 5)
        XCTAssertEqual(nx.bindings[GamepadButton.start.rawValue], 36)
        XCTAssertEqual(nx.bindings[GamepadButton.select.rawValue], 48)
        XCTAssertEqual(nx.bindings[GamepadButton.dpadUp.rawValue], 126)
        XCTAssertEqual(nx.bindings[GamepadButton.dpadDown.rawValue], 125)
    }

    func testLoadSavedMigratesLegacyNxPlayWasdDpad() {
        var legacy = KeyMapProfile.defaultProfile(for: .nxplay)
        legacy.bindings[GamepadButton.dpadUp.rawValue] = 13   // W
        legacy.bindings[GamepadButton.dpadDown.rawValue] = 1  // S
        legacy.bindings[GamepadButton.dpadLeft.rawValue] = 0  // A
        legacy.bindings[GamepadButton.dpadRight.rawValue] = 2 // D
        KeyMapProfile.save(legacy)

        let migrated = KeyMapProfile.loadSaved(for: .nxplay)
        XCTAssertEqual(migrated.bindings[GamepadButton.dpadUp.rawValue], 126)
        XCTAssertEqual(migrated.bindings[GamepadButton.dpadDown.rawValue], 125)
        XCTAssertEqual(migrated.bindings[GamepadButton.dpadLeft.rawValue], 123)
        XCTAssertEqual(migrated.bindings[GamepadButton.dpadRight.rawValue], 124)
        _ = KeyMapProfile.reset(for: .nxplay)
    }

    func testKeyGlyphFormatting() {
        XCTAssertEqual(KeyMapProfile.keyGlyph(for: 36).short, "↵")
        XCTAssertEqual(KeyMapProfile.keyGlyph(for: 48).short, "⇥")
        XCTAssertEqual(KeyMapProfile.keyGlyph(for: 38).short, "J")
    }

    func testEmulatorChoiceDefaultsByExtension() {
        let launcher = EmulatorLauncher()
        let gba = LocalGameFile(id: "gba-test", title: "Emerald", ext: "GBA", fileURL: URL(fileURLWithPath: "/tmp/Emerald.gba"))
        let nsp = LocalGameFile(id: "nsp-test", title: "Violet", ext: "NSP", fileURL: URL(fileURLWithPath: "/tmp/Violet.nsp"))
        let rvz = LocalGameFile(id: "rvz-test", title: "Melee", ext: "RVZ", fileURL: URL(fileURLWithPath: "/tmp/Melee.rvz"))
        let iso = LocalGameFile(id: "iso-test", title: "GT4", ext: "ISO", fileURL: URL(fileURLWithPath: "/tmp/GT4.iso"))
        XCTAssertEqual(launcher.emulatorChoice(for: gba), .mgba)
        XCTAssertEqual(launcher.emulatorChoice(for: nsp), .ryujinx)
        XCTAssertEqual(launcher.emulatorChoice(for: rvz), .dolphin)
        XCTAssertEqual(launcher.emulatorChoice(for: iso), .pcsx2)
    }

    func testRyujinxAndDolphinStickBindingsAndNoRightStickShift() {
        let injector = InputInjector()
        injector.activeProfile = .defaultProfile(for: .ryujinx)
        XCTAssertTrue(EmulatorId.ryujinx.supportsAnalogSticks)
        XCTAssertFalse(EmulatorId.ryujinx.usesRightStickShift)
        let stickTrans = injector.computeTransitions(from: 0, to: (UInt32(1) << 21) | (UInt32(1) << 24))
        XCTAssertEqual(stickTrans.map(\.keyCode).sorted(), [2, 13]) // D=2, W=13
        let rStickTrans = injector.computeTransitions(from: 0, to: UInt32(1) << 25)
        XCTAssertEqual(rStickTrans.map(\.shiftHeld), [false])
        let dpadTrans = injector.computeTransitions(from: 0, to: GamepadButton.dpadUp.bitMask)
        XCTAssertEqual(dpadTrans.map(\.keyCode), [126]) // UpArrow=126
    }
}
#endif
