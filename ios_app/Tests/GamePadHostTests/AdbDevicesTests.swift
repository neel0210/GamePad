#if os(macOS)
import XCTest
@testable import GamePadHost

final class AdbDevicesTests: XCTestCase {
    func testParseReady() {
        let out = "List of devices attached\nR5CX123ABC\tdevice\n\n"
        XCTAssertEqual(
            HostDiscoveryAdvertiser.parseAdbDevices(out),
            .ready("R5CX123ABC")
        )
    }

    func testParseStates() {
        XCTAssertEqual(
            HostDiscoveryAdvertiser.parseAdbDevices("List of devices attached\n\n"),
            .noDevice
        )
        XCTAssertEqual(
            HostDiscoveryAdvertiser.parseAdbDevices("List of devices attached\nabc\tunauthorized\n"),
            .unauthorized
        )
        XCTAssertEqual(
            HostDiscoveryAdvertiser.parseAdbDevices("List of devices attached\nabc\toffline\n"),
            .offline
        )
        XCTAssertEqual(
            HostDiscoveryAdvertiser.parseAdbDevices(
                "* daemon not running; starting now at tcp:5038\n* daemon started successfully\nList of devices attached\nabc\tdevice\n"
            ),
            .ready("abc")
        )
    }

    func testParsePrefersPhysicalAndUnauthorizedOverEmulator() {
        XCTAssertEqual(
            HostDiscoveryAdvertiser.parseAdbDevices(
                "List of devices attached\nemulator-5554\tdevice\nabc\tunauthorized\n"
            ),
            .unauthorized
        )
        XCTAssertEqual(
            HostDiscoveryAdvertiser.parseAdbDevices(
                "List of devices attached\nemulator-5554\tdevice\nphone1\tdevice\n"
            ),
            .ready("phone1")
        )
    }
}
#endif
