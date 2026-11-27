import Assets
import Formats
import Foundation
import Meshing
import TestSupport
import WorldModel
import XCTest

final class WaterloggedSectionTests: XCTestCase {
    func testSpecialBlockWaterIsIndependentOfUnusedAndDistantPaletteStates() throws {
        let materials = try TestResources.java1211Materials()
        for name in ["chest", "trapped_chest", "ender_chest", "oak_sign", "oak_hanging_sign", "decorated_pot"] {
            let wet = try state(name, wet: true)
            let dry = try state(name, wet: false)
            XCTAssertTrue(RenderBlock(state: wet, materials: materials).isAir, name)
            XCTAssertEqual(FluidKind.of(wet), 1, name)
            for point in [BlockPosition(x: 2, y: 2, z: 2), .init(x: -1, y: -1, z: -1)] {
                let dryColumn = column(dry, at: point, variant: 0)
                let dryPacket = TerrainMesher.build(dryColumn, neighbors: [:], materials: materials, merge: false)
                XCTAssertTrue(dryPacket.translucent.isEmpty)
                let dryObjects = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: dryPacket, column: dryColumn).objects
                XCTAssertFalse(dryObjects.isEmpty, name)
                var expected: [[UInt32]]?
                for variant in [1, 0, 2] {
                    let source = column(wet, at: point, variant: variant)
                    let packet = TerrainMesher.build(source, neighbors: [:], materials: materials, merge: false)
                    let context = "\(name) point=\(point) variant=\(variant)"
                    XCTAssertEqual(packet.translucent.count, 6, context)
                    if let expected { XCTAssertEqual(words(packet.translucent), expected, context) } else { expected = words(packet.translucent) }
                    let objects = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: packet, column: source).objects
                    XCTAssertEqual(objects.map(\.geometry), dryObjects.map(\.geometry), context)
                    XCTAssertEqual(objects.map(\.material), dryObjects.map(\.material), context)
                    let merged = TerrainMesher.build(source, neighbors: [:], materials: materials)
                    XCTAssertEqual(words(merged.translucent), words(packet.translucent), context)
                }
            }
        }
    }

    func testLocalModelAndExactPreviewKeepWaterAfterPaletteCompaction() throws {
        let materials = try TestResources.java1211Materials()
        let wet = try state("chest", wet: true)
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let air = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
        var expected: Data?
        for palette in [[BlockState.air, wet, stone], [wet]] {
            let value = BlockClipboard(
                dataVersion: 3955, size: SIMD3(repeating: 1), palette: palette, indices: [UInt32(try XCTUnwrap(palette.firstIndex(of: wet)))], objects: [])
            let model = try SelectionModel.build(value, materials: materials)
            XCTAssertEqual(model.translucent.count, 36)
            XCTAssertEqual(model.opaque.count, 18 * 6)
            XCTAssertEqual(model.faces, 24)
            let preview = try PreviewGeometry.build(before: air, after: value, origin: .zero, materials: materials)
            XCTAssertEqual(preview.changedCells, 1)
            XCTAssertEqual(preview.vertices.count, 24 * 6)
            let bytes = preview.vertices.withUnsafeBytes { Data($0) }
            if let expected { XCTAssertEqual(bytes, expected) } else { expected = bytes }
        }
    }

    func testUnusedWaterloggedStateCannotCreateWaterInAnEmptySection() throws {
        let materials = try TestResources.java1211Materials()
        let wet = try state("chest", wet: true)
        let source = ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [.air, wet], indices: [UInt16](repeating: 0, count: 4096))], sourceBytes: 0, fingerprint: 0)
        let packet = TerrainMesher.build(source, neighbors: [:], materials: materials)
        XCTAssertTrue(packet.opaque.isEmpty)
        XCTAssertTrue(packet.translucent.isEmpty)
        let attached = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: packet, column: source)
        XCTAssertTrue(attached.objects.isEmpty)
    }

    private func state(_ name: String, wet: Bool) throws -> BlockState {
        let base = try BlockCatalog.resolve("minecraft:" + name)
        var properties = base.properties
        properties["waterlogged"] = wet ? "true" : "false"
        return BlockState(name: base.name, properties: properties)
    }

    private func column(_ state: BlockState, at point: BlockPosition, variant: Int) -> ChunkColumn {
        var palette = [BlockState.air, state]
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[point.index] = 1
        if variant > 0 { palette.append(.init(name: "minecraft:stone", properties: [:])) }
        if variant == 2 { indices[point.index == 4095 ? 0 : 4095] = 2 }
        return ChunkColumn(
            address: point.column, dataVersion: 3955, sections: [point.section: SectionPage(y: point.section, palette: palette, indices: indices)],
            sourceBytes: 0,
            fingerprint: 0)
    }

    private func words(_ quads: [TerrainQuad]) -> [[UInt32]] {
        quads.map { [$0.position, $0.surface, $0.tint, $0.shape, $0.light] }.sorted { $0.lexicographicallyPrecedes($1) }
    }
}
