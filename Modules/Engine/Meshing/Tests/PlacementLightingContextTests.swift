import Assets
import Meshing
import RenderStyle
import TestSupport
import Voxel
import WorldModel
import XCTest

final class PlacementLightingContextTests: XCTestCase {
    func testPhysicalPlacementBodyKeepsSamplesAndAllItsFacesWithoutMovingNeighborRepairs() throws {
        let materials = try TestResources.java1211Materials()
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [stone], indices: [0], objects: [])
        for point in [BlockPosition(x: 8, y: 8, z: 8), .init(x: 15, y: 15, z: 15), .init(x: -1, y: -1, z: -1)] {
            for level: UInt8? in [0, 0x30, 0x09, 0xf0, nil] {
                var columns = MeshColumnsFixture.columns([point: stone, point + SIMD3(1, 0, 0): stone], around: point) { _ in level ?? 0 }
                if level == nil { for address in Array(columns.keys) { columns[address]?.light = nil } }
                let lights = columns.mapValues(\.light)
                let geometry = try PreviewGeometry.placement(value, at: point, materials: materials, context: columns)
                XCTAssertEqual(geometry.origin, point)
                XCTAssertEqual(geometry.replacedBlocks, [point])
                XCTAssertEqual(geometry.vertices.count, 36)
                for vertex in geometry.vertices {
                    let flags = UInt32(vertex.position.w)
                    XCTAssertEqual(RenderPreviewHasLight(flags), level == nil ? 0 : 1)
                    XCTAssertEqual(RenderPreviewLightSample(UInt32(vertex.texture.w)), UInt32(level ?? 0))
                    XCTAssertEqual(RenderPreviewMode(UInt32(vertex.texture.w)), 0)
                    for axis in 0..<3 { XCTAssertTrue((0...1).contains(vertex.position[axis])) }
                }
                for address in columns.keys { XCTAssertEqual(columns[address]?.light, lights[address] ?? nil) }
            }
        }
    }
}
