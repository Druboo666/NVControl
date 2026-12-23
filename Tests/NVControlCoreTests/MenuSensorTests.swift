import XCTest
@testable import NVControlCore

final class MenuSensorTests: XCTestCase {
    private func registrySample(_ stats: [String: Any], top: [String: Any] = [:]) -> MenuSensors {
        var value = MenuSensors()
        value.readNative(statistics: stats, accumulated: nil, fanRPM: nil, linkStatus: nil,
                         installedMiB: 10240, acceleratorProperty: { top[$0] })
        return value
    }

    func testMemoryTemperatureIsIndependentOfCoreAndControllerLoad() {
        let gpu: [String: Any] = ["Temperature(C)": 51, "GPU Memory Utilization %": 74]
        XCTAssertNil(registrySample(gpu).memoryTemperature)
        for temperature in [1, 67, 125] {
            var stats = gpu
            stats["GPU Memory Temperature(C)"] = temperature
            let sensors = registrySample(stats)
            XCTAssertEqual(sensors.memoryTemperature, temperature)
            XCTAssertEqual(sensors.sample.temperatureC, 51)
            XCTAssertEqual(sensors.sample.memoryUtilPct, 74)
        }
    }

    func testMemoryTemperatureRequiresValidReadingOrTaggedFallback() {
        let source = "NVRMVRAMTemperatureSource"
        let key = "NVRMVRAMTemperatureC"
        let stats = "GPU Memory Temperature(C)"
        let tag = "ga102-bar0-e2a8"
        XCTAssertNil(registrySample([:], top: [key: 70]).memoryTemperature)
        XCTAssertNil(registrySample([:], top: [key: 70, source: "unknown"]).memoryTemperature)
        XCTAssertEqual(registrySample([stats: 0], top: [key: 70, source: tag]).memoryTemperature, 70)
        for invalid in [0, -1, 126, 255, true, 42.0, 1.25, "68", NSNull()] as [Any] {
            XCTAssertNil(registrySample([stats: invalid], top: [key: invalid, source: tag]).memoryTemperature)
        }
    }

    func testValidRUSDHasPriorityAndInvalidRUSDLeavesRegistryReading() {
        var history = MenuFanHistory()
        var sensors = registrySample(["GPU Memory Temperature(C)": 66])
        let header = "sensors_version 1\nnvaccel_registry_id 8\npci_registry_id 4\n"
        for sample in ["", "vram_temperature_c 0", "vram_temperature_c nan", "vram_temperature_c 255"] {
            XCTAssertTrue(sensors.acceptSensorReport(header + sample, accelerator: 8, pci: 4, history: &history))
            XCTAssertEqual(sensors.memoryTemperature, 66)
        }
        sensors.supplement(singleGPU: true) { $0 == "kern.nvgpulive" ? 1 : 88 }
        XCTAssertEqual(sensors.memoryTemperature, 66)
        XCTAssertTrue(sensors.acceptSensorReport(header + "vram_temperature_c 73.7",
                                                 accelerator: 8, pci: 4, history: &history))
        XCTAssertEqual(sensors.memoryTemperature, 74)
        XCTAssertFalse(sensors.registryMemoryTemperature)
    }

    func testWithdrawnRegistryTemperatureIsNotRestoredByPreview() throws {
        var old = registrySample(["GPU Memory Temperature(C)": 76])
        old.acceleratorID = 8
        old.pciID = 4
        old.sampledAt = Date()
        let seed = try JSONDecoder().decode(MenuSensors.self, from: JSONEncoder().encode(old))
        for value in [0, 63] {
            var live = registrySample(["GPU Memory Temperature(C)": value])
            live.acceleratorID = 8
            live.pciID = 4
            live.fillPreview(from: seed, now: Date())
            XCTAssertEqual(live.memoryTemperature, value == 0 ? nil : value)
        }
    }

    func testPreviewUsesOnlyRecentReadingsFromTheSameDevice() throws {
        let now = Date()
        var source = MenuSensors()
        source.sampledAt = now
        source.sample.powerW = 118
        source.sample.gpuUtilPct = 42
        source.usedMiB = 1700
        source.acceleratorID = 123
        source.pciID = 456
        let data = try JSONEncoder().encode(source)
        let recent = try JSONDecoder().decode(MenuSensors.self, from: data)
        var live = MenuSensors()
        live.acceleratorID = 123
        live.pciID = 111
        live.fillPreview(from: recent, now: now)
        XCTAssertNil(live.sample.powerW)
        live.pciID = 456
        live.sample.gpuUtilPct = 0
        live.usedMiB = 0
        live.fillPreview(from: recent, now: now.addingTimeInterval(30))
        XCTAssertNil(live.sample.powerW)
        live.fillPreview(from: recent, now: now.addingTimeInterval(3))
        XCTAssertEqual(live.sample.powerW, 118)
        XCTAssertEqual(live.sample.gpuUtilPct, 0)
        XCTAssertEqual(live.usedMiB, 0)
    }

    func testHelperRejectsUnversionedDuplicatedOrMismatchedSamples() {
        let header = "sensors_version 1\nnvaccel_registry_id 4294969247\npci_registry_id 4294968369\n"
        var history = MenuFanHistory()
        var s = MenuSensors()
        for output in ["temperature_c 72", header + "sensors_version 1",
                       header.replacingOccurrences(of: "4294969247", with: "0"),
                       header.replacingOccurrences(of: "4294968369", with: "4294968370")] {
            XCTAssertFalse(s.acceptSensorReport(output, accelerator: 4294969247, pci: 4294968369, history: &history))
            XCTAssertEqual(s, MenuSensors())
        }
        let output = header + """
        nvrm_gpu_id 256
        temperature_c 55.50
        vram_temperature_c 70.00
        power_w 80.023
        average_power_w 77.001
        power_limit_w requested 375.0 enforced 370.0
        util_gpu_pct 14
        pstate P1
        clock_mhz_memory 9301.000
        clock_mhz_graphics inf
        fan_sample 6
        fan_slot_0_raw_rpm 0
        fan_slot_2_raw_rpm 875
        """
        XCTAssertTrue(s.acceptSensorReport(output, accelerator: 4294969247, pci: 4294968369, history: &history))
        XCTAssertEqual(s.memoryTemperature, 70)
        XCTAssertEqual(s.averagePowerW, 77.001)
        XCTAssertEqual(s.sample.powerW, 80.023)
        XCTAssertEqual(s.sample.powerLimitEnforcedW, 370)
        XCTAssertEqual(s.sample.pstate, "P1")
        XCTAssertNil(s.sample.graphicsClockMHz)
        XCTAssertEqual(s.sample.memoryClockMHz, 9301)
        XCTAssertEqual(s.fans.map(\.id), [2])
    }

    func testAveragePowerUsesTheLastMinuteOnlyWithoutADriverAverage() {
        let start = Date(timeIntervalSince1970: 1_000)
        func reading(_ watts: Double?, after previous: MenuSensors?, at seconds: Double, pci: UInt64 = 4) -> MenuSensors {
            var s = MenuSensors()
            s.acceleratorID = 8
            s.pciID = pci
            s.sample.powerW = watts
            s.averagePower(following: previous, now: start.addingTimeInterval(seconds))
            return s
        }
        let first = reading(20, after: nil, at: 0)
        XCTAssertNil(first.averagePowerW)
        let second = reading(40, after: first, at: 5)
        XCTAssertEqual(second.averagePowerW, 30)
        XCTAssertEqual(reading(nil, after: second, at: 10).averagePowerW, 30)
        XCTAssertEqual(reading(60, after: second, at: 63).averagePowerW, 50)
        XCTAssertNil(reading(60, after: second, at: 100).averagePowerW)
        XCTAssertNil(reading(60, after: second, at: 10, pci: 5).averagePowerW)
        var native = reading(60, after: nil, at: 10)
        native.averagePowerW = 77
        native.averagePower(following: second, now: start.addingTimeInterval(10))
        XCTAssertEqual(native.averagePowerW, 77)
    }

    func testEvgaIcxCardShowsAllThreeFansEvenWhenStopped() {
        let header = "sensors_version 1\nnvaccel_registry_id 8\npci_registry_id 4\nfan_sample 6\n"
        func fans(_ text: String) -> [MenuSensors.Fan] {
            var history = MenuFanHistory()
            var s = MenuSensors()
            XCTAssertTrue(s.acceptSensorReport(header + text, accelerator: 8, pci: 4, history: &history))
            return s.fans
        }
        let stopped = fans("fan_slot_0_raw_rpm 0\nfan_slot_1_raw_rpm 0\nicx_fan_2_rpm 0\nicx_fan_3_rpm 0")
        XCTAssertEqual(stopped.map(\.id), [0, 1, 2])
        XCTAssertEqual(stopped.map(\.rpm), [0, 0, 0])
        XCTAssertEqual(fans("fan_slot_0_raw_rpm 700\nfan_slot_1_raw_rpm 700\nicx_fan_2_rpm 690\nicx_fan_3_rpm 540").map(\.rpm), [700, 690, 540])
        XCTAssertTrue(fans("fan_slot_0_raw_rpm 0\nicx_fan_2_rpm 690").isEmpty)
    }

    func testOnlyAFreshZeroOnAnObservedControllerCanIndicateAStop() {
        var history = MenuFanHistory()
        XCTAssertTrue(history.readings(device: 1, token: 2, slots: [0: 0]).isEmpty)
        XCTAssertEqual(history.readings(device: 1, token: 4, slots: [1: 901]).first?.rpm, 901)
        XCTAssertTrue(history.readings(device: 1, token: 4, slots: [1: 0]).isEmpty)
        XCTAssertTrue(history.readings(device: 1, token: 6, slots: [:]).isEmpty)
        XCTAssertEqual(history.readings(device: 1, token: 8, slots: [1: 0]).first?.rpm, 0)
        XCTAssertTrue(history.readings(device: 2, token: 10, slots: [1: 0]).isEmpty)
    }

    func testCurrentPCIeLinkOnlyUsesSpeedAndNegotiatedWidth() {
        let link = MenuSensors.decodeLink(61700)
        XCTAssertEqual(link?.0, 4)
        XCTAssertEqual(link?.1, 16)
        for invalid in [0, 0xffff, 4, 0x100, 0x134, 0x107] {
            XCTAssertNil(MenuSensors.decodeLink(invalid))
        }
    }

    func testAcceleratorMemoryAndSparseFanControllers() {
        var s = MenuSensors()
        s.readNative(statistics: ["GPU Memory Utilization %": 73, "Device Utilization %": 0],
                     accumulated: ["inUseVidMemoryBytes": 1637744640],
                     fanRPM: ["0": 0, "2": 911, "3": -1, "01": 1000, "4": false, "16": 1120],
                     linkStatus: 61700, installedMiB: 10240)
        XCTAssertEqual(s.link, "Gen4 ×16")
        XCTAssertEqual(s.sample.gpuUtilPct, 0)
        XCTAssertEqual(s.usedMiB, 1561)
        XCTAssertEqual(s.totalMiB, 10240)
        XCTAssertEqual(s.fanReadings.map(\.id), [0,2])
        XCTAssertEqual(s.fanReadings.map(\.rpm), [0,911])
    }

    func testDoNotUseGlobalPluginOnMultipleCardsOrWhenStale() {
        var s = MenuSensors()
        s.supplement(singleGPU: false) { _ in XCTFail("No global lookup"); return 1 }
        s.supplement(singleGPU: true) { $0 == "kern.nvgpulive" ? 0 : 100 }
        XCTAssertEqual(s, MenuSensors())
        s.supplement(singleGPU: true) { _ in nil }
        XCTAssertEqual(s, MenuSensors())
    }

    func testLiveSMCSupplementsWithoutReplacingNativeReadings() {
        var s = MenuSensors()
        s.sample.powerW = 76
        s.sample.graphicsClockMHz = 1910
        let values = ["kern.nvgpulive":1, "kern.nvgpuvramtemp":72, "kern.nvgpuinstpower":90000,
                      "kern.nvggpcclk":1500, "kern.nvgdramclk":9501, "kern.nvgpufancount":3,
                      "kern.nvgpufan0":0, "kern.nvgpufan2":1150, "kern.nvgutil":4578,
                      "kern.nvgvramused":4096, "kern.nvgvramtotal":8192]
        s.supplement(singleGPU: true) { values[$0] }
        XCTAssertTrue(s.usesSMC)
        XCTAssertEqual(s.sample.powerW, 76)
        XCTAssertEqual(s.sample.graphicsClockMHz, 1910)
        XCTAssertEqual(s.sample.memoryClockMHz, 9501)
        XCTAssertEqual(s.sample.gpuUtilPct,45)
        XCTAssertEqual(s.memoryTemperature,72)
        XCTAssertEqual(s.usedMiB,4096)
        XCTAssertEqual(s.fanReadings.map(\.rpm),[0,1150])
        XCTAssertEqual(s.fanReadings.map(\.id),[0,2])
    }

    func testMemoryBusyAndBARBudgetAreNotActiveVRAM() {
        var s = MenuSensors()
        s.readNative(statistics: ["GPU Memory Utilization %": 45, "vramBudgetBytes": 256 << 20],
                     accumulated: ["inUseVidMemoryBytes": 16384 << 20], fanRPM: nil,
                     linkStatus: nil, installedMiB: 8192)
        XCTAssertNil(s.usedMiB)
        let values = ["kern.nvgpulive":1, "kern.nvgpuvramtemp":0, "kern.nvgpufancount":-1,
                      "kern.nvgpufan0":450, "kern.nvgpuinstpower":95001,
                      "kern.nvgvramused":16384, "kern.nvgvramtotal":4096]
        s.supplement(singleGPU: true) { values[$0] }
        XCTAssertNil(s.usedMiB)
        XCTAssertNil(s.memoryTemperature)
        XCTAssertTrue(s.fanReadings.isEmpty)
        XCTAssertEqual(s.sample.powerW,95.001)
    }

    func testZeroAndMissingValuesStayDistinct() {
        var s = MenuSensors()
        s.readNative(statistics: [:], accumulated: ["inUseVidMemoryBytes": 0], fanRPM: nil,
                     linkStatus: nil, installedMiB: 4096)
        XCTAssertEqual(s.usedMiB, 0)
        XCTAssertTrue(s.fanReadings.isEmpty)
        s.sample.fanRPM = 0
        XCTAssertEqual(s.fanReadings.first?.rpm, 0)
    }
}
