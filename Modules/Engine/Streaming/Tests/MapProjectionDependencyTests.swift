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
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)
            let document = WorldDocument(world: URL(fileURLWithPath: "/map-source-dependencies/" + UUID().uuidString)) { address in
                address == column.address ? DocumentSource(column: column, digest: Data([1])) : nil
            }
            let geometry = MapGeometry(bounds: BlockSelection(.zero, .init(x: 15, y: 15, z: 15)), projection: direction, mode: .projection, plane: 0)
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
