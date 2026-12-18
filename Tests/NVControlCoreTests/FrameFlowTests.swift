import XCTest
@testable import NVControlCore

final class FrameFlowTests: XCTestCase {
    private func screen(_ n: Int, serial: UInt32? = nil, mirror: UInt32? = nil) -> FlowDisplay {
        FlowDisplay(id: UInt32(400+n), identity: .init(vendor: 5,product: 10,serial: serial ?? UInt32(n+1)),
                    name: "", mode: "60 Hz", mirror: mirror)
    }
    private func output(_ n: Int, head: Int, gpu: UInt64 = 1) -> FlowDisplay.Output {
        .init(identity: screen(n).identity, name: "Test \(n)", head: head, registry: UInt64(1800+n), gpu: gpu)
    }

    func testFramePathWordingAndMeasuredZero() {
        let zh = ChineseStrings.table
        XCTAssertEqual(zh["P010 bind → commit"], "P010 绑定 → 提交")
        XCTAssertEqual(zh["Not sampled"], "本次未采到")
        XCTAssertEqual(zh["GPU buffer copy"], "GPU 缓冲拷贝")
        XCTAssertTrue(zh["Only matched 10-bit texture events: time from observed P010 binding to commit of the same command. Not binding or decode time, hardware decoding status, or video frame rate."]?.contains("不表示硬解") == true)
        var measured = FlowTimings.Measurement()
        XCTAssertNil(measured.mean)
        measured.add(0)
        XCTAssertEqual(measured.mean, 0)
        XCTAssertEqual(measured.count, 1)
        measured.add(0.42)
        XCTAssertEqual(measured.mean, 0.21)
        XCTAssertEqual(measured.count, 2)
    }

    func testSingleAndMultipleDisplaysAreMappedByIdentityNotOrder() {
        for count in 1...8 {
            let screens = (0..<count).map { screen($0) }
            let outputs = (0..<count).reversed().map { output($0,head: (3 * $0 + 2) % 8) }
            let results = FlowDisplay.resolve(screens, outputs: outputs)
            XCTAssertEqual(results.count,count)
            for (i,display) in results.enumerated() {
                XCTAssertEqual(display.head,(3 * i + 2) % 8)
                XCTAssertEqual(display.name,"Test \(i)")
            }
        }
        let mirror = screen(1, mirror:400)
        let mapped = FlowDisplay.resolve([screen(0),mirror], outputs:[output(0,head:4),output(1,head:7)])
        XCTAssertEqual(mapped[1].mirror,400)
        XCTAssertEqual(mapped[1].head,7)
        XCTAssertNil(FlowDisplay.resolve([screen(0)], outputs:[output(0,head:8)])[0].head)
    }

    func testNoHeadGuessesOnAmbiguousHardware() {
        let twins = [screen(0,serial:0),screen(1,serial:0)]
        let mappings = [output(0,head:0),output(1,head:1)]
        XCTAssertTrue(FlowDisplay.resolve(twins, outputs:mappings).allSatisfy { $0.head == nil })
        XCTAssertNil(FlowDisplay.resolve([screen(0,serial:0)], outputs:mappings)[0].head)
        XCTAssertNil(FlowDisplay.resolve([screen(0)], outputs:[output(0,head:1),output(1,head:1)])[0].head)
        XCTAssertNil(FlowDisplay.resolve([screen(0)], outputs:[])[0].head)
        XCTAssertNil(FlowDisplay.resolve([screen(0)], outputs:[output(0,head:1),output(1,head:2,gpu:2)])[0].head)
    }

    func testIntervalBreaksAtHotPlugPolicyChangeSleepAndCounterReset() throws {
        let displays = FlowDisplay.resolve([screen(0)],outputs:[output(0,head:4)])
        let before = FlowSnapshot(time:10,trace:0,metrics:["nvrmfb_copy_present_gpu_h4":10,
            "nvrmfb_copy_present_latched_h4":20,"nvrmfb_copy_present_gpu_completed":100,
            "nvrmfb_copy_present_gpu_us":2500],displays:displays)
        func next(time:Double=11, count:UInt64=104, trace:Int32=0, screens:[FlowDisplay]?=nil) -> FlowSnapshot {
            FlowSnapshot(time:time,trace:trace,metrics:["nvrmfb_copy_present_gpu_h4":14,
                "nvrmfb_copy_present_latched_h4":25,"nvrmfb_copy_present_gpu_completed":count,
                "nvrmfb_copy_present_gpu_us":5500],displays:screens ?? displays)
        }
        let sample = try XCTUnwrap(next().difference(from:before))
        XCTAssertEqual(sample.copyMS,0.75)
        XCTAssertEqual(sample.output(displays[0])?.copies,4)
        XCTAssertEqual(sample.output(displays[0])?.flips,5)
        XCTAssertNil(sample.output(displays[0])?.retries)
        XCTAssertNil(sample.output(screen(4)))
        XCTAssertNil(next(time:18).difference(from:before))
        XCTAssertNil(next(count:1).difference(from:before))
        XCTAssertNil(next(trace:1).difference(from:before))
        XCTAssertNil(next(screens:[]).difference(from:before))
        XCTAssertNil(next(count:100).difference(from:before)?.copyMS)
    }

    func testCommandMatchingBothOrdersAndIdentityGates() {
        let boot = UUID(), image = UUID()
        let cpu = "event=cpu_wait pid=77 cb=cdef entry_mach=100 commit_return_mach=200 wait_end_mach=230"
        let gpu = "event=gpu_wait pid=77 cb=cdef part=0 submit_accepted_mach=150 wait_begin_mach=170 wait_end_mach=450 wait_api_ticks=270 calls=1 vk_result=0"
        func event(_ msg:String, sender:UUID?=nil, session:String="") -> Data {
            Data("""
            {"eventMessage":"\(msg)","processID":77,"senderImageUUID":"\((sender ?? image).uuidString)","bootUUID":"\(session)"}
            """.utf8)
        }
        for pair in [[cpu,gpu],[gpu,cpu]] {
            var reader = FlowTimingReader(pid:77,image:image,boot:boot,msPerTick:0.001,notBefore:50)
            reader.read(event("event=p010_bind pid=77 cb=cdef t=60 bind=handled"),now:100)
            reader.read(event("event=p010_bind pid=77 cb=cdef t=70 bind=handled"),now:100)
            reader.read(event(pair[0]),now:500)
            reader.read(event(pair[1],session:boot.uuidString),now:500)
            reader.read(event(gpu),now:500)
            let m = reader.drain(now:500)
            XCTAssertEqual(m.commit.mean,0.1)
            XCTAssertEqual(m.binding.count,1)
            XCTAssertEqual(m.binding.mean,0.04)
            XCTAssertEqual(m.acceptance.mean,0.05)
            XCTAssertEqual(m.completion.mean,0.3)
            XCTAssertEqual(m.fence.mean,0.27)
            XCTAssertEqual(m.completion.count,1)
            XCTAssertEqual(m.lastCommand?.observed ?? 0,0.35,accuracy:0.000001)
            XCTAssertNil(reader.drain(now:600).commit.mean)
        }
        var broken = FlowTimingReader(pid:77,image:image,boot:boot,msPerTick:0.001)
        broken.read(event(cpu,sender:UUID()),now:500)
        broken.read(event(gpu,session:UUID().uuidString),now:500)
        broken.read(event(gpu.replacingOccurrences(of:"pid=77",with:"pid=78")),now:500)
        broken.read(event(gpu.replacingOccurrences(of:"result=0",with:"result=1")),now:500)
        broken.read(event(cpu),now:4_000_000)
        broken.read(event(gpu),now:80)
        let empty = broken.drain(now:4_000_001)
        XCTAssertNil(empty.commit.mean)
        XCTAssertNil(empty.completion.mean)
        XCTAssertNil(empty.lastCommand)
    }

    func testPairedBindingIsMeasuredForOrdinaryAndWaitingSubmissions() {
        let image = UUID(), boot = UUID()
        let submit = "event=p010_submit pid=77 cb=cdef bound_mach=60 entry_mach=100 bind=handled"
        let marked = "event=p010_bind pid=77 cb=cdef t=60 bind=handled pair=submit"
        let wait = "event=cpu_wait pid=77 cb=cdef entry_mach=92 commit_return_mach=200 wait_end_mach=230"
        func event(_ msg: String, pid: Int = 77, sender: UUID? = nil, session: UUID? = nil) -> Data {
            Data(#"{"eventMessage":"\#(msg)","processID":\#(pid),"senderImageUUID":"\#(sender ?? image)","bootUUID":"\#(session ?? boot)"}"#.utf8)
        }
        for messages in [[submit], [marked, wait, submit], [submit, wait, marked], [wait, marked, submit]] {
            var reader = FlowTimingReader(pid: 77, image: image, boot: boot, msPerTick: 0.001, notBefore: 50)
            for msg in messages { reader.read(event(msg), now: 500) }
            let measured = reader.drain(now: 500)
            XCTAssertEqual(measured.binding.count, 1)
            XCTAssertEqual(measured.binding.mean, 0.04)
            XCTAssertEqual(measured.commit.count, messages.contains(wait) ? 1 : 0)
            XCTAssertNil(measured.completion.mean)
            reader.read(event(submit), now: 501)
            XCTAssertNil(reader.drain(now: 501).binding.mean)
        }
        var missing = FlowTimingReader(pid: 77, image: image, boot: boot, msPerTick: 0.001, notBefore: 50)
        missing.read(event(marked), now: 500)
        missing.read(event(wait), now: 500)
        missing.read(event(submit, pid: 78), now: 500)
        missing.read(event(submit, sender: UUID()), now: 500)
        missing.read(event(submit, session: UUID()), now: 500)
        missing.read(event(submit.replacingOccurrences(of: "pid=77", with: "pid=78")), now: 500)
        missing.read(event(submit.replacingOccurrences(of: "bound_mach=60", with: "bound_mach=101")), now: 500)
        missing.read(event(submit.replacingOccurrences(of: "bound_mach=60", with: "bound_mach=40")), now: 500)
        missing.read(event(submit), now: 4_000_000)
        XCTAssertNil(missing.drain(now: 4_000_000).binding.mean)
    }

    func testMissingProviderDoesNotImplyDisabledAndRuntimeChangesResetBaseline() throws {
        let display = try XCTUnwrap(FlowDisplay.resolve([screen(0)], outputs: [output(0, head: 0)]).first)
        let counters: [String: UInt64] = ["nvrmfb_copy_present_gpu_h0": 42]
        let start = FlowSnapshot(time: 1, trace: 0, metrics: counters, displays: [display])
        var next = FlowSnapshot(time: 2, trace: 0, metrics: counters, displays: [display])
        XCTAssertEqual(next.difference(from: start)?.copyActivity(display), .inactive)
        next.copyDisabled = true
        XCTAssertNil(next.difference(from: start))
        let disabled = FlowSnapshot(time: 3, trace: 0, metrics: counters, displays: [display], copyDisabled: true)
        XCTAssertEqual(disabled.difference(from: next)?.copyActivity(display), .pathDisabled)
        XCTAssertEqual(FlowInterval(seconds: 1, changes: [:], tracing: false, copyDisabled: true).copyActivity(display), .unavailable)
    }

    func testCopyStateNeverUsesOrdinaryFlipCounters() throws {
        var fb = output(0, head: 4)
        fb.privateCopyProvider = false
        let disabled = try XCTUnwrap(FlowDisplay.resolve([screen(0)], outputs: [fb]).first)
        fb.privateCopyProvider = true
        let display = try XCTUnwrap(FlowDisplay.resolve([screen(0)], outputs: [fb]).first)
        let direct = ["nvrmfb_flip_n": UInt64(100)]
        let missing = FlowInterval(seconds: 1, changes: direct, tracing: false)
        XCTAssertEqual(missing.copyActivity(disabled), .unavailable)
        XCTAssertNil(missing.output(display)?.copies)
        XCTAssertNil(missing.output(display)?.flips)
        let zero = FlowInterval(seconds: 1, changes: direct.merging([
            "nvrmfb_copy_present_gpu_h4": 0, "nvrmfb_copy_present_latched_h4": 0
        ], uniquingKeysWith: max), tracing: false)
        XCTAssertEqual(zero.copyActivity(disabled), .pathDisabled)
        XCTAssertEqual(zero.copyActivity(display), .inactive)
        XCTAssertEqual(zero.output(display)?.copies, 0)
        XCTAssertEqual(zero.output(display)?.flips, 0)
        let active = FlowInterval(seconds: 1, changes: ["nvrmfb_copy_present_gpu_h4": 1], tracing: false)
        XCTAssertEqual(active.copyActivity(display), .active)
    }

    func testReferenceSamplesHaveOneSourceAndSeparateHandoffs() {
        for frame in FrameReplay.examples {
            XCTAssertEqual(frame.outputs.count,2)
            for p in frame.outputs {
                XCTAssertEqual(p.times.count,8)
                XCTAssertEqual(p.times,p.times.sorted())
                XCTAssertLessThanOrEqual(p.gpuDone,p.times[3])
            }
            let stops = FrameReplay.stops(for:frame.outputs)
            XCTAssertEqual(stops.map(\.time), Array(Set(stops.map(\.time))).sorted())
            XCTAssertEqual(stops.last?.time,frame.outputs.map { $0.times.last! }.max())
        }
    }

    func testWitnessImportRejectsBrokenLinksAndNeverTreatsApertureCopiesAsFlips() throws {
        let fixture = """
        {"0":{"source":{"frame":0,"pid":4,"session":2,"sid":12,"seed":1,"t":100,"pts":100,"scale":60000},
        "heads":[{"head":3,"flip":44,"status":"partial","example_path":[
        {"pid":4,"session":3,"sid":11,"seed":5,"src":12,"srcseed":1,"bound":110,"t":125,"gpu_done":120,"writer":0,"submit_seq":4,"pub":1},
        {"pid":6,"session":7,"sid":20,"seed":9,"src":11,"srcseed":5,"bound":135,"t":145,"gpu_done":144,"writer":10,"submit_seq":8,"pub":1}],
        "copy_begin":[{"t":150,"route":"buffered","op":"private_gpu_vram_copy",END}],
        "buffered_copy":[{"t":158,"route":"buffered","op":"private_gpu_vram_copy","copy_begin":150,"copy_end":158,END}],
        "copy_check":[{"t":160,"route":"buffered","op":"private_gpu_vram_copy","copy_begin":150,"copy_end":158,"valid":1,END}],
        "swap":[{"t":165,END}],"latch":[{"t":181,END}]}]}}
        """.replacingOccurrences(of:"END",with:#""head":3,"head_space":"kms","pipe":1,"writer":10,"sid":20,"flip":44"#)
        let good = try FrameReplay.decode(Data(fixture.utf8))
        XCTAssertEqual(good.first?.outputs.first?.head,3)
        XCTAssertEqual(good.first?.outputs.first?.times.last ?? 0,0.000081,accuracy:0.000001)
        for (a,b) in [("buffered\"","active_aperture\""),("kms","pipe"),("\"valid\":1","\"valid\":0"),
                      ("\"t\":181","\"t\":159"),("\"srcseed\":5","\"srcseed\":6"),("\"t\":165,\"head\":3","\"t\":165,\"head\":2")] {
            let bad = fixture.replacingOccurrences(of:a,with:b)
            let parsed = try FrameReplay.decode(Data(bad.utf8))
            XCTAssertEqual(parsed.first?.unavailable,1,a)
            XCTAssertTrue(parsed[0].outputs.isEmpty)
        }
        XCTAssertThrowsError(try FrameReplay.decode(Data("{}".utf8)))
        XCTAssertThrowsError(try FrameReplay.decode(Data(fixture.utf8),denominator:0))
    }
}
