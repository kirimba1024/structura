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

final class TerrainMovingTests: XCTestCase {
    func testLowerMovesTheWholeTreeBeyondTheBrushAndKeepsGroundCover() throws {
        let source = try TerrainMovingFixture.source()
        let region = source.selection(at: .zero)
        let settings = TerrainBrushSettings(operation: .lower, amount: 2, targetY: 0, levelMode: .both, fill: nil, moveWithTerrain: true)
        let result = try TerrainBrush.build(source, region: region, footprint: [SIMD2(2, 2)], settings: settings, guide: nil)
        let value = try XCTUnwrap(result.value)
        let origin = try XCTUnwrap(result.origin)
        XCTAssertEqual(result.skipped, 0)
        XCTAssertEqual(result.columns, 1)
        XCTAssertEqual(value.state(BlockPosition(x: 2, y: 1, z: 2) - origin)?.name, "minecraft:grass_block")
        XCTAssertEqual(value.state(BlockPosition(x: 2, y: 2, z: 2) - origin)?.name, "minecraft:birch_log")
        XCTAssertEqual(value.state(BlockPosition(x: 1, y: 5, z: 1) - origin)?.name, "minecraft:birch_leaves")
        XCTAssertEqual(value.state(BlockPosition(x: 1, y: 7, z: 1) - origin), BlockState.air)
        let patch = try XCTUnwrap(result.entityPatches[ColumnAddress(x: 0, z: 0)])
        XCTAssertEqual(patch.before[0]["UUID"], patch.after[0]["UUID"])
        XCTAssertEqual(patch.after[0]["Custom"], .long(99))
        XCTAssertEqual(try EntityTree.position(patch.after[0]).y, 2)
        XCTAssertEqual(try EntityTree.position(patch.after[0]["Passengers"]!.items[0]).y, 3)
    }

    func testRaiseMovesChestNBTAndPlantWithoutReplacingThemWithSoil() throws {
        let source = try TerrainMovingFixture.source(extras: true)
        let settings = TerrainBrushSettings(operation: .raise, amount: 1, targetY: 0, levelMode: .both, fill: nil, moveWithTerrain: true)
        let result = try TerrainBrush.build(source, region: source.selection(at: .zero), footprint: [SIMD2(1, 1), SIMD2(3, 3)], settings: settings, guide: nil)
        let value = try XCTUnwrap(result.value)
        let origin = try XCTUnwrap(result.origin)
        XCTAssertEqual(result.skipped, 0)
        XCTAssertEqual(value.state(BlockPosition(x: 1, y: 4, z: 1) - origin)?.name, "minecraft:grass_block")
        XCTAssertEqual(value.state(BlockPosition(x: 1, y: 5, z: 1) - origin)?.name, "minecraft:chest")
        XCTAssertEqual(value.state(BlockPosition(x: 3, y: 5, z: 3) - origin)?.name, "minecraft:dandelion")
        let object = try XCTUnwrap(value.objects.first)
        XCTAssertEqual(object.data["Custom"], .long(123))
        XCTAssertEqual(object.position + SIMD3(origin.x, origin.y, origin.z), BlockPosition(x: 1, y: 5, z: 1))
    }

    func testPartialSupportAndBlockedDestinationSkipTheWholeConnectedObject() throws {
        let base = try TerrainMovingFixture.source()
        let size = base.size
        var indices = base.indices
        indices[1 + 2 * size.x + 4 * size.x * size.z] = 3
        let linked = BlockClipboard(dataVersion: base.dataVersion, size: size, palette: base.palette, indices: indices, objects: [], entities: base.entities)
        let settings = TerrainBrushSettings(operation: .raise, amount: 1, targetY: 0, levelMode: .both, fill: nil, moveWithTerrain: true)
        let result = try TerrainBrush.build(linked, region: linked.selection(at: .zero), footprint: [SIMD2(2, 2)], settings: settings, guide: nil)
        XCTAssertNil(result.value)
        XCTAssertEqual(result.skipped, 1)
        let noMovement = TerrainBrushSettings(operation: .lower, amount: 1, targetY: 0, levelMode: .both, fill: nil, moveWithTerrain: false)
        let protected = try TerrainBrush.build(base, region: base.selection(at: .zero), footprint: [SIMD2(2, 2)], settings: noMovement, guide: nil)
        XCTAssertNil(protected.value)
    }

    func testSmoothUsesTheOriginalNeighborhoodAndLimitsEachStroke() throws {
        let size = SIMD3(5, 12, 5)
        let grass = BlockState(name: "minecraft:grass_block", properties: [:])
        let dirt = BlockState(name: "minecraft:dirt", properties: [:])
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for z in 0..<5 {
            for x in 0..<5 {
                let top = x == 2 && z == 2 ? 7 : 3
                for y in 0...top { indices[x + z * 5 + y * 25] = y == top ? 2 : 1 }
            }
        }
        let source = BlockClipboard(dataVersion: 3955, size: size, palette: [BlockState.air, dirt, grass], indices: indices, objects: [])
        let settings = TerrainBrushSettings(operation: .smooth, amount: 1, targetY: 0, levelMode: .both, fill: nil)
        let result = try TerrainBrush.build(
            source, region: source.selection(at: .zero), footprint: Set((1...3).flatMap { x in (1...3).map { SIMD2(x, $0) } }), settings: settings, guide: nil)
        XCTAssertEqual(result.columns, 1)
        XCTAssertEqual(result.minimumDelta, -1)
        XCTAssertEqual(result.origin?.y, 6)
        XCTAssertEqual(result.value?.state(.zero), grass)
        XCTAssertEqual(result.value?.state(.init(x: 0, y: 1, z: 0)), BlockState.air)
    }

    @MainActor func testStoneBuildingCustomBlocksContainersAndRoofEntitiesMoveAcrossChunksInPreviewAndApply() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let size = SIMD3(20, 12, 5)
        let palette = [
            BlockState.air,
            BlockState(name: "minecraft:dirt", properties: [:]), BlockState(name: "minecraft:grass_block", properties: [:]),
            BlockState(name: "minecraft:stone", properties: [:]), BlockState(name: "example:machine", properties: ["facing": "east"]),
        ]
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for z in 0..<5 { for x in 0..<20 { for y in 0...3 { indices[x + z * 20 + y * 100] = y == 3 ? 2 : 1 } } }
        for x in 15...16 { for y in 4...6 { indices[x + 2 * 20 + y * 100] = 3 } }
        for x in 14...17 { indices[x + 2 * 20 + 7 * 100] = 3 }
        indices[15 + 3 * 20 + 5 * 100] = 4
        let object = BlockEntity(
            position: .init(x: 15, y: 5, z: 3),
            data: .compound([
                "id": .string("example:machine"),
                "Items": .list(type: 10, [.compound(["Slot": .byte(0), "id": .string("minecraft:diamond"), "count": .int(9)])]), "Custom": .long(88),
            ]))
        let entities: [NBT] = [15, 16, 2].enumerated().map { i, x in
            .compound([
                "id": .string("minecraft:cow"), "UUID": .ints([0, 0, 0, Int32(i + 1)]),
                "Pos": .list(type: 6, [.double(Double(x) + 0.5), .double(x == 2 ? 4 : 8), .double(2.5)]), "Custom": .long(Int64(i)),
            ])
        }
        let source = BlockClipboard(dataVersion: 3955, size: size, palette: palette, indices: indices, objects: [object], entities: entities)
        let result = try TerrainBrush.build(
            source, region: source.selection(at: .zero), footprint: [SIMD2(15, 2), SIMD2(16, 2)],
            settings: TerrainBrushSettings(operation: .raise, amount: 1, targetY: 0, levelMode: .both, fill: nil, moveWithTerrain: true), guide: nil)
        XCTAssertEqual(result.skipped, 0)
        XCTAssertEqual(result.columns, 2)
        XCTAssertEqual(result.entityPatches.count, 2)
        let value = try XCTUnwrap(result.value)
        let origin = try XCTUnwrap(result.origin)
        XCTAssertEqual(value.state(BlockPosition(x: 14, y: 8, z: 2) - origin)?.name, "minecraft:stone")
        XCTAssertEqual(value.state(BlockPosition(x: 15, y: 4, z: 2) - origin)?.name, "minecraft:grass_block")
        XCTAssertEqual(value.objects.first?.data["Items"], object.data["Items"])
        let file = directory.appendingPathComponent("building.nbt")
        try StructureFormat.write(source, to: file)
        let structure = try StructureSource(file: file)
        let store = WorldStore(world: file, structure: structure)
        let document = WorldDocument(world: file, bounds: structure.bounds, persistence: DocumentPersistence.structure(structure)) {
            try await store.documentSource($0)
        }
        let edit = RegionEdit(selection: value.selection(at: origin), pasting: value, patchingEntities: result.entityPatches)
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in edit.selection.columns { columns[address] = try await document.column(address) }
        let materials = try await Task.detached { try TestResources.materials() }.value
        let preview = try await PreviewGeometryFixture.build([edit], columns: columns, materials: materials)
        XCTAssertGreaterThan(preview.changedCells, 0)
        XCTAssertFalse(preview.vertices.isEmpty)
        let beforePreview = try await document.copy(structure.bounds, id: UUID())
        XCTAssertEqual(EntityIdentity.indexed(beforePreview.entities ?? []), EntityIdentity.indexed(source.entities ?? []))
        _ = try await document.edit([edit], label: "Raise building", id: UUID())
        let raised = try await document.copy(structure.bounds, id: UUID())
        XCTAssertEqual(raised.state(.init(x: 15, y: 6, z: 3))?.name, "example:machine")
        XCTAssertEqual(raised.objects.first?.data["Items"], object.data["Items"])
        let positions = try (raised.entities ?? []).map { try EntityTree.position($0).y }.sorted()
        XCTAssertEqual(positions, [4, 9, 9])
        _ = try await document.undo(id: UUID())
        let restored = try await document.copy(structure.bounds, id: UUID())
        XCTAssertEqual(EntityIdentity.indexed(restored.entities ?? []), EntityIdentity.indexed(beforePreview.entities ?? []))
        XCTAssertEqual(restored.objects, beforePreview.objects)
        for y in 0..<size.y {
            for z in 0..<size.z {
                for x in 0..<size.x {
                    let p = BlockPosition(x: x, y: y, z: z)
                    XCTAssertEqual(restored.state(p), source.state(p))
                }
            }
        }
    }

    @MainActor func testRepeatedTerrainClicksMoveTreeAndPassengersAndUndoAndSaveRoundTrip() async throws {
        let fixture = try TerrainMovingFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try await fixture.verifyWorkflow()
    }
}

@MainActor private final class TerrainMovingFixture {
    let directory: URL
    let file: URL
    let document: WorldDocument
    let editing: EditingSession

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appendingPathComponent("terrain.nbt")
        try StructureFormat.write(Self.source(extras: true), to: file)
        let source = try StructureSource(file: file)
        let store = WorldStore(world: file, structure: source)
        document = WorldDocument(world: file, bounds: source.bounds, persistence: DocumentPersistence.structure(source)) { try await store.documentSource($0) }
        editing = EditingSession(document: document, structure: source, height: WorldHeight(minimum: 0, height: 12)) { _ in }
    }

    nonisolated static func source(extras: Bool = false) throws -> BlockClipboard {
        let size = SIMD3(5, 12, 5)
        let palette = [
            BlockState.air, BlockState(name: "minecraft:dirt", properties: [:]), BlockState(name: "minecraft:grass_block", properties: [:]),
            BlockState(name: "minecraft:birch_log", properties: ["axis": "y"]), BlockState(name: "minecraft:birch_leaves", properties: ["persistent": "true"]),
            BlockState(name: "minecraft:chest", properties: [:]), BlockState(name: "minecraft:dandelion", properties: [:]),
        ]
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for z in 0..<5 { for x in 0..<5 { for y in 0...3 { indices[x + z * 5 + y * 25] = y == 3 ? 2 : 1 } } }
        for y in 4...6 { indices[2 + 2 * 5 + y * 25] = 3 }
        for z in 1...3 { for x in 1...3 { indices[x + z * 5 + 7 * 25] = 4 } }
        var objects: [BlockEntity] = []
        if extras {
            indices[1 + 1 * 5 + 4 * 25] = 5
            indices[3 + 3 * 5 + 4 * 25] = 6
            objects = [
                BlockEntity(
                    position: .init(x: 1, y: 4, z: 1), data: .compound(["id": .string("minecraft:chest"), "Custom": .long(123), "Items": .list(type: 10, [])]))
            ]
        }
        let passenger = NBT.compound([
            "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, 2]), "Pos": .list(type: 6, [.double(2.5), .double(5), .double(2.5)]),
        ])
        let cow = NBT.compound([
            "id": .string("minecraft:cow"), "UUID": .ints([0, 0, 0, 1]), "Pos": .list(type: 6, [.double(2.5), .double(4), .double(2.5)]), "Custom": .long(99),
            "Passengers": .list(type: 10, [passenger]),
        ])
        return BlockClipboard(dataVersion: 3955, size: size, palette: palette, indices: indices, objects: objects, entities: [cow])
    }

    func verifyWorkflow() async throws {
        await editing.refreshStatus()
        editing.choosePointerTool(.terrain)
        editing.brushModel.terrainOperation = .raise
        editing.brushModel.brushRadius = 2
        editing.brushModel.moveWithTerrain = true
        XCTAssertFalse(editing.brushModel.applyImmediately)
        editing.setApplyImmediately(true)
        try await stroke()
        try await verify(top: 4)
        try await stroke()
        try await verify(top: 5)
        editing.undo()
        await editing.waitForAction()
        try await verify(top: 4)
        editing.undo()
        await editing.waitForAction()
        try await verify(top: 3)
        editing.brushModel.terrainOperation = .level
        editing.brushModel.terrainTargetY = 2
        try await stroke()
        try await verify(top: 2)
        _ = try await document.save()
        let reopened = try StructureSource(file: file)
        XCTAssertEqual(reopened.clipboard.state(.init(x: 2, y: 3, z: 2))?.name, "minecraft:birch_log")
        XCTAssertEqual(try EntityTree.position(reopened.clipboard.entities![0]).y, 3)
        XCTAssertEqual(reopened.clipboard.objects.first?.data["Custom"], .long(123))
        await editing.finish()
    }

    private func stroke() async throws {
        editing.beginStroke(BlockRay(origin: SIMD3(2.5, 11.5, 2.5), direction: SIMD3(0, -1, 0)))
        await editing.waitForStroke()
        editing.releaseStroke()
        await editing.waitForAction()
        XCTAssertNil(editing.preview, editing.statusModel.message)
        XCTAssertFalse(editing.busy)
    }

    private func verify(top: Int) async throws {
        let value = try await document.copy(BlockSelection(.zero, .init(x: 4, y: 11, z: 4)), id: UUID())
        XCTAssertEqual(value.state(.init(x: 2, y: top, z: 2))?.name, "minecraft:grass_block", editing.statusModel.message)
        XCTAssertEqual(value.state(.init(x: 2, y: top + 1, z: 2))?.name, "minecraft:birch_log")
        XCTAssertEqual(value.state(.init(x: 1, y: top + 4, z: 1))?.name, "minecraft:birch_leaves")
        XCTAssertEqual(try EntityTree.position(value.entities![0]).y, Double(top + 1))
        XCTAssertEqual(value.entities![0]["Custom"], .long(99))
        XCTAssertEqual(value.objects.first?.position, .init(x: 1, y: top + 1, z: 1))
        XCTAssertEqual(value.objects.first?.data["Custom"], .long(123))
        XCTAssertEqual(value.state(.init(x: 3, y: top + 1, z: 3))?.name, "minecraft:dandelion")
    }
}
