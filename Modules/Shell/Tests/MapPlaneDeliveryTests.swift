import Assets
import Combine
import Concurrency
import Document
import Maps
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Concurrency
@testable import Shell
@testable import WorldModel

@MainActor final class MapPlaneDeliveryTests: XCTestCase {
    func testMovingDepthPublishesCompletedFrameThenOnlyTheLatestPendingPlane() async throws {
        let fixture = try MapPlaneDeliveryFixture()
        defer { fixture.remove() }
        try await fixture.prepare()
        let began = expectation(description: "Decoding worker occupied")
        let blocked = fixture.blockDecoding(began)
        defer { fixture.release.signal() }
        await fulfillment(of: [began], timeout: 3)
        fixture.start(8)
        try await fixture.waitForQueuedRestore()
        for coordinate in 9...14 { fixture.start(coordinate) }
        fixture.release.signal()
        try await blocked.value
        await fixture.plane.waitUntilIdle()
        XCTAssertEqual(fixture.received.compactMap { $0.geometry?.plane }, [8, 14])
        XCTAssertTrue(fixture.received.allSatisfy(\.isComplete))
        XCTAssertEqual(fixture.received.first?.exactPosition(x: 0.5, z: 0.5)?.z, 8)
        XCTAssertEqual(fixture.plane.frame?.geometry?.plane, 14)
        await fixture.finish()
    }

    func testChangingModeRejectsTheCompletedFrameOfThePreviousMode() async throws {
        let fixture = try MapPlaneDeliveryFixture()
        defer { fixture.remove() }
        try await fixture.prepare()
        let began = expectation(description: "Decoding worker occupied")
        let blocked = fixture.blockDecoding(began)
        defer { fixture.release.signal() }
        await fulfillment(of: [began], timeout: 3)
        fixture.start(8)
        try await fixture.waitForQueuedRestore()
        fixture.start(9, mode: .slice)
        fixture.release.signal()
        try await blocked.value
        await fixture.plane.waitUntilIdle()
        XCTAssertEqual(fixture.received.compactMap { $0.geometry?.mode }, [.slice])
        XCTAssertEqual(fixture.plane.frame?.geometry?.plane, 9)
        await fixture.finish()
    }

    func testRetirementRejectsTheInFlightFrame() async throws {
        let fixture = try MapPlaneDeliveryFixture()
        defer { fixture.remove() }
        try await fixture.prepare()
        let began = expectation(description: "Decoding worker occupied")
        let blocked = fixture.blockDecoding(began)
        defer { fixture.release.signal() }
        await fulfillment(of: [began], timeout: 3)
        fixture.start(8)
        try await fixture.waitForQueuedRestore()
        let retired = fixture.plane.retire()
        fixture.release.signal()
        try await blocked.value
        await retired.value
        XCTAssertTrue(fixture.received.isEmpty)
        XCTAssertNil(fixture.plane.content)
        await fixture.finish()
    }

    func testLateInvalidationPreservesTheNewerPendingPlane() async throws {
        let fixture = try MapPlaneDeliveryFixture()
        defer { fixture.remove() }
        try await fixture.prepare()
        var frames: [MapFrame] = []
        let materials = MaterialLibrary(textures: [], layers: [:])
        let map = WorldMap(store: fixture.store, materials: materials, localPresentation: true) { frames.append($0) }
        let view = await fixture.document.snapshot()
        let began = expectation(description: "Decoding worker occupied")
        let blocked = fixture.blockDecoding(began)
        defer { fixture.release.signal() }
        await fulfillment(of: [began], timeout: 3)
        await map.update(geometry: fixture.geometry(8), view: view, revision: 1, includeMarkers: false)
        try await fixture.waitForQueuedRestore()
        await map.update(geometry: fixture.geometry(14), view: view, revision: 3, includeMarkers: false)
        await map.invalidate(revision: 2)
        fixture.release.signal()
        try await blocked.value
        await map.waitUntilIdle()
        XCTAssertEqual(frames.map(\.revision), [3])
        XCTAssertEqual(frames.last?.geometry?.plane, 14)
        XCTAssertTrue(frames.last?.isComplete == true)
        await map.finish()
        await fixture.finish()
    }
}

@MainActor private final class MapPlaneDeliveryFixture {
    let world: URL
    let decoding = WorkPool(name: "Map delivery test", count: 1)
    let release = DispatchSemaphore(value: 0)
    let plane = MapPlaneSession(.north)
    let store: WorldStore
    let document: WorldDocument
    let overview: MapOverview
    var received: [MapFrame] = []
    private var observation: AnyCancellable?

    init() throws {
        world = try makeTestWorld()
        let store = WorldStore(world: world, byteLimit: 0, mapIO: decoding)
        self.store = store
        let materials = MaterialLibrary(textures: [], layers: [:])
        overview = MapOverview(store: store, materials: materials)
        document = WorldDocument(world: world) { try await store.documentSource($0) }
        plane.connect(store: store, materials: materials, height: .overworld, document: document)
        observation = plane.$content.compactMap { $0?.frame }.sink { [weak self] in self?.received.append($0) }
    }

    func prepare() async throws {
        await store.configureCartography(materials: MaterialLibrary(textures: [], layers: [:]), history: overview, view: DocumentView())
        _ = try await store.read(ColumnAddress(x: 0, z: 0))
        await overview.waitUntilIdle()
    }

    func blockDecoding(_ began: XCTestExpectation) -> Task<Void, Error> {
        let decoding = decoding
        let release = release
        return Task {
            try await decoding.run {
                began.fulfill()
                release.wait()
            }
        }
    }

    func geometry(_ coordinate: Int, mode: MapMode = .projection) -> MapGeometry {
        MapGeometry(
            bounds: BlockSelection(.zero, .init(x: 15, y: 15, z: 15)),
            projection: .north, mode: mode, plane: coordinate, startsAtPlane: mode == .projection)
    }

    func start(_ coordinate: Int, mode: MapMode = .projection) { plane.update(geometry(coordinate, mode: mode), force: true) }

    func waitForQueuedRestore() async throws {
        let deadline = Date(timeIntervalSinceNow: 3)
        while decoding.outstanding < 2, Date() < deadline { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(decoding.outstanding, 2, "The first plane must be captured before moving the camera")
    }

    func finish() async {
        observation?.cancel()
        await plane.retire().value
        await overview.stop()
    }

    func remove() { try? FileManager.default.removeItem(at: world) }
}
