import CoreGraphics
import XCTest
@testable import NVControlCore

final class VariableRefreshTests: XCTestCase {
    private let main = CGRect(x: 0, y: 0, width: 2560, height: 1440)
    private let second = CGRect(x: 2560, y: 0, width: 1920, height: 1080)

    private func window(_ bounds: CGRect, pid: pid_t = 7, layer: Int = 0, alpha: Double = 1) -> ScreenWindow {
        ScreenWindow(pid: pid, layer: layer, alpha: alpha, bounds: bounds)
    }

    func testFullScreenWindowsAreRecognised() {
        XCTAssertTrue(ScreenWindow.isFullScreen([window(main)], front: 7, displays: [main]))
        XCTAssertTrue(ScreenWindow.isFullScreen([window(main, layer: 25)], front: 7, displays: [main]))
        XCTAssertTrue(ScreenWindow.isFullScreen([window(second)], front: 7, displays: [main, second]))
    }

    func testOtherWindowsAreNot() {
        let maximised = CGRect(x: 0, y: 30, width: 2560, height: 1410)
        XCTAssertFalse(ScreenWindow.isFullScreen([window(maximised)], front: 7, displays: [main]))
        XCTAssertFalse(ScreenWindow.isFullScreen([window(main, pid: 8)], front: 7, displays: [main]))
        XCTAssertFalse(ScreenWindow.isFullScreen([window(main, layer: -2_147_483_623)], front: 7, displays: [main]))
        XCTAssertFalse(ScreenWindow.isFullScreen([window(main, alpha: 0)], front: 7, displays: [main]))
        XCTAssertFalse(ScreenWindow.isFullScreen([window(second)], front: 7, displays: [main]))
        XCTAssertFalse(ScreenWindow.isFullScreen([window(main)], front: 7, displays: []))
    }

    func testEachChoiceGivesTheDriverValue() {
        for fullScreen in [false, true] {
            XCTAssertEqual(VRRMode.off.policy(fullScreen: fullScreen), 0)
            XCTAssertEqual(VRRMode.always.policy(fullScreen: fullScreen), 2)
            XCTAssertEqual(VRRMode.fullScreen.policy(fullScreen: fullScreen), fullScreen ? 2 : 0)
        }
        XCTAssertNil(VRRMode(rawValue: "sometimes"))
    }

    func testWaitingIsShownOnlyWhenTheDriverHoldsTheFixedRate() {
        XCTAssertTrue(VRRDriver.waitsForSteadyFrames(policy: 2, steadyOnly: 1, running: false))
        XCTAssertFalse(VRRDriver.waitsForSteadyFrames(policy: 2, steadyOnly: 1, running: true))
        XCTAssertFalse(VRRDriver.waitsForSteadyFrames(policy: 0, steadyOnly: 1, running: false))
        XCTAssertFalse(VRRDriver.waitsForSteadyFrames(policy: 2, steadyOnly: 0, running: false))
        XCTAssertFalse(VRRDriver.waitsForSteadyFrames(policy: 2, steadyOnly: nil, running: false))
    }
}
