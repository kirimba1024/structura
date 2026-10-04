import XCTest
@testable import Structura

@MainActor final class MapScrollTests: XCTestCase {
    func testWheelZoomPreservesThePointerInEveryProjection() throws {
        let motion = try XCTUnwrap(MapInteraction.scroll(SIMD2(0,3),precise: false,zoom: false))
        for projection in MapProjection.allCases {
            let maps = MapSession()
            maps.shown = true; maps.radius = 8; maps.pinnedCenter = SIMD3(123,70,-456)
            let anchor = SIMD2<Double>(0.17,0.81),before = maps.region(projection)
            maps.scroll(motion,size: CGSize(width: 512,height: 512),projection: projection,anchor: anchor)
            let after = maps.region(projection)
            XCTAssertLessThan(after.span,before.span)
            for axis in 0..<3 { XCTAssertEqual(after.position(anchor)[axis],before.position(anchor)[axis],accuracy: 1e-9) }
        }
    }

    func testTrackpadPanUsesBothAxesAndPreservesThePerpendicularCoordinate() throws {
        let motion = try XCTUnwrap(MapInteraction.scroll(SIMD2(25,-50),precise: true,zoom: false))
        for projection in MapProjection.allCases {
            let maps = MapSession()
            maps.shown = true; maps.radius = 8; maps.pinnedCenter = SIMD3(100,70,200)
            let before = maps.region(projection)
            maps.scroll(motion,size: CGSize(width: 250,height: 250),projection: projection,anchor: SIMD2(repeating: 0.5))
            let after = maps.region(projection)
            XCTAssertEqual(after.center,before.panned(SIMD2(0.1,0.2)))
            XCTAssertEqual(after.center[projection.depthAxis],before.center[projection.depthAxis])
            XCTAssertEqual(after.span,before.span)
        }
        guard case .zoom = MapInteraction.scroll(SIMD2(0,50),precise: true,zoom: true) else { return XCTFail("Command-scroll must zoom") }
    }

    func testInvalidScrollAndScrollOutsideTheMapDoNotChangeIt() {
        XCTAssertNil(MapInteraction.scroll(.zero,precise: true,zoom: false))
        XCTAssertNil(MapInteraction.scroll(SIMD2(.nan,1),precise: false,zoom: true))
        XCTAssertNil(MapInteraction.scroll(SIMD2(1,.infinity),precise: true,zoom: false))
        let maps = MapSession(),size = CGSize(width: 500,height: 500)
        let radius = maps.radius
        maps.scroll(.zoom(2),size: size,projection: .top,anchor: SIMD2(repeating: 0.5))
        XCTAssertEqual(maps.radius,radius)
        maps.shown = true
        for scale in [0,-1,Double.nan,.infinity] {
            maps.scroll(.zoom(scale),size: size,projection: .top,anchor: SIMD2(repeating: 0.5))
        }
        maps.scroll(.zoom(2),size: .zero,projection: .top,anchor: SIMD2(repeating: 0.5))
        maps.scroll(.zoom(2),size: size,projection: .top,anchor: SIMD2(-1,0.5))
        XCTAssertEqual(maps.radius,radius)
        XCTAssertNil(maps.pinnedCenter)
    }

    func testScrollBurstUsesThePreparedRegionAndRetirementClearsIt() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        try await document.restore()
        let maps = MapSession()
        await maps.connect(store: store,materials: MaterialLibrary(textures: [],layers: [:]),height: .overworld,world: world,cache: nil,document: document,bounds: nil)
        maps.shown = true
        maps.update(position: SIMD3(1,2,1),sideVisible: false,force: true)
        await maps.waitUntilIdle()
        let revision = try XCTUnwrap(maps.frame).revision
        for _ in 0..<200 { maps.scroll(.pan(SIMD2(1,0)),size: CGSize(width: 500,height: 500),projection: .top,anchor: SIMD2(repeating: 0.5)) }
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.frame?.revision,revision)
        maps.scroll(.zoom(2),size: CGSize(width: 500,height: 500),projection: .top,anchor: SIMD2(repeating: 0.5))
        await maps.retire().value
        await maps.waitUntilIdle()
        XCTAssertNil(maps.frame)
        XCTAssertTrue(maps.frames.isEmpty)
    }
}
