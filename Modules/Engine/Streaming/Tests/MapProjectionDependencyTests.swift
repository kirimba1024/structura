import Document
import Formats
import MapsCore
import Meshing
import Streaming
import WorldModel
import XCTest

final class MapProjectionDependencyTests: XCTestCase {
    func testSideProjectionDependsOnTheFluidCellAboveTheViewport() async throws {
        for direction in [OrthographicProjection.north, .south, .east, .west] {
            for (mode, startsAtPlane) in [(MapMode.projection, false), (.projection, true), (.slice, false)] {
                let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)
                let document = WorldDocument(world: URL(fileURLWithPath: "/map-source-dependencies/" + UUID().uuidString)) { address in
                    address == column.address ? DocumentSource(column: column, digest: Data([1])) : nil
                }
                let geometry = MapGeometry(
                    bounds: BlockSelection(.zero, .init(x: 15, y: 15, z: 15)), projection: direction, mode: mode, plane: 0, startsAtPlane: startsAtPlane)
                let before = await document.snapshot()
                let first = MapProjectionRequest(geometry: geometry, view: before, ticket: 1, includeMarkers: false)
                let above = BlockPosition(x: 0, y: 16, z: 0)
                _ = try await document.fill(BlockSelection(above, above), with: BlockCatalog.resolve("water"), id: UUID())
                let after = await document.snapshot()
                let second = MapProjectionRequest(geometry: geometry, view: after, ticket: 2, includeMarkers: false)
                XCTAssertEqual(before.dependencies(in: geometry.bounds), after.dependencies(in: geometry.bounds))
                XCTAssertNotEqual(first.dependencies, second.dependencies)
                XCTAssertEqual(first.dependencies, before.dependencies(in: geometry.rasterDependencies))
            }
        }
    }

    func testClippedViewsIgnoreOtherDepthsButInvalidateTheirReadCells() throws {
        let bounds = BlockSelection(.init(x: -32, y: -32, z: -32), .init(x: 31, y: 31, z: 31))
        for direction in OrthographicProjection.allCases {
            for mode in [MapMode.slice, .projection] {
                for step in [1, 3] {
                    let geometry = MapGeometry(bounds: bounds, projection: direction, mode: mode, plane: 0, step: step, startsAtPlane: mode == .projection)
                    let before = DocumentView()
                    let first = MapProjectionRequest(geometry: geometry, view: before, ticket: 1, includeMarkers: true)
                    var point = SIMD3<Int>.zero
                    point[direction.depthAxis] = mode == .slice || direction.reverseDepth ? 16 : -16
                    let outside = try changedView(at: BlockPosition(x: point.x, y: point.y, z: point.z), from: before)
                    let second = MapProjectionRequest(geometry: geometry, view: outside, ticket: 2, includeMarkers: true)
                    XCTAssertNotEqual(before.dependencies(in: bounds), outside.dependencies(in: bounds))
                    XCTAssertEqual(first.dependencies, second.dependencies)
                    let inside = try changedView(at: .zero, from: outside)
                    let third = MapProjectionRequest(geometry: geometry, view: inside, ticket: 3, includeMarkers: true)
                    XCTAssertNotEqual(second.dependencies, third.dependencies)
                }
            }
        }
    }

    func testFullProjectionKeepsDependenciesOnBothDepthHalves() throws {
        let bounds = BlockSelection(.init(x: -32, y: -32, z: -32), .init(x: 31, y: 31, z: 31))
        for direction in OrthographicProjection.allCases {
            let geometry = MapGeometry(bounds: bounds, projection: direction, mode: .projection, plane: 0)
            let before = DocumentView()
            let first = MapProjectionRequest(geometry: geometry, view: before, ticket: 1, includeMarkers: false)
            for depth in [-16, 16] {
                var point = SIMD3<Int>.zero
                point[direction.depthAxis] = depth
                let after = try changedView(at: BlockPosition(x: point.x, y: point.y, z: point.z), from: before)
                let second = MapProjectionRequest(geometry: geometry, view: after, ticket: 2, includeMarkers: false)
                XCTAssertNotEqual(first.dependencies, second.dependencies)
            }
        }
    }

    private func changedView(at point: BlockPosition, from before: DocumentView) throws -> DocumentView {
        var after = before
        let page = SectionPage(y: point.section, palette: [.init(name: "minecraft:stone", properties: [:])], indices: [UInt16](repeating: 0, count: 4096))
        try after.apply(
            [PageChange(address: PageAddress(column: point.column, y: point.section), before: nil, after: PagePatch(page: page, removedObjects: []))],
            forward: true)
        return after
    }
}
