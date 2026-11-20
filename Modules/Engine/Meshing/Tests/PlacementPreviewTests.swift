import Assets
import Formats
import Meshing
import RenderStyle
import TestSupport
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
        let mask = try PreviewCellMask(body.geometry.replacedBlocks, origin: .zero, source: body.geometry.sourceMask)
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

    func testSourceMaskUsesShapeThicknessAndTheirIntersectionWithCells() throws {
        let origin = BlockPosition(x: -17, y: 0, z: 14)
        let cube = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 5), palette: [.init(name: "minecraft:stone", properties: [:])],
            indices: [UInt32](repeating: 0, count: 125), objects: [])
        let bounds = cube.selection(at: origin)
        let roots = [
            try SNBT.decode(
                "{id:'minecraft:pig',UUID:[I;0,0,0,1],Pos:[2.5d,2d,2.5d],Passengers:[{id:'minecraft:marker',UUID:[I;0,0,0,3],Pos:[0.5d,0d,0.5d]}]}"),
            try SNBT.decode("{id:'minecraft:marker',UUID:[I;0,0,0,2],Pos:[0.5d,0d,0.5d]}"),
        ]
        let mask: Set<BlockPosition> = [origin, origin + SIMD3(2, 2, 2)]
        let cases: [(SelectionShape, Int, Set<BlockPosition>?, Int, Int)] = [
            (.ellipsoid, 1, nil, 81, 2), (.shell, 2, nil, 124, 1), (.floor, 2, nil, 50, 1), (.ellipsoid, 1, mask, 1, 2),
        ]
        for (shape, thickness, cells, count, entities) in cases {
            let body = try PlacementPreview.build(
                cube, includeAir: true, creatures: true, source: bounds, sourceCells: cells, sourceShape: shape, sourceThickness: thickness,
                sourceEntities: roots, materials: materials)
            let selected = Set(
                (0..<125).map { origin + SIMD3($0 % 5, $0 / 25, $0 / 5 % 5) }.filter {
                    shape.contains($0, in: bounds, thickness: thickness) && cells?.contains($0) != false
                })
            XCTAssertEqual(selected.count, count)
            XCTAssertEqual(Set(body.geometry.sourceMask?.blocks ?? []), selected)
            XCTAssertEqual(body.geometry.sourceMask?.origin, origin)
            XCTAssertEqual(body.geometry.replacedEntities.count, entities)
            let prepared = try PreviewCellMask(body.geometry.replacedBlocks, origin: .zero, source: body.geometry.sourceMask)
            for index in 0..<125 {
                let point = origin + SIMD3(index % 5, index / 25, index / 5 % 5)
                XCTAssertEqual(prepared.containsSource(point), selected.contains(point))
            }
        }
        XCTAssertThrowsError(
            try PlacementPreview.build(
                cube, includeAir: true, creatures: false, source: bounds, sourceCells: [origin + SIMD3(-1, 0, 0)], sourceShape: .ellipsoid,
                materials: materials))
    }

    func testMixedBodiesAtDifferentSizesStayFiniteAndLargeExtentsReportTheirBoundsLimit() throws {
        let library = try TestResources.java1211Materials()
        let palette = try ["air", "stone", "glass", "packed_ice", "water[level=0]", "birch_leaves", "oak_slab[type=bottom,waterlogged=false]"].map {
            try BlockCatalog.resolve("minecraft:" + $0)
        }
        for (size, sparse) in [(SIMD3(repeating: 1), false), (SIMD3(repeating: 16), false), (SIMD3(256, 1, 256), true), (SIMD3(1, 1, 2048), false)] {
            let count = size.x * size.y * size.z
            let indices = (0..<count).map { UInt32(sparse && $0 % 29 != 0 ? 0 : $0 % (palette.count - 1) + 1) }
            let value = BlockClipboard(dataVersion: 3955, size: size, palette: palette, indices: indices, objects: [])
            let result = try PlacementPreview.build(value, includeAir: false, creatures: false, materials: library)
            XCTAssertEqual(result.size, size)
            XCTAssertEqual(result.geometry.replacedBlocks.count, indices.filter { $0 != 0 }.count)
            XCTAssertFalse(result.geometry.vertices.isEmpty)
            XCTAssertEqual(result.geometry.vertices.count % Int(RenderPreviewVertexCount), 0)
            XCTAssertLessThanOrEqual(result.geometry.vertices.count, PreviewGeometry.vertexLimit)
            XCTAssertTrue(result.geometry.vertices.allSatisfy { $0.position.x.isFinite && $0.position.y.isFinite && $0.position.z.isFinite })
            if size.x > 1 { XCTAssertTrue(result.geometry.vertices.contains { UInt32($0.position.w) & RenderSurfaceBlend != 0 }) }
        }
        for width in [64, 128] {
            let count = width * width * width
            var indices = [UInt32](repeating: 0, count: count)
            indices[0] = 1
            let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: width), palette: palette, indices: indices, objects: [])
            XCTAssertThrowsError(try PlacementPreview.build(value, includeAir: false, creatures: false, materials: library)) {
                XCTAssertTrue($0.localizedDescription.lowercased().contains("bounds"))
            }
        }
    }
}
