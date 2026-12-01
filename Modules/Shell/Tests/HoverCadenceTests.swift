import Document
import Editing
import Inspection
import Meshing
import Observation
import Synchronization
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class HoverCadenceTests: XCTestCase {
    private func hoverKey(
        pointer: CGPoint = .zero, revision: UInt64 = 1, inputRevision: UInt64 = 1, option: Bool = false,
        target: HoverKey.Target = .inspect(.select)
    ) -> HoverKey {
        HoverKey(
            camera: CameraPresentation(FlightCamera()), pointer: pointer, revision: revision, target: target, option: option, inputRevision: inputRevision)
    }

    func testViewportMotionPreparesThirtyHoverRequestsAtThirtySixtyAndOneHundredTwentyFramesPerSecond() {
        let start = ContinuousClock.now
        for rate in [30, 60, 120] {
            var cadence = ViewportHoverCadence()
            var accepted: [HoverKey] = []
            for frame in 0..<rate {
                var key = hoverKey(pointer: CGPoint(x: CGFloat(frame), y: 0))
                var camera = FlightCamera()
                camera.yaw = Double(frame)
                key.camera = CameraPresentation(camera)
                let time = start.advanced(by: .nanoseconds(Int64(frame) * 1_000_000_000 / Int64(rate)))
                if cadence.update(key, at: time) == .ready { accepted.append(key) }
            }
            XCTAssertEqual(accepted.count, 30, "Display rate: \(rate)")
            XCTAssertEqual(accepted.first?.pointer, .zero)
            let latest = hoverKey(pointer: CGPoint(x: CGFloat(rate), y: 0))
            XCTAssertEqual(cadence.update(latest, at: start.advanced(by: .seconds(1))), .ready)
            XCTAssertEqual(cadence.update(latest, at: start.advanced(by: .seconds(2))), .unchanged)
        }
    }

    func testViewportHoverUsesTheLatestSettledPointerAndResetStartsImmediately() {
        let start = ContinuousClock.now
        var cadence = ViewportHoverCadence()
        XCTAssertEqual(cadence.update(hoverKey(), at: start), .ready)
        XCTAssertEqual(cadence.update(hoverKey(pointer: CGPoint(x: 1, y: 1)), at: start.advanced(by: .milliseconds(5))), .deferred)
        let latest = hoverKey(pointer: CGPoint(x: 2, y: 2))
        XCTAssertEqual(cadence.update(latest, at: start.advanced(by: .milliseconds(10))), .deferred)
        XCTAssertEqual(cadence.update(latest, at: start.advanced(by: .milliseconds(34))), .ready)
        XCTAssertEqual(cadence.update(latest, at: start.advanced(by: .milliseconds(68))), .unchanged)
        cadence.reset()
        XCTAssertEqual(cadence.update(latest, at: start.advanced(by: .milliseconds(69))), .ready)
    }

    func testViewportToolRevisionVisibilityAndSizeChangesDoNotWaitForMotionCooldown() {
        let start = ContinuousClock.now
        var hidden = hoverKey()
        hidden.showsCreatures = false
        var resized = hoverKey()
        resized.viewportBounds = CGRect(x: 0, y: 0, width: 100, height: 200)
        var clipped = hoverKey()
        clipped.clip = SIMD4(0, 1, 0, -16)
        let changes = [
            hoverKey(option: true), hoverKey(revision: 2), hoverKey(inputRevision: 2), hoverKey(target: .inspect(.terrain)), hidden, resized, clipped,
        ]
        for changed in changes {
            var cadence = ViewportHoverCadence()
            XCTAssertEqual(cadence.update(hoverKey(), at: start), .ready)
            XCTAssertEqual(cadence.update(changed, at: start.advanced(by: .milliseconds(1))), .ready)
        }
    }

    func testViewportStampAndFollowingPlacementKeepTheirFrameCadence() {
        let start = ContinuousClock.now
        for mode: HoverKey.Target in [.placement(UUID(), anchor: .zero), .stamp(UUID(), blocks: true, creatures: false)] {
            var cadence = ViewportHoverCadence()
            for frame in 0..<120 {
                let key = hoverKey(pointer: CGPoint(x: CGFloat(frame), y: 0), target: mode)
                let time = start.advanced(by: .nanoseconds(Int64(frame) * 1_000_000_000 / 120))
                XCTAssertEqual(cadence.update(key, at: time), .ready)
                XCTAssertEqual(cadence.update(key, at: time), .unchanged)
            }
        }
    }

    private nonisolated static func stoneColumn(_ address: ColumnAddress) -> DocumentSource {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        return DocumentSource(
            column: ChunkColumn(
                address: address, dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [stone], indices: [UInt16](repeating: 0, count: 4096))], sourceBytes: 0, fingerprint: 0),
            digest: Data([1]))
    }
    private func document() -> WorldDocument {
        WorldDocument(world: URL(fileURLWithPath: "/in-memory/hover-cadence")) { $0 == .init(x: 0, z: 0) ? Self.stoneColumn($0) : nil }
    }
    private func ray(_ x: Double) -> BlockRay { BlockRay(origin: SIMD3(x, 20, 1.5), direction: SIMD3(0, -1, 0)) }

    func testRepeatedMotionWithinOneBlockReadsOneColumnPerRayAndKeepsItsPublishedDetails() async throws {
        let reads = Mutex(0)
        let inspection = SceneInspection(waitForUpdate: {})
        inspection.connect(
            WorldDocument(world: URL(fileURLWithPath: "/in-memory/hover-reads")) { address in
                reads.withLock { $0 += 1 }
                return Self.stoneColumn(address)
            })
        inspection.update(ray(1.1), entities: false)
        await inspection.waitUntilIdle()
        XCTAssertEqual(inspection.block?.x, 1)
        XCTAssertEqual(reads.withLock { $0 }, 1)
        let changes = Mutex(0)
        withObservationTracking {
            _ = inspection.outline
            _ = inspection.facts
        } onChange: {
            changes.withLock { $0 += 1 }
        }
        inspection.update(ray(1.8), entities: false)
        await inspection.waitUntilIdle()
        XCTAssertEqual(reads.withLock { $0 }, 2)
        XCTAssertEqual(changes.withLock { $0 }, 0)
        inspection.update(ray(2.1), entities: false)
        await inspection.waitUntilIdle()
        XCTAssertEqual(inspection.block?.x, 2)
        XCTAssertEqual(changes.withLock { $0 }, 1)
        inspection.update(ray(2.4), entities: false, placing: true)
        await inspection.waitUntilIdle()
        XCTAssertEqual(inspection.block?.y, 16)
        XCTAssertEqual(reads.withLock { $0 }, 4)
    }

    func testDelayedStampHitCannotPublishAfterThePointerMovesToAnotherColumn() async throws {
        let firstRead = expectation(description: "Previous stamp ray is held")
        let secondRead = expectation(description: "Latest stamp ray is held")
        let first = HoverUpdateGate(began: firstRead)
        let second = HoverUpdateGate(began: secondRead)
        defer {
            Task {
                await first.release()
                await second.release()
            }
        }
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/stamp-rays")) { address in
            if address.x == 0 { await first.wait() } else { await second.wait() }
            return Self.stoneColumn(address)
        }
        let editing = EditingSession(document: document) { _ in }
        editing.retainClipboard(
            BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:dirt", properties: [:])], indices: [0], objects: []))
        editing.paste(stamping: true)
        editing.trackPlacement(ray(1.5))
        await fulfillment(of: [firstRead], timeout: 3)
        editing.trackPlacement(ray(17.5))
        await first.release()
        await fulfillment(of: [secondRead], timeout: 3)
        XCTAssertNil(editing.placement.hint)
        await second.release()
        await editing.placement.waitForTracking()
        XCTAssertEqual(editing.placement.hint?.extent.lower.x, 17)
        await editing.finish()
    }

    func testReadFailureIsVisibleAndReportedWhileAnEmptyTargetRemainsAMiss() async throws {
        let issues = IssueLog(directory: nil)
        let inspection = SceneInspection()
        inspection.issues = issues
        inspection.connect(
            WorldDocument(world: URL(fileURLWithPath: "/in-memory/failed-inspection")) { _ in
                throw WorldError.invalid("Unreadable inspection chunk")
            })
        inspection.update(ray(1.5), entities: false)
        await inspection.waitUntilIdle()
        XCTAssertNil(inspection.block)
        XCTAssertTrue(inspection.label.contains("Unreadable inspection chunk"))
        XCTAssertTrue(issues.issues.contains { $0.text.contains("Unreadable inspection chunk") })
        let count = issues.issues.count
        let source = DocumentSource(
            column: ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([2]))
        inspection.connect(WorldDocument(world: URL(fileURLWithPath: "/in-memory/empty-inspection")) { _ in source })
        inspection.update(ray(1.5), entities: false)
        await inspection.waitUntilIdle()
        XCTAssertTrue(inspection.label.isEmpty)
        XCTAssertEqual(issues.issues.count, count)
    }

    func testCancelledInspectionDoesNotReportAReadFailure() async throws {
        let issues = IssueLog(directory: nil)
        let inspection = SceneInspection()
        inspection.issues = issues
        inspection.connect(WorldDocument(world: URL(fileURLWithPath: "/in-memory/cancelled-inspection")) { _ in throw CancellationError() })
        inspection.update(ray(1.5), entities: false)
        await inspection.waitUntilIdle()
        XCTAssertTrue(inspection.label.isEmpty)
        XCTAssertTrue(issues.issues.isEmpty)
    }

    func testFirstResultAndExplicitClickDoNotWaitForTheNextHoverUpdate() async throws {
        let began = expectation(description: "Hover result installed before cooldown")
        let gate = HoverUpdateGate(began: began)
        let document = document()
        let inspection = SceneInspection(waitForUpdate: { await gate.wait() })
        inspection.connect(document)
        inspection.update(ray(1.5), entities: false)
        await fulfillment(of: [began], timeout: 3)
        XCTAssertEqual(inspection.block, BlockPosition(x: 1, y: 15, z: 1))
        XCTAssertTrue(inspection.label.contains("Stone"))
        inspection.update(ray(2.5), entities: false)
        inspection.update(ray(3.5), entities: false)
        let editing = EditingSession(document: document) { _ in }
        editing.pick(ray(3.5), extending: false)
        await editing.waitForSelection()
        XCTAssertEqual(editing.selection?.lower, BlockPosition(x: 3, y: 15, z: 1))
        XCTAssertEqual(inspection.block, BlockPosition(x: 1, y: 15, z: 1))
        await gate.release()
        await inspection.waitUntilIdle()
        XCTAssertEqual(inspection.block, BlockPosition(x: 3, y: 15, z: 1))
        let calls = await gate.calls
        XCTAssertEqual(calls, 2)
        inspection.clear()
        await editing.finish()
    }

    func testClearDuringTheHoverCooldownRejectsThePendingTarget() async throws {
        let began = expectation(description: "Hover waiting after first result")
        let gate = HoverUpdateGate(began: began)
        let inspection = SceneInspection(waitForUpdate: { await gate.wait() })
        inspection.connect(document())
        inspection.update(ray(1.5), entities: false)
        await fulfillment(of: [began], timeout: 3)
        inspection.update(ray(2.5), entities: false)
        inspection.clear()
        await gate.release()
        await inspection.waitUntilIdle()
        XCTAssertNil(inspection.block)
        XCTAssertNil(inspection.outline)
        XCTAssertTrue(inspection.label.isEmpty)
        let calls = await gate.calls
        XCTAssertEqual(calls, 1)
    }
}

private actor HoverUpdateGate {
    let began: XCTestExpectation
    private var released = false
    private var waiter: CheckedContinuation<Void, Never>?
    private(set) var calls = 0
    init(began: XCTestExpectation) { self.began = began }
    func wait() async {
        calls += 1
        if calls == 1 { began.fulfill() }
        if !released { await withCheckedContinuation { waiter = $0 } }
    }
    func release() {
        released = true
        waiter?.resume()
        waiter = nil
    }
}
