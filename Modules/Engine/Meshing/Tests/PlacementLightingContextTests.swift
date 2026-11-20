import Assets
import Formats
import Foundation
import Meshing
import RenderStyle
import TestSupport
import Voxel
import WorldModel
import XCTest

final class PlacementLightingContextTests: XCTestCase {
    func testStructureEntitiesUseDestinationLightAndRemovalUsesTheSourceLightAcrossSeams() throws {
        let materials = try TestResources.java1211Materials()
        for origin in [BlockPosition(x: 16, y: 0, z: 16), .init(x: -16, y: 0, z: -16)] {
            let fixture = try EntityLightFixture(owner: origin.column, y: 8.25, ownerLight: 0, neighborLight: 0xa7)
            let local = try EntityTree.translated([fixture.root], by: -origin.vector, dataVersion: 3955)
            let empty = BlockClipboard(
                dataVersion: 3955, size: SIMD3(18, 16, 16), palette: [.air],
                indices: [UInt32](repeating: BlockClipboard.omitted, count: 18 * 16 * 16), objects: [])
            var populated = empty
            populated.entities = local
            let world = try EntityTree.renderEntities([fixture.root])
            let bright = MeshColumnsFixture.columns([:], around: origin) { _ in 0xff }
            for missing in [false, true] {
                var columns = fixture.columns
                if missing { for address in Array(columns.keys) { columns[address]?.light = nil } }
                let lights = columns.mapValues(\.light)
                for removing in [false, true] {
                    let expected = try EntityPreview.group(before: world, after: removing ? [] : world, materials: materials, columns: columns)
                    let actual = try PreviewGeometry.build(
                        before: removing ? populated : empty, after: removing ? empty : populated, origin: origin, materials: materials,
                        context: removing ? bright : columns, sourceContext: columns, repairNeighbors: false)
                    XCTAssertFalse(actual.vertices.isEmpty)
                    XCTAssertEqual(actual.vertices.count, expected.vertices.count)
                    XCTAssertEqual(actual.changedCells, world.count)
                    XCTAssertEqual(actual.replacedEntities, expected.replacedEntities)
                    XCTAssertEqual(Set(actual.vertices.map { RenderPreviewHasLight(UInt32($0.position.w)) }), [missing ? 0 : 1])
                    XCTAssertEqual(Set(actual.vertices.map { RenderPreviewLightSample(UInt32($0.texture.w)) }), missing ? [0] : [0, 0xa7])
                    for (vertex, reference) in zip(actual.vertices, expected.vertices) {
                        XCTAssertEqual(RenderPreviewMode(UInt32(vertex.texture.w)), removing ? RenderPreviewRemoved : 0)
                        XCTAssertEqual(RenderPreviewLightSample(UInt32(vertex.texture.w)), RenderPreviewLightSample(UInt32(reference.texture.w)))
                        let point = SIMD3(vertex.position.x, vertex.position.y, vertex.position.z) + SIMD3<Float>(actual.origin.vector)
                        let referencePoint = SIMD3(reference.position.x, reference.position.y, reference.position.z) + SIMD3<Float>(expected.origin.vector)
                        for axis in 0..<3 { XCTAssertEqual(point[axis], referencePoint[axis], accuracy: 0.00001) }
                    }
                    for address in columns.keys { XCTAssertEqual(columns[address]?.light, lights[address] ?? nil) }
                }
            }
            XCTAssertEqual(populated.entities, local)
            XCTAssertEqual(fixture.entities.first?.data["Foreign"], .long(9_007_199_254_740_993))
            XCTAssertNotNil(world.last?.vehicle)
        }
    }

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
