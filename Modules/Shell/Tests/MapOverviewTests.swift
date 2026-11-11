import Assets
import Concurrency
import Document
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

final class MapOverviewTests: XCTestCase {
    func testSurfacePreservesAOneBlockRiverAndAveragesEveryContributingBlock() throws {
        let address = ColumnAddress(x: -1, z: -1)
        let land = BlockState(name: "minecraft:stone", properties: [:])
        let water = BlockState(name: "minecraft:water", properties: [:])
        var indices = [UInt16](repeating: 0, count: 4096)
        for z in 0..<16 { for x in 0..<16 { indices[x + z * 16] = x == z ? 2 : 1 } }
        let column = ChunkColumn(
            address: address, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: [BlockState.air, land, water], indices: indices)], sourceBytes: 0,
            fingerprint: 0)
        let textures = [
            TexturePixels(name: "stone", rgba: (0..<256).flatMap { _ in [UInt8(20), 180, 40, 255] }),
            TexturePixels(name: "water", rgba: (0..<256).flatMap { _ in [UInt8(20), 40, 220, 255] }),
        ]
        let materials = MaterialLibrary(textures: textures, layers: ["stone": 0, "water": 1])
        var colors: [BlockState: UInt32] = [:]
        let summary = try MapOverviewColumn.build(column, materials: materials, colors: &colors, includeVolume: false)
        let surface = try XCTUnwrap(summary.surface)
        XCTAssertEqual(surface.count, 256)
        XCTAssertNotEqual(surface[0], surface[1])
        for z in 0..<16 { XCTAssertEqual(surface[z + z * 16], surface[0]) }
        let bounds = BlockSelection(BlockPosition(x: -16, y: 0, z: -16), BlockPosition(x: -1, y: 15, z: -1))
        for step in [1, 2, 3, 4, 8] {
            let geometry = MapGeometry(bounds: bounds, projection: .top, mode: .surface, plane: 0, step: step)
            let frame = try MapHistoryRaster.build([summary], geometry: geometry, materials: materials, check: {}, nativeTextures: true)
            XCTAssertTrue(frame.known!.allSatisfy { $0 == 255 })
            for y in 0..<geometry.height {
                for x in 0..<geometry.width {
                    var sum = SIMD3<UInt32>.zero
                    var count: UInt32 = 0
                    for z in y * step..<min(16, (y + 1) * step) {
                        for bx in x * step..<min(16, (x + 1) * step) {
                            let value = surface[bx + z * 16]
                            sum &+= SIMD3(value & 255, value >> 8 & 255, value >> 16 & 255)
                            count += 1
                        }
                    }
                    let pixel = (x + y * geometry.width) * 4
                    XCTAssertEqual(frame.pixels[pixel], UInt8(sum.x / count))
                    XCTAssertEqual(frame.pixels[pixel + 1], UInt8(sum.y / count))
                    XCTAssertEqual(frame.pixels[pixel + 2], UInt8(sum.z / count))
                    XCTAssertEqual(frame.depths?[x + y * geometry.width], 15)
                }
            }
        }
    }

    func testZoomedMapRefinesPastTheOld192PixelLimitWithoutRereadingTiles() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let frames = OverviewFrames()
        let materials = MaterialLibrary(textures: [], layers: [:])
        let overview = MapOverview(store: store, materials: materials)
        let map = WorldMap(store: store, materials: materials, localPresentation: true) { frame in frames.frames = [frame] }
        await store.configureCartography(materials: materials, history: overview, view: DocumentView())
        _ = try await store.read(ColumnAddress(x: 0, z: 0))
        await map.useOverview(overview)
        await map.update(center: ColumnAddress(x: 0, z: 0), radius: 31.5, slice: nil, view: DocumentView(), revision: 1, detailed: true)
        await map.waitUntilIdle()
        let published = await frames.frames
        let frame = try XCTUnwrap(published.first)
        XCTAssertEqual(frame.width, 1024)
        XCTAssertEqual(frame.geometry?.step, 1)
        let reads = await store.statistics().reads
        await map.update(center: ColumnAddress(x: 0, z: 0), radius: 32, slice: nil, view: DocumentView(), revision: 2, detailed: true)
        await map.waitUntilIdle()
        let after = await store.statistics().reads
        XCTAssertEqual(after, reads)
        await map.finish()
        await overview.stop()
    }

    func testEveryProjectionKeepsTheZoomAnchorAndPanInWorldCoordinates() {
        for projection in OrthographicProjection.allCases {
            let region = MapViewRegion(center: SIMD3(-320, 70, 546), span: 272, projection: projection)
            let anchor = SIMD2(0.2, 0.8)
            let target = region.position(anchor)
            let zoomed = region.zoomed(by: 0.125, at: anchor)
            XCTAssertEqual(zoomed.span, 2176)
            for axis in 0..<3 { XCTAssertEqual(zoomed.position(anchor)[axis], target[axis], accuracy: 0.00001) }
            let shifted = MapViewRegion(center: zoomed.panned(SIMD2(0.25, -0.1)), span: zoomed.span, projection: projection)
            let unit = shifted.coordinates(zoomed.center)
            XCTAssertEqual(unit.x, 0.75, accuracy: 0.00001)
            XCTAssertEqual(unit.y, 0.4, accuracy: 0.00001)
            if projection.depthAxis != 1 { XCTAssertEqual(shifted.span, 2176, "World height must not clamp the side-view scale") }
        }
    }

    func testCancelledProjectionReleasesTheComputeQueue() async throws {
        let pool = WorkPool(name: "Map cancellation test", count: 1)
        let started = expectation(description: "Projection started")
        let task = Task {
            try await pool.runCancellable { check in
                started.fulfill()
                while true { try check() }
            }
        }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        do {
            try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {} catch { XCTFail(error.localizedDescription) }
        let ready = expectation(description: "New projection runs")
        Task { _ = try? await pool.run { ready.fulfill() } }
        await fulfillment(of: [ready], timeout: 2)
    }

}

@MainActor private final class OverviewFrames {
    var frames: [MapFrame] = []
}
