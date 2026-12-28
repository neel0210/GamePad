#if os(macOS)
import XCTest
@testable import GamePadHost

final class PermissionsTests: XCTestCase {
    func testHardCheckReportFlagsAllMissingItemsIndividually() {
        let report = PermissionsManager.buildReport(
            ax: false,
            post: false,
            listen: false,
            secure: true,
            bonjourReady: false,
            udpBound: false,
            localNetworkIssue: nil,
            loopbackVerified: false,
            loopbackLatencyMs: nil,
            loopbackDetail: "Blocked"
        )
        XCTAssertFalse(report.allPassed)
        XCTAssertEqual(report.checks.count, 6)
        XCTAssertTrue(report.missingTitles.contains("Accessibility"))
        XCTAssertTrue(report.missingTitles.contains("HID Event Injection"))
        XCTAssertTrue(report.missingTitles.contains("Input Monitoring"))
        XCTAssertTrue(report.missingTitles.contains("Local Network"))
        XCTAssertTrue(report.missingTitles.contains("Secure Keyboard Entry"))
        XCTAssertTrue(report.missingTitles.contains("Live HID Pipeline (Hard Check)"))
    }

    func testHardCheckReportFlagsRelaunchWhenPostEventCachedFalse() {
        let report = PermissionsManager.buildReport(
            ax: true,
            post: false,
            listen: true,
            secure: false,
            bonjourReady: true,
            udpBound: true,
            localNetworkIssue: nil,
            loopbackVerified: false,
            loopbackLatencyMs: nil,
            loopbackDetail: "Relaunch app"
        )
        XCTAssertFalse(report.allPassed)
        let postItem = report.checks.first { $0.id == "post_event" }
        XCTAssertEqual(postItem?.action, .relaunchApp)
    }

    func testHardCheckReportFailsWhenLoopbackFailsDespiteTccGrants() {
        let report = PermissionsManager.buildReport(
            ax: true,
            post: true,
            listen: true,
            secure: false,
            bonjourReady: true,
            udpBound: true,
            localNetworkIssue: nil,
            loopbackVerified: false,
            loopbackLatencyMs: nil,
            loopbackDetail: "Posted HID event was dropped"
        )
        XCTAssertFalse(report.allPassed)
        XCTAssertEqual(report.missingTitles, ["Live HID Pipeline (Hard Check)"])
    }

    func testHardCheckReportPassesOnlyWhenAllChecksAndLoopbackPass() {
        let report = PermissionsManager.buildReport(
            ax: true,
            post: true,
            listen: true,
            secure: false,
            bonjourReady: true,
            udpBound: true,
            localNetworkIssue: nil,
            loopbackVerified: true,
            loopbackLatencyMs: 6.4,
            loopbackDetail: "HID event loopback delivered in 6.4 ms"
        )
        XCTAssertTrue(report.allPassed)
        XCTAssertTrue(report.missingTitles.isEmpty)
        XCTAssertEqual(report.loopbackLatencyMs ?? 0, 6.4, accuracy: 0.01)
    }
}
#endif
