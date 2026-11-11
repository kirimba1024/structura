import Assets
import Document
import MapsCore
import Meshing
import Streaming
import WorldModel
import XCTest

@MainActor final class MapNoticeTests: XCTestCase {
    private func tile(_ color: UInt32) -> MapOverviewColumn {
        MapOverviewColumn(
            address: .init(x: 0, z: 0), sections: [:], surface: [UInt32](repeating: color, count: 256), heights: [Int32](repeating: 0, count: 256))
    }
    private var geometry: MapGeometry {
        MapGeometry(bounds: BlockSelection(.zero, .init(x: 15, y: 15, z: 15)), projection: .top, mode: .surface, plane: 0)
    }

    func testReadySurfaceCanBeProjectedBeforeTheCoalescedNoticeAndABurstUsesOneNotice() async throws {
        let began = expectation(description: "History notice waiting")
        let gate = MapNoticeGate(began: began)
        let notices = MapNoticeCounter()
        let store = WorldStore(world: URL(fileURLWithPath: "/in-memory/map-notice"))
        let overview = MapOverview(store: store, materials: MaterialLibrary(textures: [], layers: [:]), waitForNotice: { await gate.wait() }) {
            notices.value += 1
        }
        await overview.record(tile(0xff00_0001))
        await fulfillment(of: [began], timeout: 3)
        for color in 2...64 { await overview.record(tile(0xff00_0000 + UInt32(color))) }
        let metrics = await overview.statistics()
        XCTAssertEqual(metrics.columns, 1)
        XCTAssertEqual(metrics.revision, 64)
        XCTAssertEqual(notices.value, 0)
        let result = await overview.project(geometry, view: DocumentView(), revision: 1)
        let frame = try XCTUnwrap(result)
        XCTAssertTrue(frame.isComplete)
        XCTAssertTrue(frame.known!.allSatisfy { $0 == 255 })
        XCTAssertTrue(frame.depths!.allSatisfy { $0 == 15 })
        XCTAssertEqual(Array(frame.pixels.prefix(4)), [64, 0, 0, 255])
        let calls = await gate.calls
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(notices.value, 0)
        await gate.release()
        await overview.waitForHistoryNotice()
        XCTAssertEqual(notices.value, 1)
        await overview.stop()
    }

    func testStopCancelsTheWaitingNoticeAndPreventsLaterTilesFromPublishing() async throws {
        let began = expectation(description: "History notice waiting before stop")
        let gate = MapNoticeGate(began: began)
        let notices = MapNoticeCounter()
        let store = WorldStore(world: URL(fileURLWithPath: "/in-memory/map-notice-stop"))
        let overview = MapOverview(store: store, materials: MaterialLibrary(textures: [], layers: [:]), waitForNotice: { await gate.wait() }) {
            notices.value += 1
        }
        await overview.record(tile(0xff00_0001))
        await fulfillment(of: [began], timeout: 3)
        await overview.stop()
        await overview.record(tile(0xff00_0002))
        await gate.release()
        await overview.waitForHistoryNotice()
        let frame = await overview.project(geometry, view: DocumentView(), revision: 1)
        let metrics = await overview.statistics()
        let calls = await gate.calls
        XCTAssertNil(frame)
        XCTAssertEqual(metrics.columns, 0)
        XCTAssertEqual(notices.value, 0)
        XCTAssertEqual(calls, 1)
    }
}

@MainActor private final class MapNoticeCounter { var value = 0 }

private actor MapNoticeGate {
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
