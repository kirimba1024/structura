import Assets
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest

final class PlacementPreviewTests: XCTestCase {
    private let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
    private var value: BlockClipboard {
        BlockClipboard(
            dataVersion: 3955, size: SIMD3(3, 1, 2), palette: [.air, BlockState(name: "minecraft:stone", properties: [:])], indices: [1, 0, .max, 0, 1, 1],
            objects: [])
    }

    func testBodyAndSourceMaskUseIndependentCoordinateSpaces() throws {
        let sourceOrigin = BlockPosition(x: -29_999_983, y: -16, z: 29_999_981)
        let source = value.selection(at: sourceOrigin)
        let sourceCells: Set<BlockPosition> = [sourceOrigin, sourceOrigin + SIMD3(1, 0, 1)]
        let body = try PlacementPreview.build(value, includeAir: true, creatures: true, source: source, sourceCells: sourceCells, materials: materials)
        XCTAssertEqual(body.geometry.origin, .zero)
        XCTAssertEqual(body.size, value.size)
        XCTAssertEqual(body.geometry.sourceMask?.origin, sourceOrigin)
        XCTAssertEqual(Set(body.geometry.sourceMask?.blocks ?? []), sourceCells)
        let mask = PreviewCellMask(body.geometry.replacedBlocks, origin: .zero, source: body.geometry.sourceMask)
        XCTAssertTrue(mask.contains(.zero))
        XCTAssertTrue(mask.contains(.init(x: 1, y: 0, z: 0)))
        XCTAssertFalse(mask.contains(.init(x: 2, y: 0, z: 0)))
        XCTAssertTrue(mask.containsSource(sourceOrigin))
        XCTAssertFalse(mask.containsSource(sourceOrigin + SIMD3(1, 0, 0)))
        XCTAssertFalse(mask.contains(sourceOrigin))
        XCTAssertFalse(mask.containsSource(.zero))
        XCTAssertTrue(mask.slots.contains { $0.w == 1 })
        XCTAssertTrue(mask.slots.contains { $0.w == 2 })
    }

    func testIgnoringAirAndCreaturesPreservesTheCapturedData() throws {
        let entity: NBT = .compound([
            "id": .string("minecraft:pig"), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]), "Typed": .long(9_007_199_254_740_993),
        ])
        var captured = value
        captured.entities = [entity]
        let body = try PlacementPreview.build(captured, includeAir: false, creatures: false, source: captured.selection(at: .zero), materials: materials)
        XCTAssertEqual(Set(body.geometry.replacedBlocks), [.zero, .init(x: 1, y: 0, z: 1), .init(x: 2, y: 0, z: 1)])
        XCTAssertTrue(body.geometry.replacedEntities.isEmpty)
        XCTAssertEqual(captured.entities?.first?["Typed"], .long(9_007_199_254_740_993))
        XCTAssertEqual(captured.indices, value.indices)
    }

    func testInvalidSourceMaskAndOversizedBodyAreRejected() throws {
        XCTAssertThrowsError(
            try PlacementPreview.build(
                value, includeAir: true, creatures: false, source: value.selection(at: .zero),
                sourceCells: [.init(x: -1, y: 0, z: 0)], materials: materials))
        let large = BlockClipboard(
            dataVersion: 3955, size: SIMD3(1, 1, PreviewGeometry.faceLimit + 1), palette: [.air],
            indices: [UInt32](repeating: 0, count: PreviewGeometry.faceLimit + 1), objects: [])
        XCTAssertThrowsError(try PlacementPreview.build(large, includeAir: true, creatures: false, materials: materials))
    }
}
