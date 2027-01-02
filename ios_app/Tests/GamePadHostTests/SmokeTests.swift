#if os(macOS)
import XCTest
@testable import GamePadHost

final class SmokeTests: XCTestCase {
    func testHostProtocolAndPaywallConstants() {
        XCTAssertEqual(ProtocolConstants.headerSize, 24)
        XCTAssertEqual(ProtocolConstants.aeadTagSize, 16)
        XCTAssertEqual(PlayerSlots.freeMaxPlayers, 1)
        XCTAssertEqual(PlayerSlots.maxPlayers(isPro: false), 1)
        XCTAssertEqual(PlayerSlots.maxPlayers(isPro: true), 4)

        let adv = HostDiscoveryAdvertiser()
        XCTAssertEqual(adv.localAppVersion, "0.97.4")
        XCTAssertEqual(
            HostDiscoveryAdvertiser.parseAdbDevices("List of devices attached\n\n"),
            .noDevice
        )
        XCTAssertEqual(
            HostDiscoveryAdvertiser.parseAdbDevices("List of devices attached\nABC123\tunauthorized\n"),
            .unauthorized
        )
        XCTAssertEqual(
            HostDiscoveryAdvertiser.parseAdbDevices("List of devices attached\nABC123\tdevice\n"),
            .ready("ABC123")
        )
    }
}
#endif
