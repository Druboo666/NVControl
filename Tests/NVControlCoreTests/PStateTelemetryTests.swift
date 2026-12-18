import XCTest
@testable import NVControlCore

final class PStateTelemetryTests: XCTestCase {
    func testLegacyMaskIsDecodedWithoutAffectingPower() {
        for (mask, state) in [(1, 0), (2, 1), (8, 3), (32, 5), (256, 8), (4096, 12), (32768, 15)] {
            let sample = TelemetryParsers.parseSmiOutput("pstate P\(mask)\npower_w 43.2",
                                                        pstateEncoding: .legacyRUSDBitmask)
            XCTAssertEqual(sample.pstate, "P\(state)")
            XCTAssertEqual(sample.powerW, 43.2)
        }
    }

    func testSelectedGPUReportKeepsNormalizedStates() {
        for state in [0, 1, 5, 8, 12, 15] {
            var sensors = MenuSensors()
            var history = MenuFanHistory()
            XCTAssertTrue(sensors.acceptSensorReport("""
            sensors_version 1
            nvaccel_registry_id 100
            pci_registry_id 200
            pstate P\(state)
            """, accelerator: 100, pci: 200, history: &history))
            XCTAssertEqual(sensors.sample.pstate, "P\(state)")
        }
    }

    func testUnknownValuesDoNotShowMadeUpStates() {
        for raw in ["P0", "P3", "P257", "P65536", "P4294967295", "n/a", "P-1"] {
            let sample = TelemetryParsers.parseSmiOutput("pstate \(raw)", pstateEncoding: .legacyRUSDBitmask)
            XCTAssertNil(sample.pstate, raw)
            XCTAssertFalse(sample.available, raw)
        }
        for raw in ["P32", "P256", "n/a"] {
            XCTAssertNil(TelemetryParsers.parseSmiOutput("pstate \(raw)").pstate, raw)
        }
    }

    func testDashboardPollDecodesLegacyHelperOutput() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let helper = directory.appendingPathComponent("nvmtl-smi")
        try "#!/bin/sh\nprintf 'pstate P256\\npower_w 43.2\\n'\n".write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let sample = await SystemAccess.pollSmi(smiPath: helper.path)
        XCTAssertEqual(sample.pstate, "P8")
        XCTAssertEqual(sample.powerW, 43.2)
    }
}
