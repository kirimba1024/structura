import Formats
import Voxel
import WorldModel
import XCTest
@testable import Document

final class ChestPlacementDocumentTests: XCTestCase {
    private func document(_ states: [BlockPosition: BlockState], objects: [BlockEntity] = [], version: Int = 3955,
        missing: Set<ColumnAddress> = [], context: (any DocumentContext)? = nil) -> WorldDocument {
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in Set(states.keys.map(\.column)).union(objects.map { $0.position.column }) {
            var sections: [Int: SectionPage] = [:]
            for (y, points) in Dictionary(grouping: states.keys.filter { $0.column == address }, by: \.section) {
                var palette = [BlockState.air], indices = [UInt16](repeating: 0, count: 4096)
                for point in points { palette.append(states[point]!); indices[point.index] = UInt16(palette.count - 1) }
                sections[y] = SectionPage(y: y, palette: palette, indices: indices)
            }
            columns[address] = ChunkColumn(address: address, dataVersion: version, sections: sections, sourceBytes: 0, fingerprint: 0,
                blockEntities: objects.filter { $0.position.column == address })
        }
        let captured = columns
        return WorldDocument(world: context?.url ?? URL(fileURLWithPath: "/in-memory-chests/" + UUID().uuidString), context: context) { address in
            guard !missing.contains(address) else { return nil }
            return DocumentSource(column: captured[address] ?? ChunkColumn(address: address, dataVersion: version, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
    }
    private func paint(_ identifier: String, at points: Set<BlockPosition>) throws -> [RegionEdit] {
        let first = try XCTUnwrap(points.first), selection = points.reduce(BlockSelection(first, first)) { $0.union(BlockSelection($1, $1)) }
        let choice = try identifier == "air" ? BlockPattern.Entry(state: .air, weight: 1, retainsWater: true) : SurfacePlacement.choice(identifier)
        let edit = RegionEdit(selection: selection, state: choice.state, pattern: BlockPattern(entries: [choice], seed: 0), cells: points)
        return try EditProposal.edit(edit, brush: true).validatedEdits()
    }
    private func state(_ value: DocumentEditPreparation, _ point: BlockPosition) throws -> BlockState {
        try XCTUnwrap(value.after[point.column]?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15))
    }
    private func object(_ point: BlockPosition) -> BlockEntity {
        BlockEntity(position: point, data: .compound(["id": .string("minecraft:chest"), "x": .int(Int32(point.x)), "y": .int(Int32(point.y)),
            "z": .int(Int32(point.z)), "Items": .list(type: 10, [.compound(["Slot": .byte(2), "id": .string("minecraft:diamond"), "count": .int(7)])]),
            "ForeignShort": .short(99), "ForeignBytes": .bytes(Data([1, 2, 255]))]))
    }

    func testPaintPairsAllFacesKindsVersionsAcrossSignedSeamsAndKeepsOneUndo() async throws {
        for version in [3700, 3837, 3955] { for kind in JavaChestConnections.kinds { for facing in BlockDirection.horizontal { for sign in [-1, 15] {
            let point = BlockPosition(x: sign, y: -1, z: sign), direction = facing.rotatedY(1), partner = point + direction.vector
            let original = try BlockCatalog.resolve(kind + "[facing=\(facing.rawValue)]"), contents = object(partner)
            let doc = document([partner: original, point: try BlockCatalog.resolve("water")], objects: [contents], version: version)
            let prepared = try await doc.prepareEdit(paint(kind + "[facing=\(facing.rawValue)]", at: [point]), label: "Join chests", context: [])
            XCTAssertEqual(try state(prepared, point).properties["type"], "left")
            XCTAssertEqual(try state(prepared, partner).properties["type"], "right")
            XCTAssertEqual(try state(prepared, point).properties["waterlogged"], "true")
            XCTAssertEqual(prepared.after[partner.column]?.blockEntities.first { $0.position == partner }, contents)
            XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
            let clean = await doc.status(); XCTAssertFalse(clean.isDirty)
            _ = try await doc.apply(prepared.edit, id: UUID())
            _ = try await doc.undo(id: UUID())
            let before = try await doc.column(partner.column)
            XCTAssertEqual(before?.sections[partner.section]?.state(partner.x & 15, partner.y & 15, partner.z & 15), original)
            XCTAssertEqual(before?.blockEntities.first { $0.position == partner }, contents)
            _ = try await doc.redo(id: UUID())
            let history = await doc.history(); XCTAssertEqual(history.entries.count, 1)
            let erased = try await doc.prepareEdit(paint("air", at: [point]), label: "Erase half", context: [])
            XCTAssertEqual(try state(erased, point).name, "minecraft:water")
            XCTAssertEqual(try state(erased, partner).properties["type"], "single")
            XCTAssertEqual(erased.after[partner.column]?.blockEntities.first { $0.position == partner }, contents)
            _ = try await doc.apply(erased.edit, id: UUID())
            _ = try await doc.undo(id: UUID())
            let restored = try await doc.column(partner.column)
            XCTAssertEqual(restored?.sections[partner.section]?.state(partner.x & 15, partner.y & 15, partner.z & 15).properties["type"], "right")
        } } } }
    }

    func testThreeNewChestsBecomeOnePairAndASingleAndNeverJoinAnExistingPair() async throws {
        let a = BlockPosition.zero, b = a + SIMD3(1, 0, 0), c = a + SIMD3(2, 0, 0), d = a + SIMD3(3, 0, 0)
        let doc = document([:])
        let first = try await doc.prepareEdit(paint("chest[facing=north]", at: [a, b, c]), label: "Three chests", context: [])
        XCTAssertEqual(try state(first, a).properties["type"], "left")
        XCTAssertEqual(try state(first, b).properties["type"], "right")
        XCTAssertEqual(try state(first, c).properties["type"], "single")
        _ = try await doc.apply(first.edit, id: UUID())
        let extra = try await doc.prepareEdit(paint("chest[facing=north]", at: [d]), label: "Fourth chest", context: [])
        XCTAssertEqual(try state(extra, c).properties["type"], "left")
        XCTAssertEqual(try state(extra, d).properties["type"], "right")
        XCTAssertEqual(extra.edit.command.changedBlocks, 2)
    }

    func testExplicitTypesAndExactFillRemainExplicitAndDifferentKindsStaySeparate() async throws {
        let point = BlockPosition.zero, east = point + SIMD3(1, 0, 0), single = try BlockCatalog.resolve("chest[facing=north]")
        for name in ["trapped_chest[facing=north]", "ender_chest[facing=north]", "chest[facing=south]", "chest[facing=north,type=single]"] {
            let doc = document([east: single])
            let prepared = try await doc.prepareEdit(paint(name, at: [point]), label: "Keep single", context: [])
            XCTAssertEqual(try state(prepared, point).properties["type"] ?? "single", "single")
            XCTAssertEqual(try state(prepared, east), single)
        }
        let doc = document([east: single])
        let explicit = try await doc.prepareEdit(paint("chest[facing=north,type=left]", at: [point]), label: "Explicit left", context: [])
        XCTAssertEqual(try state(explicit, point).properties["type"], "left")
        XCTAssertEqual(try state(explicit, east).properties["type"], "right")
        let exact = try await doc.prepareEdit([RegionEdit(selection: BlockSelection(point, point), state: single)], label: "Exact Fill", context: [])
        XCTAssertEqual(try state(exact, point).properties["type"], "single")
        XCTAssertEqual(try state(exact, east), single)
    }

    func testUnavailablePartnerRefusesBeforeChangingTheDocument() async throws {
        let point = BlockPosition(x: 15, y: 0, z: 0), missing = point + SIMD3(1, 0, 0)
        let doc = document([:], missing: [missing.column])
        do {
            _ = try await doc.prepareEdit(paint("chest[facing=north]", at: [point]), label: "Unknown partner", context: [])
            XCTFail("Unknown neighbour became an empty cell")
        } catch { XCTAssertTrue(error.localizedDescription.lowercased().contains("neighbour"), error.localizedDescription) }
        let history = await doc.history(); XCTAssertTrue(history.entries.isEmpty)
        let status = await doc.status(); XCTAssertFalse(status.isDirty)
    }

    func testBothPreparedHalvesUpdateTheNativeWallCapsBelowThemInTheSameUndo() async throws {
        let point = BlockPosition(x: 15, y: 0, z: 5), partner = point + BlockDirection.east.vector
        let below = point + BlockDirection.down.vector, otherBelow = partner + BlockDirection.down.vector
        let wall = try BlockCatalog.resolve("cobblestone_wall[east=low,west=low,up=true,waterlogged=true]")
        for version in [3700, 3837, 3955] {
            let doc = document([partner: try BlockCatalog.resolve("chest[facing=north]"), below: wall, otherBelow: wall], version: version)
            let prepared = try await doc.prepareEdit(paint("chest[facing=north]", at: [point]), label: "Join over walls", context: [])
            XCTAssertEqual(try state(prepared, below), try BlockCatalog.resolve("cobblestone_wall[east=tall,west=low,up=true,waterlogged=true]"))
            XCTAssertEqual(try state(prepared, otherBelow), try BlockCatalog.resolve("cobblestone_wall[east=low,west=tall,up=true,waterlogged=true]"))
            XCTAssertEqual(prepared.edit.command.changedBlocks, 4)
            _ = try await doc.apply(prepared.edit, id: UUID())
            let erased = try await doc.prepareEdit(paint("air", at: [point]), label: "Separate over walls", context: [])
            XCTAssertEqual(try state(erased, otherBelow), wall)
            _ = try await doc.apply(erased.edit, id: UUID()); _ = try await doc.undo(id: UUID()); _ = try await doc.undo(id: UUID())
            for restored in [below, otherBelow] {
                let column = try await doc.column(restored.column)
                XCTAssertEqual(column?.sections[restored.section]?.state(restored.x & 15, restored.y & 15, restored.z & 15), wall)
            }
        }
    }

    func testUnverifiedStandaloneStructuresKeepExplicitStatesAndExistingContentsWithoutGuessingPairs() async throws {
        let point = BlockPosition.zero, partner = point + SIMD3(1, 0, 0), single = try BlockCatalog.resolve("chest[facing=north]")
        let contents = object(partner)
        for version in [3465, 3839, 3953] {
            let doc = document([partner: single], objects: [contents], version: version, context: ChestStructureContext(version: version))
            let prepared = try await doc.prepareEdit(paint("chest[facing=north]", at: [point]), label: "Unverified structure", context: [])
            XCTAssertEqual(try state(prepared, point), single); XCTAssertEqual(try state(prepared, partner), single)
            XCTAssertNil(prepared.after[point.column]?.blockEntities.first { $0.position == point })
            XCTAssertEqual(prepared.after[partner.column]?.blockEntities.first { $0.position == partner }, contents)
            _ = try await doc.apply(prepared.edit, id: UUID()); _ = try await doc.undo(id: UUID()); _ = try await doc.redo(id: UUID())
            let current = try await doc.column(partner.column)
            XCTAssertEqual(current?.blockEntities.first { $0.position == partner }, contents)
        }
    }
}

private struct ChestStructureContext: DocumentContext {
    let version: Int
    var isWorld: Bool { false }
    var structureVersion: Int? { version }
    var url: URL { URL(fileURLWithPath: "/in-memory/chest-structure") }
    func growthInfo() throws -> DocumentGrowthInfo { DocumentGrowthInfo(version: version, height: .overworld) }
    func editingHeight() throws -> WorldHeight? { nil }
}
