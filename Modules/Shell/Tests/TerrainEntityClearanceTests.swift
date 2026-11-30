import Assets
import Document
import Editing
import Formats
import Foundation
import Meshing
import Streaming
import Synchronization
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class TerrainEntityClearanceTests: XCTestCase {
    @MainActor func testCachedHoverKeepsTheFootprintUnderACowAndShowsTheFreeColumn() async throws {
        let source = room(ceiling: 3)
        let bounds = source.selection(at: .zero)
        let cached = try ClipboardColumns.build(source)
        let reads = Mutex(0)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/terrain-hover"), bounds: bounds) { address in
            reads.withLock { $0 += 1 }
            return cached[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let editing = EditingSession(document: document, terrainCachedColumns: { _ in cached }) { _ in }
        await editing.refreshStatus()
        editing.choosePointerTool(.terrain)
        let supported = BlockPosition(x: 3, y: 0, z: 3)
        let free = BlockPosition(x: 4, y: 0, z: 3)

        editing.hoverBrush(at: supported)
        await editing.brushHoverWork.wait()
        XCTAssertEqual(editing.brushCursorTarget, supported)
        XCTAssertNil(editing.terrainHoverOutline)
        editing.hoverBrush(at: free)
        await editing.brushHoverWork.wait()
        XCTAssertEqual(editing.brushCursorTarget, free)
        let outline = try XCTUnwrap(editing.terrainHoverOutline)
        XCTAssertEqual(outline.origin, free + SIMD3(0, 1, 0))
        XCTAssertEqual(Set(outline.raised.map(\.y)), [0, 1])
        XCTAssertEqual(reads.withLock { $0 }, 0)

        let result = try build(source, footprint: [SIMD2(supported.x, supported.z), SIMD2(free.x, free.z)])
        XCTAssertEqual(result.columns, 1)
        XCTAssertEqual(result.skipped, 1)
        XCTAssertTrue(result.entityPatches.isEmpty)
        XCTAssertEqual(result.origin, free + SIMD3(0, 1, 0))
        await editing.finish()
    }

    func testRaiseAndLevelRejectFeetAndHeadCollisionsWithoutStoppingTheOtherColumn() throws {
        for operation in [TerrainOperation.raise, .level] {
            for amount in [1, 2] {
                let source = room(ceiling: 3)
                let result = try build(source, operation: operation, amount: amount, target: amount, footprint: [SIMD2(3, 3), SIMD2(1, 1)])
                XCTAssertEqual(result.columns, 1)
                XCTAssertEqual(result.skipped, 1)
                XCTAssertTrue(result.entityPatches.isEmpty)
                try unchanged(source, in: result, points: [.init(x: 3, y: 0, z: 3), .init(x: 3, y: 3, z: 3)])
            }
        }
    }

    func testBlockedPassengerStopsItsWholeTree() throws {
        let source = room(ceiling: 4, roots: [entity(1, y: 1, passenger: entity(2, y: 2.5))])
        let result = try build(source, amount: 1, footprint: [SIMD2(3, 3), SIMD2(1, 1)])
        XCTAssertEqual(result.columns, 1)
        XCTAssertEqual(result.skipped, 1)
        XCTAssertTrue(result.entityPatches.isEmpty)
        try unchanged(source, in: result, points: [.init(x: 3, y: 0, z: 3), .init(x: 3, y: 4, z: 3)])
    }

    func testBlockedConnectedSupportKeepsTheContainerAndEverySupportingColumn() throws {
        let point = BlockPosition(x: 4, y: 1, z: 3)
        let object = BlockEntity(
            position: point,
            data: .compound(["id": .string("minecraft:chest"), "Items": .list(type: 10, []), "Foreign": .long(9_007_199_254_740_993)]))
        let source = room(
            ceiling: 5, roots: [entity(1, y: 2)],
            blocks: [.init(x: 3, y: 1, z: 3): 2, point: 5], objects: [object])
        let result = try build(source, amount: 2, footprint: [SIMD2(3, 3), SIMD2(4, 3), SIMD2(1, 1)])
        XCTAssertEqual(result.columns, 1)
        XCTAssertEqual(result.skipped, 2)
        XCTAssertTrue(try XCTUnwrap(result.value).objects.isEmpty)
        XCTAssertTrue(result.entityPatches.isEmpty)
        try unchanged(source, in: result, points: [.init(x: 3, y: 0, z: 3), .init(x: 4, y: 0, z: 3), .init(x: 3, y: 1, z: 3), point])
    }

    func testBodyChecksNeighboringColumnsAndRechecksAfterTheirCancellationInEitherEntityOrder() throws {
        for reversed in [false, true] {
            var source = room(roots: [entity(1, x: 3.9, y: 6), entity(2, x: 4.9, y: 4)])
            if reversed { source.entities?.reverse() }
            var indices = source.indices
            for y in 1...5 { indices[3 + 3 * source.size.x + y * source.size.x * source.size.z] = 1 }
            for x in [4, 5] {
                for y in 1...3 { indices[x + 3 * source.size.x + y * source.size.x * source.size.z] = 1 }
            }
            source = replacing(source, indices: indices)
            let result = try build(
                source, operation: .level, target: 1, footprint: [SIMD2(3, 3), SIMD2(4, 3), SIMD2(1, 1)])
            XCTAssertEqual(result.columns, 1)
            XCTAssertEqual(result.skipped, 2)
            XCTAssertTrue(result.entityPatches.isEmpty)
            try unchanged(source, in: result, points: [.init(x: 3, y: 5, z: 3), .init(x: 4, y: 3, z: 3), .init(x: 5, y: 3, z: 3)])
        }
    }

    func testClearMovementKeepsTheTreeAndWorksThroughFluidsAndPlants() throws {
        for operation in [TerrainOperation.raise, .lower, .level] {
            let source = room(
                floor: 2, ceiling: 9, roots: [entity(1, y: 3, passenger: entity(2, y: 4.25))],
                blocks: [.init(x: 3, y: 3, z: 3): 4], liquid: true)
            let result = try build(source, operation: operation, amount: 1, target: operation == .lower ? 1 : 3)
            XCTAssertEqual(result.columns, 1)
            XCTAssertEqual(result.skipped, 0)
            let patch = try XCTUnwrap(result.entityPatches[.init(x: 0, z: 0)])
            let delta = operation == .lower ? -1 : 1
            XCTAssertEqual(try EntityTree.position(patch.after[0]).y, Double(3 + delta))
            XCTAssertEqual(try EntityTree.position(patch.after[0]["Passengers"]!.items[0]).y, 4.25 + Double(delta))
            XCTAssertEqual(patch.after[0]["UUID"], source.entities?[0]["UUID"])
            XCTAssertEqual(patch.after[0]["Foreign"], source.entities?[0]["Foreign"])
            XCTAssertEqual(patch.after[0]["Empty"], source.entities?[0]["Empty"])
        }
    }

    func testUnknownCellsAndBodyOutsideTheSourceStopSupportButNonphysicalEffectsStillMove() throws {
        let unknown = room(blocks: [.init(x: 3, y: 3, z: 3): BlockClipboard.omitted])
        let blocked = try build(unknown, footprint: [SIMD2(3, 3), SIMD2(1, 1)])
        XCTAssertEqual(blocked.columns, 1)
        XCTAssertEqual(blocked.skipped, 1)
        XCTAssertTrue(blocked.entityPatches.isEmpty)
        let edge = room(roots: [entity(1, x: 0.1, y: 1)])
        let outside = try build(edge, footprint: [SIMD2(0, 3), SIMD2(1, 1)])
        XCTAssertEqual(outside.columns, 1)
        XCTAssertEqual(outside.skipped, 1)
        XCTAssertTrue(outside.entityPatches.isEmpty)
        let cloud = room(roots: [entity(1, y: 1, kind: "area_effect_cloud")])
        let moved = try build(cloud)
        XCTAssertEqual(moved.skipped, 0)
        XCTAssertEqual(moved.columns, 1)
        let patch = try XCTUnwrap(moved.entityPatches[.init(x: 0, z: 0)])
        XCTAssertEqual(try EntityTree.position(patch.after[0]).y, 2)
    }

    @MainActor func testPreviewApplySaveUndoRedoKeepBlockedColumnAndEntityNBT() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("room.nbt")
        let source = room(ceiling: 3, roots: [entity(1, y: 1, passenger: entity(2, y: 1.5))])
        try StructureFormat.write(source, to: file)
        let structure = try StructureSource(file: file)
        let store = WorldStore(world: file, structure: structure)
        let document = WorldDocument(world: file, bounds: structure.bounds, persistence: DocumentPersistence.structure(structure)) {
            try await store.documentSource($0)
        }
        let original = try await document.readSelection(structure.bounds)
        let result = try build(original, amount: 2, footprint: [SIMD2(3, 3), SIMD2(1, 1)])
        let value = try XCTUnwrap(result.value)
        let origin = try XCTUnwrap(result.origin)
        let edit = RegionEdit(selection: value.selection(at: origin), pasting: value, patchingEntities: result.entityPatches)
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in edit.selection.columns { columns[address] = try await document.column(address) }
        let materials = try await Task.detached { try TestResources.materials() }.value
        let preview = try await PreviewGeometryFixture.build([edit], columns: columns, materials: materials)
        XCTAssertGreaterThan(preview.changedCells, 0)
        XCTAssertFalse(preview.vertices.isEmpty)
        let untouched = try await document.readSelection(structure.bounds)
        XCTAssertEqual(EntityIdentity.indexed(untouched.entities ?? []), EntityIdentity.indexed(original.entities ?? []))
        _ = try await document.edit([edit], label: "Raise terrain", id: UUID())
        for phase in 0..<3 {
            if phase == 1 { _ = try await document.undo(id: UUID()) }
            if phase == 2 { _ = try await document.redo(id: UUID()) }
            _ = try await document.save()
            let saved = try StructureFormat.read(file)
            let raised = phase != 1
            XCTAssertEqual(saved.state(.init(x: 1, y: 2, z: 1))?.name, raised ? "minecraft:stone" : "minecraft:air")
            XCTAssertEqual(saved.state(.init(x: 3, y: 2, z: 3))?.name, "minecraft:air")
            XCTAssertEqual(saved.state(.init(x: 3, y: 3, z: 3))?.name, "minecraft:stone")
            XCTAssertEqual(EntityIdentity.indexed(saved.entities ?? []), EntityIdentity.indexed(original.entities ?? []))
            XCTAssertEqual(saved.entities?.first?["Foreign"], original.entities?.first?["Foreign"])
            XCTAssertEqual(saved.entities?.first?["Empty"], original.entities?.first?["Empty"])
        }
    }

    private func build(
        _ source: BlockClipboard, operation: TerrainOperation = .raise, amount: Int = 1, target: Int = 0,
        footprint: Set<SIMD2<Int>> = [SIMD2(3, 3)]
    ) throws -> TerrainBrushResult {
        try TerrainBrush.build(
            source, region: source.selection(at: .zero), footprint: footprint,
            settings: .init(operation: operation, amount: amount, targetY: target, levelMode: .both, fill: nil, moveWithTerrain: true),
            guide: nil, anchor: .init(x: 3, y: 0, z: 3))
    }

    private func room(
        floor: Int = 0, ceiling: Int? = nil, roots: [NBT]? = nil, blocks: [BlockPosition: UInt32] = [:], objects: [BlockEntity] = [], liquid: Bool = false
    ) -> BlockClipboard {
        let size = SIMD3(7, 12, 7)
        let palette = [
            BlockState.air, BlockState(name: "minecraft:stone", properties: [:]), .init(name: "minecraft:oak_planks", properties: [:]),
            .init(name: "minecraft:water", properties: [:]), .init(name: "minecraft:seagrass", properties: [:]),
            .init(name: "minecraft:chest", properties: [:]),
        ]
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for z in 0..<size.z {
            for x in 0..<size.x {
                for y in 0...floor { indices[x + z * size.x + y * size.x * size.z] = 1 }
                if let ceiling { indices[x + z * size.x + ceiling * size.x * size.z] = 1 }
                if liquid { for y in (floor + 1)...min(size.y - 1, floor + 6) { indices[x + z * size.x + y * size.x * size.z] = 3 } }
            }
        }
        for (point, index) in blocks { indices[point.x + point.z * size.x + point.y * size.x * size.z] = index }
        return BlockClipboard(
            dataVersion: 3955, size: size, palette: palette, indices: indices, objects: objects, entities: roots ?? [entity(1, y: Double(floor + 1))])
    }

    private func entity(_ id: Int32, x: Double = 3.5, y: Double, kind: String = "cow", passenger: NBT? = nil) -> NBT {
        var fields = NBTCompound([
            "id": .string("minecraft:" + kind), "UUID": .ints([0, 0, 0, id]), "Pos": .list(type: 6, [.double(x), .double(y), .double(3.5)]),
            "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
        ])
        if let passenger { fields["Passengers"] = .list(type: 10, [passenger]) }
        return .compound(fields)
    }

    private func replacing(_ source: BlockClipboard, indices: [UInt32]) -> BlockClipboard {
        BlockClipboard(
            dataVersion: source.dataVersion, size: source.size, palette: source.palette, indices: indices, objects: source.objects, entities: source.entities)
    }

    private func unchanged(_ source: BlockClipboard, in result: TerrainBrushResult, points: [BlockPosition]) throws {
        for point in points {
            var after = source.state(point)
            if let value = result.value, let origin = result.origin, value.selection(at: origin).contains(point) {
                after = value.state(point - origin) ?? after
            }
            XCTAssertEqual(after, source.state(point))
        }
    }
}
