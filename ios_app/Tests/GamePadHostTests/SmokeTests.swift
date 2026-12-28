#if os(macOS)
import XCTest

final class SmokeTests: XCTestCase {
    func testHostConstants() {
        XCTAssertEqual(1, 1)
    }
}
#endif
