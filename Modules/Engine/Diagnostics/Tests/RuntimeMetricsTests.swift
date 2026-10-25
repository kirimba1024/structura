import Diagnostics
import XCTest

final class RuntimeMetricsTests: XCTestCase {
    func testLateFrameRequestsAreVisibleWithoutBlamingFastCPUOrGPUWork() throws {
        var metrics = RuntimeMetrics()
        var frame = RuntimeFrame(at: 10,context: context("World"))
        frame[.terrain] = 1; frame.gpu = 7; frame.requestInterval = 480; frame.deadlineLateness = 2
        frame.cameraForward = SIMD3(0,0,-1)
        metrics.record(frame)
        let profile = try XCTUnwrap(metrics.profiles(at: 10).first)
        XCTAssertEqual(profile.cpuP95,1); XCTAssertEqual(profile.gpuP95,7)
        XCTAssertEqual(profile.requestMax,480); XCTAssertEqual(profile.deadlineMisses,1)
        XCTAssertEqual(profile.cameraForward,[0,0,-1])
        XCTAssertEqual(metrics.recentHitches(at: 10).first?.frame?.requestInterval,480)
    }
    func testIntentionalPauseStartsANewSegmentWithoutHidingARealHitch() throws {
        var metrics = RuntimeMetrics()
        let context = context("World"),first = UUID(),resumed = UUID()
        for (time,id) in [(10.0,first),(10.01,first),(140.0,resumed),(140.02,resumed),(140.10,resumed)] {
            var frame = RuntimeFrame(at: time,context: context)
            frame.presentationID = id
            metrics.record(frame)
            metrics.presented(at: time,context: context,presentationID: id)
        }
        let hitches = metrics.recentHitches(at: 140.1)
        XCTAssertEqual(hitches.count,1)
        XCTAssertEqual(try XCTUnwrap(hitches.first?.presentationGap),80,accuracy: 0.001)
        let profile = try XCTUnwrap(metrics.profiles(at: 140.1).first)
        XCTAssertEqual(try XCTUnwrap(profile.fps),20,accuracy: 0.001)
    }

    func testAFlightHitchSurvivesTheFiveSecondWindowWithoutMixingIsolateAndWorld() throws {
        var metrics = RuntimeMetrics()
        var world = context("World"),isolate = world
        world.scene = "World"; isolate.scene = "Isolate"; isolate.isolationReady = true
        var frame = RuntimeFrame(at: 10,context: isolate)
        frame[.terrain] = 1; frame[.queue] = 2; frame.gpu = 3
        metrics.record(frame); metrics.presented(at: 10,context: isolate)
        metrics.presented(at: 10.08,context: isolate)
        metrics.record(RuntimeFrame(at: 11,context: world)); metrics.presented(at: 11,context: world)
        let current = metrics.profiles(at: 11)
        XCTAssertEqual(current.first?.context.scene,"World")
        XCTAssertNil(current.first?.fps)
        XCTAssertEqual(try XCTUnwrap(current.first { $0.context == isolate }?.fps),12.5,accuracy: 0.001)
        XCTAssertTrue(metrics.profiles(at: 30).isEmpty)
        let hitch = try XCTUnwrap(metrics.recentHitches(at: 30).first)
        XCTAssertEqual(hitch.context,isolate)
        XCTAssertEqual(try XCTUnwrap(hitch.presentationGap),80,accuracy: 0.001)
        XCTAssertEqual(hitch.frame?[.terrain],1)
        XCTAssertNoThrow(try JSONEncoder().encode(metrics.recentHitches(at: 30)))
        XCTAssertTrue(metrics.recentHitches(at: 140).isEmpty)
    }

    func testRepeatedSlowFramesKeepOnlyTheWorstSecondAndStayBounded() throws {
        var metrics = RuntimeMetrics()
        for index in 0..<20_000 {
            var frame = RuntimeFrame(at: 10+Double(index)/120,context: context("World"))
            frame[.terrain] = index.isMultiple(of: 120) ? 40 : 20
            metrics.record(frame)
        }
        let hitches = metrics.recentHitches(at: 177)
        XCTAssertLessThanOrEqual(hitches.count,32)
        XCTAssertTrue(hitches.allSatisfy { $0.frame?[.terrain] == 40 })
    }
    private func context(_ name: String) -> FrameContext {
        FrameContext(lighting: name,savedLight: name == "World",weather: "Clear",clouds: false,width: 1920,height: 1080)
    }

    func testRecentRateDoesNotMixLightingModesOrGapsBetweenVisits() throws {
        var metrics = RuntimeMetrics()
        let editor = context("Editor"),world = context("World")
        for (offset,context,interval) in [(0.0,editor,0.01),(1.0,world,0.04),(2.0,editor,0.02)] {
            for index in 0..<20 {
                let time = 10+offset+Double(index)*interval
                var frame = RuntimeFrame(at: time,context: context)
                frame[.terrain] = context.lighting == "World" ? 8 : 2
                frame[.queue] = 100
                frame.gpu = context.lighting == "World" ? 30 : 10
                metrics.record(frame); metrics.presented(at: time,context: context)
            }
        }
        let profiles = metrics.profiles(at: 12.4)
        let latest = try XCTUnwrap(profiles.first)
        XCTAssertEqual(latest.context,editor)
        XCTAssertEqual(try XCTUnwrap(latest.fps),50,accuracy: 0.001)
        XCTAssertEqual(latest.cpuP95,2)
        XCTAssertEqual(latest.stages["queue"],100)
        let slow = try XCTUnwrap(profiles.first { $0.context == world })
        XCTAssertEqual(try XCTUnwrap(slow.fps),25,accuracy: 0.001)
        XCTAssertEqual(slow.gpuP95,30)
        XCTAssertTrue(metrics.profiles(at: 30).isEmpty)
    }

    func testSamplesStayBoundedAndOffscreenHasNoInventedFPS() throws {
        var metrics = RuntimeMetrics()
        for index in 0..<10_000 {
            var frame = RuntimeFrame(at: 1+Double(index)/240,context: context("World"))
            frame.gpu = 3
            metrics.record(frame)
        }
        XCTAssertEqual(metrics.count,RuntimeMetrics.capacity)
        let latest = try XCTUnwrap(metrics.profiles(at: 1+9999.0/240).first)
        XCTAssertEqual(latest.samples,1200)
        XCTAssertNil(latest.fps)
        XCTAssertNil(latest.frameP95)
        XCTAssertEqual(latest.gpuP95,3)
        metrics.missed(); metrics.missed(gpu: true)
        let counted = try XCTUnwrap(metrics.profiles(at: 1+9999.0/240).first)
        XCTAssertEqual(counted.missedRequests,2)
        XCTAssertEqual(counted.busyGPU,1)
    }

    func testInvalidTimingDoesNotPoisonTheReport() throws {
        var metrics = RuntimeMetrics()
        var frame = RuntimeFrame(at: 1,context: context("Editor"))
        frame[.clouds] = .infinity; frame[.terrain] = -10; frame.gpu = .nan
        metrics.record(frame)
        metrics.presented(at: .nan,context: frame.context)
        let profile = try XCTUnwrap(metrics.profiles(at: 1).first)
        XCTAssertEqual(profile.cpuP95,0)
        XCTAssertNil(profile.gpuP95)
        XCTAssertNoThrow(try JSONEncoder().encode(profile))
    }

    func testEncodingCPUIsSeparateFromElapsedFrameWorkAndQueueWait() throws {
        var metrics = RuntimeMetrics()
        var frame = RuntimeFrame(at: 10,context: context("World"))
        frame[.terrain] = 40; frame[.queue] = 100; frame.encodingCPU = 2
        metrics.record(frame)
        let report = try XCTUnwrap(metrics.profiles(at: 10).first)
        XCTAssertEqual(report.cpuP95,40)
        XCTAssertEqual(report.encodingCPUP95,2)
        XCTAssertEqual(report.stages["queue"],100)
    }

    func testLatePresentationCannotSwitchTheLiveContextBackwards() throws {
        var metrics = RuntimeMetrics()
        let first = context("Editor"),second = context("World")
        for (time,context) in [(10.0,first),(11.0,second),(11.02,second),(10.9,first),(11.04,second)] {
            metrics.record(RuntimeFrame(at: time,context: context)); metrics.presented(at: time,context: context)
        }
        let profile = try XCTUnwrap(metrics.profiles(at: 11.05).first)
        XCTAssertEqual(profile.context,second)
        XCTAssertEqual(try XCTUnwrap(profile.fps),50,accuracy: 0.01)
    }
}
