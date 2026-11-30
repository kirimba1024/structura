import Document
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class BlockEditKernelTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone", properties: [:])
    private let chest = BlockState(name: "minecraft:chest", properties: [:])

    private func object(_ p: BlockPosition, _ value: Int8) -> BlockEntity {
        BlockEntity(
            position: p,
            data: .compound([
                "id": .string("example:container"), "x": .int(Int32(p.x)),
                "y": .int(Int32(p.y)), "z": .int(Int32(p.z)), "Unknown": .byte(value), "Payload": .bytes(Data([0, 255, 128])),
            ]))
    }

    private func column(_ address: ColumnAddress = ColumnAddress(x: 0, z: 0), y: Int = 0, objects: [BlockEntity] = []) -> ChunkColumn {
        ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [y: SectionPage(y: y, palette: [stone], indices: [UInt16](repeating: 0, count: 4096))],
            sourceBytes: 0, fingerprint: 0, blockEntities: objects)
    }

    func testEraseTargetsAPassengerAndKeepsTheVehicleTree() throws {
        let passenger: NBT = .compound([
            "id": .string("minecraft:zombie"), "UUID": .ints([0, 0, 0, 2]),
            "Pos": .list(type: 6, [.double(3), .double(1), .double(3)]),
        ])
        let boat: NBT = .compound([
            "id": .string("minecraft:boat"), "UUID": .ints([0, 0, 0, 1]),
            "Pos": .list(type: 6, [.double(1), .double(1), .double(1)]), "Passengers": .list(type: 10, [passenger]),
        ])
        let source = ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0,
            entities: try WorldEntity.read(.list(type: 10, [boat]), dataVersion: 3955))
        let point = BlockPosition(x: 3, y: 1, z: 3)
        let edit = RegionEdit(selection: .init(point, point), removingEntities: false, cells: [point], removeCreatures: true)
        let result = try EditPreparation.column(source, view: DocumentView(), edits: [edit], placements: [[]])
        let kept = try XCTUnwrap(result.entities?.after.first)
        XCTAssertEqual(kept.id, "minecraft:boat")
        XCTAssertEqual(kept.data["UUID"], boat["UUID"])
        XCTAssertEqual(kept.data["Passengers"]?.items.count, 0)
        let vehicle = BlockPosition(x: 1, y: 1, z: 1)
        let unsafe = RegionEdit(selection: .init(vehicle, vehicle), removingEntities: false, cells: [vehicle], removeCreatures: true)
        XCTAssertThrowsError(try EditPreparation.column(source, view: DocumentView(), edits: [unsafe], placements: [[]]))
    }

    func testNegativeSectionEditReportsExactCellsAndOnlyTouchedNBT() throws {
        let p = BlockPosition(x: -2, y: -2, z: -2)
        let outside = BlockPosition(x: -3, y: -3, z: -3)
        let source = column(ColumnAddress(x: -1, z: -1), y: -1, objects: [object(p, 1), object(outside, 2)])
        let bounds = BlockSelection(p, BlockPosition(x: -1, y: -1, z: -1))
        let result = try XCTUnwrap(BlockFill.changes(in: source, edit: RegionEdit(selection: bounds, state: BlockState.air)).first)
        XCTAssertEqual(result.page.y, -1)
        XCTAssertEqual(result.changedCells.count, 8)
        XCTAssertTrue(result.changedCells.contains(p.index))
        XCTAssertEqual(result.removedObjects, [p])
        XCTAssertTrue(result.addedObjects.isEmpty)
        XCTAssertEqual(result.page.state(14, 14, 14), BlockState.air)
        XCTAssertEqual(result.page.state(13, 13, 13), stone)
        XCTAssertEqual(source.sections[-1]?.state(14, 14, 14), stone)
        XCTAssertEqual(source.blockEntities, [object(p, 1), object(outside, 2)])
    }

    func testAnUnrelatedColumnProducesNoChanges() throws {
        let p = BlockPosition(x: 32, y: 0, z: 32)
        let result = try BlockFill.changes(in: column(), edit: RegionEdit(selection: BlockSelection(p, p), state: BlockState.air))
        XCTAssertTrue(result.isEmpty)
    }

    func testPasteSkipsOmittedVoidAndAirWhileMovingTypedNBT() throws {
        let local = BlockPosition(x: 3, y: 0, z: 0)
        let origin = BlockPosition(x: 1, y: 1, z: 1)
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(4, 1, 1),
            palette: [BlockState.air, BlockState(name: "minecraft:structure_void", properties: [:]), chest],
            indices: [BlockClipboard.omitted, 0, 1, 2], objects: [object(local, 7)])
        let result = try XCTUnwrap(
            BlockFill.changes(
                in: column(),
                edit: RegionEdit(selection: value.selection(at: origin), pasting: value, includeAir: false)
            ).first)
        let target = BlockPosition(x: 4, y: 1, z: 1)
        XCTAssertEqual(result.changedCells, [target.index])
        XCTAssertEqual(result.addedObjects, [object(target, 7)])
        XCTAssertEqual(result.page.state(1, 1, 1), stone)
        XCTAssertEqual(result.page.state(2, 1, 1), stone)
        XCTAssertEqual(result.page.state(3, 1, 1), stone)
        XCTAssertEqual(result.page.state(4, 1, 1), chest)
    }

    func testMetadataOnlyPasteKeepsPriorChangesAndUndoRestoresTheSnapshot() throws {
        let a = ColumnAddress(x: 0, z: 0)
        let p = BlockPosition(x: 1, y: 1, z: 1)
        let other = BlockPosition(x: 2, y: 1, z: 1)
        let base = column(objects: [object(p, 1)])
        let page = SectionPage(y: 0, palette: [chest], indices: [UInt16](repeating: 0, count: 4096))
        let prior = PagePatch(page: page, removedObjects: [p], addedObjects: [object(p, 2), object(other, 3)])
        var snapshot = DocumentView()
        try snapshot.apply([PageChange(address: PageAddress(column: a, y: 0), before: nil, after: prior)], forward: true)
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [chest], indices: [0],
            objects: [object(BlockPosition.zero, 4)])
        let result = try EditPreparation.column(
            base, view: snapshot,
            edits: [RegionEdit(selection: BlockSelection(p, p), pasting: value)], placements: [[]])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.pages.count, 1)
        XCTAssertEqual(result.pages.first?.before, prior)
        var view = snapshot
        try view.apply(result.pages, forward: true)
        let objects = view.column(base).blockEntities
        XCTAssertTrue(objects.contains(object(p, 4)))
        XCTAssertTrue(objects.contains(object(other, 3)))
        XCTAssertEqual(objects.count, 2)
        try view.apply(result.pages, forward: false)
        XCTAssertEqual(view.column(base).blockEntities, snapshot.column(base).blockEntities)
        XCTAssertEqual(view.pages[a]?[0], prior)
    }

    func testRepeatedEditsWithinOneCommandAccumulateRemovalsAndRetainUntouchedAdditions() throws {
        let p = BlockPosition(x: 1, y: 1, z: 1)
        let q = BlockPosition(x: 2, y: 1, z: 1)
        let r = BlockPosition(x: 3, y: 1, z: 1)
        let source = column(objects: [object(p, 1), object(q, 2), object(r, 3)])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [chest], indices: [0],
            objects: [object(BlockPosition.zero, 4)])
        let edits = [
            RegionEdit(selection: BlockSelection(p, p), pasting: value),
            RegionEdit(selection: BlockSelection(q, q), state: BlockState.air),
        ]
        let result = try EditPreparation.column(source, view: DocumentView(), edits: edits, placements: [[], []])
        XCTAssertEqual(result.count, 2)
        let patch = try XCTUnwrap(result.pages.first?.after)
        XCTAssertEqual(Set(patch.removedObjects), [p, q])
        XCTAssertEqual(patch.addedObjects, [object(p, 4)])
        var view = DocumentView()
        try view.apply(result.pages, forward: true)
        XCTAssertEqual(Set(view.column(source).blockEntities.map(\.position)), [p, r])
        XCTAssertTrue(view.column(source).blockEntities.contains(object(r, 3)))
        try view.apply(result.pages, forward: false)
        XCTAssertEqual(view.column(source).blockEntities, source.blockEntities)
    }

    func testEntityOnlyEditsIgnoreUnusedBlocksButStillRejectEntityVersionMismatch() throws {
        let p = BlockPosition.zero
        let edit = RegionEdit(selection: BlockSelection(p, p), removingEntities: false)
        XCTAssertTrue(try BlockFill.changes(in: column(), edit: edit).isEmpty)
        let value = BlockClipboard(dataVersion: 3954, size: SIMD3(repeating: 1), palette: [stone], indices: [0], objects: [])
        XCTAssertTrue(try BlockFill.changes(in: column(), edit: RegionEdit(selection: .init(p, p), pasting: value, blocks: false)).isEmpty)
        let entity: NBT = .compound(["id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)])])
        let entities = BlockClipboard(dataVersion: 3954, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [], entities: [entity])
        XCTAssertThrowsError(
            try EditPreparation.column(
                column(), view: DocumentView(),
                edits: [RegionEdit(selection: .init(p, p), pasting: entities, blocks: false)], placements: [[entity]]))
    }

    func testPreparedCountIsRelativeToCurrentPagesWhileSaveMaskIsRelativeToTheSource() throws {
        let source = column()
        let address = source.address
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[273] = 1
        indices[274] = 1
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        let prior = PagePatch(page: SectionPage(y: 0, palette: [stone, glass], indices: indices), removedObjects: [])
        var snapshot = DocumentView()
        try snapshot.apply([PageChange(address: PageAddress(column: address, y: 0), before: nil, after: prior)], forward: true)
        let originalDigest = snapshot.stateDigest
        let states = [(1, stone), (3, glass), (4, glass), (4, stone)]
        let edits = states.map { x, state in
            let point = BlockPosition(x: x, y: 1, z: 1)
            return RegionEdit(selection: BlockSelection(point, point), state: state)
        }
        let result = try EditPreparation.column(source, view: snapshot, edits: edits, placements: Array(repeating: [], count: edits.count))
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result.pages.count, 1)
        let patch = try XCTUnwrap(result.pages.first?.after)
        let mask = try XCTUnwrap(patch.changedCells)
        for index in 0..<4096 {
            XCTAssertEqual(patch.page.palette[Int(patch.page.indices[index])], index == 274 || index == 275 ? glass : stone)
            XCTAssertEqual(mask[index >> 3] & (1 << (index & 7)) != 0, index == 274 || index == 275)
        }
        XCTAssertEqual(snapshot.stateDigest, originalDigest)
        var accepted = snapshot
        try accepted.apply(result.pages, forward: true)
        XCTAssertNotEqual(accepted.stateDigest, originalDigest)
        try accepted.apply(result.pages, forward: false)
        XCTAssertEqual(accepted.stateDigest, originalDigest)
        XCTAssertEqual(accepted.column(source).sections, snapshot.column(source).sections)
    }

    func testEquivalentDuplicatePaletteEntriesRemainANoOp() throws {
        let page = SectionPage(y: 0, palette: [stone, stone], indices: (0..<4096).map { UInt16($0 % 2) })
        let source = ChunkColumn(address: ColumnAddress(x: 0, z: 0), dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0)
        let selection = BlockSelection(.zero, BlockPosition(x: 15, y: 15, z: 15))
        let result = try EditPreparation.column(source, view: DocumentView(), edits: [RegionEdit(selection: selection, state: stone)], placements: [[]])
        XCTAssertEqual(result.count, 0)
        XCTAssertTrue(result.pages.isEmpty)
        XCTAssertEqual(source.sections[0], page)
    }

    func testPreparingOneColumnKeepsOtherColumnsAndTheirNBTThroughApplyUndo() throws {
        let source = column()
        let outside = ColumnAddress(x: 10, z: 10)
        let object = object(BlockPosition(x: 161, y: 1, z: 161), 7)
        let patch = PagePatch(page: SectionPage(y: 0, palette: [chest], indices: Array(repeating: 0, count: 4096)), removedObjects: [], addedObjects: [object])
        var snapshot = DocumentView()
        try snapshot.apply([PageChange(address: PageAddress(column: outside, y: 0), before: nil, after: patch)], forward: true)
        let digest = snapshot.stateDigest
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let prepared = try EditPreparation.column(
            source, view: snapshot, edits: [RegionEdit(selection: BlockSelection(point, point), state: .air)], placements: [[]])
        XCTAssertEqual(prepared.count, 1)
        XCTAssertEqual(prepared.pages.map(\.address.column), [source.address])
        var accepted = snapshot
        try accepted.apply(prepared.pages, forward: true)
        XCTAssertEqual(accepted.pages[outside]?[0], patch)
        try accepted.apply(prepared.pages, forward: false)
        XCTAssertEqual(accepted.stateDigest, digest)
        XCTAssertEqual(accepted.pages[outside]?[0]?.addedObjects, [object])
    }
}
