import XCTest
@testable import NVControlCore

final class TelemetrySampleTests: XCTestCase {
    func testUnknownSensorsLeaveGaps() {
        let missing = TelemetrySample(smi: SmiSnapshot(), kernel: KernelTelemetry())
        XCTAssertTrue(missing.tempC.isNaN)
        XCTAssertTrue(missing.gpuUtilPct.isNaN)
        XCTAssertTrue(missing.powerW.isNaN)
        XCTAssertTrue(missing.wiredMiB.isNaN)
    }

    func testMeasuredZeroAndPartialReadings() {
        var smi = SmiSnapshot()
        smi.temperatureC = 42
        smi.gpuUtilPct = 0
        var kernel = KernelTelemetry()
        kernel.hasWiredReading = true
        let sample = TelemetrySample(smi: smi, kernel: kernel)
        XCTAssertEqual(sample.tempC, 42)
        XCTAssertEqual(sample.gpuUtilPct, 0)
        XCTAssertEqual(sample.wiredMiB, 0)
        XCTAssertTrue(sample.powerW.isNaN)
    }
}
