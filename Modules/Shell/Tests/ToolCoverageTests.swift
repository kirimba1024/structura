import Assets
import Document
import Editing
import Formats
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class ToolCoverageTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone", properties: [:])

    func testBrushInterpolatesAndUndoReversesOneStroke() async throws {
        var stroke = BrushStroke(radius: 0, round: true)
        try stroke.append(BlockPosition(x: 1, y: 3, z: 1))
        try stroke.append(BlockPosition(x: 12, y: 3, z: 1))
        XCTAssertEqual(stroke.cells.count, 12)
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let bounds = try XCTUnwrap(stroke.bounds)
        let request = SelectionRequest(selection: bounds)
        let before = try await document.readSelection(request)
        let paintedState = BlockState(name: "minecraft:glass", properties: [:])
        _ = try await document.edit([RegionEdit(selection: bounds, state: paintedState, cells: stroke.cells)], label: "Paint stroke", id: UUID())
        let painted = try await document.readSelection(request)
        XCTAssertEqual(painted.value.state(BlockPosition(x: 5, y: 0, z: 0)), paintedState)
        _ = try await document.undo(id: UUID())
        let restored = try await document.readSelection(request)
        XCTAssertEqual(restored.value.palette, before.value.palette)
        XCTAssertEqual(restored.value.indices, before.value.indices)
        let status = await document.status()
        XCTAssertFalse(status.canUndo)
    }

    func testExtrudeUsesSparseProfileAndSurfaceSelection() throws {
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 1, 2), palette: [stone, BlockState.air], indices: [0, 1, BlockClipboard.omitted, 0], objects: [])
        let result = try value.extruded(axis: .y, distance: -3)
        XCTAssertEqual(result.size, SIMD3(2, 4, 2))
        XCTAssertEqual(result.state(BlockPosition(x: 0, y: 3, z: 0)), stone)
        XCTAssertNil(result.state(BlockPosition(x: 1, y: 3, z: 0)))
        XCTAssertThrowsError(try value.extruded(axis: .x, distance: 2))
        let origin = BlockPosition(x: -12, y: -4, z: -9)
        XCTAssertEqual(
            try result.surfaceCells(in: result.selection(at: origin)),
            [
                BlockPosition(x: -12, y: -1, z: -9), BlockPosition(x: -11, y: -1, z: -8),
            ])
    }

    func testSixMapProjectionsRoundTripAndExactSlice() throws {
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 3, 4), palette: [stone], indices: [UInt32](repeating: 0, count: 24), objects: [])
        let columns = try ClipboardColumns.build(value, at: BlockPosition(x: -2, y: 5, z: -4))
        let bounds = value.selection(at: BlockPosition(x: -2, y: 5, z: -4))
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: Array(repeating: [UInt8(180), 90, 60, 255], count: 256).flatMap { $0 })], layers: ["stone": 0])
        for projection in OrthographicProjection.allCases {
            let geometry = MapGeometry(bounds: bounds, projection: projection, mode: .surface, plane: 0)
            for p in [bounds.lower, bounds.upper, BlockPosition(x: -1, y: 6, z: -3)] {
                let pixel = geometry.coordinate(p)
                XCTAssertEqual(geometry.position(x: pixel.x, y: pixel.y, depth: pixel.z), p)
            }
            let map = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
            XCTAssertTrue(map.depths.allSatisfy { $0 == 0 })
        }
        let outside = MapGeometry(bounds: bounds, projection: .top, mode: .slice, plane: 4)
        XCTAssertTrue(try MapProjectionRaster.build(outside, columns: columns, materials: materials).depths.allSatisfy { $0 == -1 })
        let slice = MapGeometry(bounds: bounds, projection: .top, mode: .slice, plane: 6)
        XCTAssertTrue(try MapProjectionRaster.build(slice, columns: columns, materials: materials).depths.allSatisfy { $0 == 1 })
    }

    func testNBTPathPredicatesKeepTypesAndQuotedOperators() throws {
        let p = BlockPosition.zero
        let object = BlockEntity(position: p, data: try SNBT.decode("{Items:[{id:'minecraft:stone',Count:3b}],CustomName:'A|B&C'}"))
        XCTAssertTrue(try BlockExpression.predicate("nbt.Items[0].Count=3b & nbt.CustomName='A|B&C'").matches(stone, at: p, object: object))
        XCTAssertFalse(try BlockExpression.predicate("nbt.Items[0].Count=3").matches(stone, at: p, object: object))
        XCTAssertTrue(try BlockExpression.predicate("!nbt.Items[1]").matches(stone, at: p, object: object))
        XCTAssertThrowsError(try BlockExpression.predicate("stone |"))
    }

    func testPreviewCountsChangesMarksErasureAndRebuildsExposedNeighbors() async throws {
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [stone], indices: [0, 0], objects: [])
        let origin = BlockPosition(x: 0, y: 4, z: 0)
        let columns = try ClipboardColumns.build(value, at: origin)
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let noChange = try await PreviewGeometryFixture.build(
            [RegionEdit(selection: value.selection(at: origin), state: stone)], columns: columns, materials: materials)
        XCTAssertEqual(noChange.changedCells, 0)
        XCTAssertTrue(noChange.vertices.isEmpty)
        let erased = try await PreviewGeometryFixture.build(
            [RegionEdit(selection: BlockSelection(origin, origin), state: BlockState.air)], columns: columns, materials: materials)
        XCTAssertEqual(erased.changedCells, 1)
        XCTAssertFalse(erased.vertices.isEmpty)
        XCTAssertTrue(erased.vertices.contains { $0.texture.w == 1 })
        XCTAssertTrue(erased.vertices.contains { $0.texture.w == 2 })
        XCTAssertFalse(erased.vertices.contains { $0.texture.w == 0 })
    }

    func testMinecraftJavaLZ4FixtureAndCorruption() throws {
        let hex =
            "4c5a34426c6f636b2671000000b4040000b2490204ff17537472756374757261204d696e656372616674204c5a3420626c6f636b2066697874757265202600ffffffff3ff031000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f4c5a34426c6f636b16000000000000000000000000"
        let chars = Array(hex)
        let encoded = Data(stride(from: 0, to: chars.count, by: 2).map { UInt8(String(chars[$0..<$0 + 2]), radix: 16)! })
        var expected = Data(String(repeating: "Structura Minecraft LZ4 block fixture ", count: 30).utf8)
        expected.append(contentsOf: 0..<64)
        XCTAssertEqual(try AnvilReader.payload(ChunkSource(compression: 4, payload: encoded)), expected)
        XCTAssertEqual(LZ4Chunk.hash(expected), 0x43cc_fef3)
        XCTAssertEqual(LZ4Chunk.hash(Data()), 0x02cc_5d05)
        var corrupt = encoded
        corrupt[20] ^= 1
        XCTAssertThrowsError(try LZ4Chunk.decode(corrupt))
        XCTAssertThrowsError(try LZ4Chunk.decode(encoded.dropLast()))
        XCTAssertThrowsError(try LZ4Chunk.decode(encoded, limit: 1024))
    }
}
