import Assets
import Document
import Editing
import Inspection
import MapsCore
import Meshing
import Metal
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class FollowthroughTests: XCTestCase {
    @MainActor func testQuitButtonTerminatesSynchronouslyWithoutSettlement() throws {
        let session = DocumentSession(options: try LaunchOptions([]))
        var terminated = false
        session.exit.terminate = { terminated = true }
        session.exit.request()
        XCTAssertEqual(session.sheet, .exit)
        XCTAssertFalse(session.exit.busy)
        let start = ContinuousClock.now
        session.exit.quit(save: false)
        XCTAssertTrue(terminated)
        XCTAssertTrue(session.closing)
        XCTAssertLessThan(start.duration(to: .now), .milliseconds(20))
    }

    func testNearestSearchIncludesDroppedItemContentsAndKeepsTheClosestBeyondTheLimit() throws {
        let far = BlockPosition.zero
        let near = BlockPosition(x: 15, y: 0, z: 15)
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[far.index] = 1
        indices[near.index] = 1
        let node: NBT = .compound([
            "id": .string("minecraft:item"), "Pos": .list(type: 6, [.double(14), .double(1), .double(15)]),
            "Item": .compound(["id": .string("minecraft:diamond"), "count": .int(2)]),
        ])
        let entities = try WorldEntity.read(.list(type: 10, [node]))
        let column = ChunkColumn(
            address: far.column, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [BlockState.air, BlockState(name: "minecraft:stone", properties: [:])], indices: indices)], sourceBytes: 0,
            fingerprint: 0, entities: entities)
        let result = try ObjectSearch.search([column], text: "stone", kind: .blocks, limit: 1, center: SIMD3(15, 0, 15))
        XCTAssertEqual(result.total, 2)
        XCTAssertEqual(result.matches.first?.block, near)
        let items = try ObjectSearch.search([column], text: "diamond", kind: .items, center: SIMD3(15, 0, 15))
        XCTAssertEqual(items.matches.count, 1)
        XCTAssertTrue(items.matches[0].name.contains("Diamond"))
    }

    func testGroundRemovalKeepsStoneBasementAndDoesNotMutateTheInput() throws {
        let size = SIMD3(13, 9, 13)
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let dirt = BlockState(name: "minecraft:dirt", properties: [:])
        let planks = BlockState(name: "minecraft:oak_planks", properties: [:])
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for y in 0..<9 {
            for z in 0..<13 {
                for x in 0..<13 {
                    let i = x + z * 13 + y * 169
                    if y <= 4 { indices[i] = 1 }
                    if (4...8).contains(x), (4...8).contains(z), (1...7).contains(y) {
                        let wall = x == 4 || x == 8 || z == 4 || z == 8 || y == 1 || y == 7
                        indices[i] = wall ? y >= 5 ? 3 : 2 : 0
                    }
                }
            }
        }
        let source = BlockClipboard(dataVersion: 3955, size: size, palette: [BlockState.air, dirt, stone, planks], indices: indices, objects: [])
        let result = try GroundSeparation.build(source, guide: nil)
        XCTAssertGreaterThan(result.removed, 400)
        XCTAssertEqual(result.value.state(BlockPosition(x: 4, y: 2, z: 6)), stone)
        XCTAssertEqual(result.value.state(BlockPosition(x: 6, y: 2, z: 6)), BlockState.air)
        XCTAssertNil(result.value.state(BlockPosition(x: 0, y: 2, z: 0)))
        XCTAssertEqual(source.state(BlockPosition(x: 0, y: 2, z: 0)), dirt)
        XCTAssertThrowsError(
            try GroundSeparation.build(BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [stone], indices: [0], objects: []), guide: nil))
    }

    @MainActor func testVirtualPreviewNeverReadsOrChangesTheWorld() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let document = WorldDocument(world: directory) { _ in
            XCTFail("Virtual preview must not read the world")
            return nil
        }
        let editing = EditingSession(document: document, preferences: WorkspacePreferences()) { _ in }
        editing.exportMaterials = MaterialLibrary(textures: [], layers: [:])
        editing.projections.mode = .model
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [0, 0], objects: [])
        editing.showVirtual(value, name: "House")
        await editing.projections.waitUntilIdle()
        XCTAssertNotNil(editing.projections.model)
        XCTAssertEqual(editing.selectionName, "House")
        let state = await document.status()
        XCTAssertFalse(state.isDirty)
        editing.projections.cancel()
    }

    func testVisitedSurfaceKeepsTextureAndOrientationThroughPersistence() throws {
        let texture = TexturePixels(
            name: "stone", rgba: (0..<256).flatMap { i in [UInt8(i & 15 < 8 ? 255 : 20), UInt8(i / 16 < 8 ? 255 : 20), UInt8(40), UInt8(255)] })
        let materials = MaterialLibrary(textures: [texture], layers: ["stone": 0])
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let dirt = BlockState(name: "minecraft:dirt", properties: [:])
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[0] = 1
        indices[15 * 16 + 3 * 256] = 2
        let address = ColumnAddress(x: -1, z: -1)
        let column = ChunkColumn(
            address: address, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: [BlockState.air, stone, dirt], indices: indices)], sourceBytes: 0,
            fingerprint: 0)
        var colors: [BlockState: UInt32] = [:]
        let tile = try MapOverviewColumn.build(column, materials: materials, colors: &colors, includeVolume: false)
        let restored = try PropertyListDecoder().decode(MapOverviewColumn.self, from: PropertyListEncoder().encode(tile))
        XCTAssertEqual(restored.samples?[0].states.first, stone)
        XCTAssertEqual(restored.samples?[240].states.first, dirt)
        let geometry = MapGeometry(
            bounds: BlockSelection(BlockPosition(x: -16, y: 0, z: -16), BlockPosition(x: -1, y: 15, z: -1)), projection: .top, mode: .surface, plane: 0)
        let frame = try MapHistoryRaster.build([restored], geometry: geometry, materials: materials, check: {})
        XCTAssertEqual(frame.pixelScale, 16)
        let colorsInBlock = Set(
            (0..<16).flatMap { y in (0..<16).map { x in Array(frame.pixels[(x + y * frame.imageWidth) * 4..<(x + y * frame.imageWidth) * 4 + 4]) } })
        XCTAssertGreaterThan(colorsInBlock.count, 1)
        XCTAssertEqual(frame.exactPosition(x: 0.01, z: 0.94)?.y, 3)
    }

    func testLavaDoesNotCullTheAdjacentStoneWallAboveItsSurface() {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let lava = BlockState(name: "minecraft:lava", properties: ["level": "0"])
        let materials = MaterialLibrary(textures: [], layers: [:])
        XCTAssertTrue(RenderBlock(state: lava, materials: materials).occlusion.allSatisfy { $0 != .full })
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[1 + 1 * 16 + 1 * 256] = 1
        indices[2 + 1 * 16 + 1 * 256] = 2
        let column = ChunkColumn(
            address: ColumnAddress(x: 0, z: 0), dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: [BlockState.air, stone, lava], indices: indices)],
            sourceBytes: 0, fingerprint: 0)
        let packet = TerrainMesher.build(column, neighbors: [:], materials: materials)
        XCTAssertTrue(packet.opaque.contains { $0.position & 255 == 1 && $0.position >> 24 == 1 && $0.surface >> 16 & 7 == 1 })
    }

    func testTexturedSlicePreservesTransparentPixelsAndEmptySpace() throws {
        let rgba = (0..<256).flatMap { i -> [UInt8] in
            [80, 140, 200, i % 3 == 0 ? 0 : i % 3 == 1 ? 96 : 255]
        }
        let materials = MaterialLibrary(textures: [TexturePixels(name: "glass", rgba: rgba)], layers: ["glass": 0])
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [glass, BlockState.air], indices: [0, 1], objects: [])
        let columns = try ClipboardColumns.build(value)
        let bounds = value.selection(at: BlockPosition.zero)
        let geometry = MapGeometry(bounds: bounds, projection: .top, mode: .slice, plane: 0)
        let map = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
        let pixels = try MapTextureRaster.build(map, geometry: geometry, columns: columns, materials: materials, scale: 16)
        let block = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [glass], indices: [0], objects: [])
        let tile = try OrthographicRaster.tile(SurfaceMesh.build(block, materials: materials), materials: materials, projection: .top, side: 16)
        XCTAssertTrue(stride(from: 3, to: tile.pixels.count, by: 4).contains { tile.pixels[$0] > 0 && tile.pixels[$0] < 255 })
        for y in 0..<16 {
            for x in 0..<32 {
                let offset = (x + y * 32) * 4
                let expected = x < 16 ? Array(tile.pixels[(x + y * 16) * 4..<(x + y * 16) * 4 + 4]) : [UInt8](repeating: 0, count: 4)
                XCTAssertEqual(Array(pixels[offset..<offset + 4]), expected)
            }
        }
    }

    func testPlayerUsesTheExistingHumanoidModel() throws {
        let materials = try TestResources.materials()
        let node: NBT = .compound(["id": .string("minecraft:player"), "Pos": .list(type: 6, [.double(0), .double(64), .double(0)])])
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [node])).first)
        let objects = try XCTUnwrap(SceneObjects.build([entity], materials: materials))
        XCTAssertGreaterThan(objects.quads.count, 24)
        let shape = try XCTUnwrap(EntityShape.build(entity, materials: materials))
        XCTAssertEqual(shape.lower.y, entity.position.y, accuracy: 0.1)
        XCTAssertGreaterThan(shape.upper.y - shape.lower.y, 1.9)
        XCTAssertLessThan(shape.upper.y - shape.lower.y, 2.1)
    }

    func testItemSuggestionsRankNamesBeforeDescriptionMatches() throws {
        let guide = try XCTUnwrap(TestResources.materials().guide)
        XCTAssertEqual(guide.search("diamond sword", kind: "item").first?.id, "minecraft:diamond_sword")
        XCTAssertEqual(guide.search("stone", kind: "item").first?.id, "minecraft:stone")
        XCTAssertTrue(guide.search("sculk", kind: "block").contains { $0.id == "minecraft:sculk_sensor" })
        XCTAssertFalse(guide.search("vibration", kind: "block").isEmpty)
    }
}
