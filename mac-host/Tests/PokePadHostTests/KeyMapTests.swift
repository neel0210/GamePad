import XCTest
@testable import PokePadHost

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
}
