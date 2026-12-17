import XCTest
@testable import NVControlCore

final class DisplayCounterTests: XCTestCase {
    func testCounterTilesAndHeadPairsStayWithinTheirGroups() {
        let groups = DisplayCounter.Group.allCases
        XCTAssertEqual(groups, [.general, .retries, .phase, .prezero])
        let counters = DisplayCounter.allCases
        XCTAssertEqual(groups.map { group in counters.filter { $0.group == group }.count }, [16, 10, 9, 4])
        for group in groups {
            XCTAssertEqual(Set(group.highlights).count, 2)
            XCTAssertTrue(group.highlights.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.group == group } })
            for pair in group.pairs {
                XCTAssertEqual(pair.h0.group, group)
                XCTAssertEqual(pair.h1.group, group)
                XCTAssertEqual(pair.h0.rawValue.replacingOccurrences(of: "_h0", with: "_h1"), pair.h1.rawValue)
            }
        }
        XCTAssertEqual(DisplayCounter.Group.retries.pairs.count, 5)
        XCTAssertEqual(DisplayCounter.Group.phase.pairs.count, 3)
        XCTAssertEqual(DisplayCounter.Group.general.highlights, [[.waitFrame], [.expired]])
        XCTAssertEqual(DisplayCounter.Group.retries.highlights, [[.tailOK0, .tail0], [.tailOK1, .tail1]])
        XCTAssertEqual(DisplayCounter.Group.phase.highlights, [[.phaseLate0, .phaseDeferred0], [.phaseLate1, .phaseDeferred1]])
    }

    private let drivers = [LoadedKextInfo(bundleId: "com.nullmoth.NVAccel", version: "3", uuid: UUID().uuidString)]

    func testPhaseMaskAndReferenceValues() {
        var policy = DisplayPolicy()
        XCTAssertEqual(policy.phase(head: 0), .unavailable)
        for (value, h0, h1): (Int32, DisplayPolicy.Phase, DisplayPolicy.Phase) in [
            (0, .off, .off), (1, .guardLate, .off), (2, .off, .guardLate),
            (3, .guardLate, .guardLate), (4, .observe, .off), (8, .off, .observe),
            (9, .guardLate, .observe), (6, .observe, .guardLate), (12, .observe, .observe),
            (5, .off, .off), (15, .off, .off)
        ] {
            policy.phaseMask = value
            XCTAssertEqual(policy.phase(head: 0), h0)
            XCTAssertEqual(policy.phase(head: 1), h1)
        }
        let sources: [DisplayPolicy.Reference] = [.inactive, .sinkMismatch, .policyMismatch, .rasterMismatch,
                                                   .timingMismatch, .bootTiming, .requestedClock, .calibratedClock]
        for (index, source) in sources.enumerated() {
            policy.referenceSource = Int32(index)
            XCTAssertEqual(policy.reference, source)
        }
        policy.referenceSource = 8
        XCTAssertNil(policy.reference)
    }

    func testCounterDeltasShareOneIntervalAndPolicyChangesResetIt() {
        var window = CounterInterval()
        var policy = DisplayPolicy()
        policy.retry = 3
        policy.phaseMask = 1
        policy.referenceSource = 6
        let all = DisplayCounter.allCases
        let baseline = Dictionary(uniqueKeysWithValues: all.map { ($0, UInt64(1)) })
        window.record(baseline, at: 10, kexts: drivers, policy: policy)
        XCTAssertNil(window.seconds)
        XCTAssertTrue(window.reportLines.contains { $0.contains("12 attempts, 4 ms") })
        XCTAssertTrue(window.reportLines.contains { $0.contains("tail_h0: total=1 delta=pending") })
        var next = baseline
        next[.tail0] = 2
        next[.tailOK1] = 4
        next[.phaseChecks1] = 12
        next[.referenceExtra] = 3
        next[.displayHits] = 8
        window.record(next, at: 12.5, kexts: drivers, policy: policy)
        XCTAssertEqual(window.seconds, 2.5)
        XCTAssertEqual(window.changes[.tail0], 1)
        XCTAssertEqual(window.changes[.tail1], 0)
        XCTAssertEqual(window.changes[.tailOK1], 3)
        XCTAssertEqual(window.changes[.phaseChecks1], 11)
        XCTAssertEqual(window.changes[.referenceExtra], 2)
        XCTAssertEqual(window.changes[.displayHits], 7)
        XCTAssertEqual(window.changes.count, all.count)
        XCTAssertTrue(window.reportLines.contains { $0.contains("h0=guardLate h1=off") })
        policy.retry = 5
        window.record(next, at: 15, kexts: drivers, policy: policy)
        XCTAssertNil(window.seconds)
        XCTAssertTrue(window.reportLines.contains { $0.contains("6 ms total") })
        policy.referenceSource = 7
        window.record(next, at: 17, kexts: drivers, policy: policy)
        XCTAssertTrue(window.changes.isEmpty)
    }

    func testMissingCounterDoesNotBecomeZeroOrWritable() {
        var window = CounterInterval()
        window.record([.tail0: 0], at: 1, kexts: drivers)
        window.record([.tail0: 0], at: 2, kexts: drivers)
        XCTAssertTrue(window.reportLines.contains { $0.contains("tail_h0: total=0 delta=0") })
        XCTAssertTrue(window.reportLines.contains { $0.contains("tail_h1: total=unavailable delta=unavailable") })
        let keys = DisplayCounter.allCases.map { "debug." + $0.rawValue }
        XCTAssertTrue(SystemAccess.allowedLiveSysctls.isDisjoint(with: keys))
        for name in ["debug.nvaccel_iop_copy_retry", "debug.nvrmfb_vbl_phase_mask", "debug.nvrmfb_vbl_phase_reference_source_h0"] {
            XCTAssertFalse(SystemAccess.allowedLiveSysctls.contains(name))
        }
    }
}
