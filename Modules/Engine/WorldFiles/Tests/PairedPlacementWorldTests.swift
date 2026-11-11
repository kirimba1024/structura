import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Document

final class PairedPlacementWorldTests: XCTestCase {
    private let door = BlockPosition(x: 3, y: 32, z: 4)
    private let bed = BlockPosition(x: 15, y: 32, z: 3)

    func testPairedPaintPreviewApplyUndoRedoSaveAcrossChunkAndSectionBoundaries() async throws {
        var anchors: [(BlockPosition, BlockState)] = [
            (door, try BlockCatalog.resolve("oak_door[facing=south,hinge=right]")),
            (bed, try BlockCatalog.resolve("cyan_bed[facing=east]")),
        ]
        var expected: [(BlockPosition, BlockState)] = [
            anchors[0], (door + SIMD3(0, 1, 0), try BlockCatalog.resolve("oak_door[half=upper,facing=south,hinge=right]")), anchors[1],
            (bed + SIMD3(1, 0, 0), try BlockCatalog.resolve("cyan_bed[part=head,facing=east]")),
        ]
        for (index, name) in ["large_fern", "lilac", "peony", "pitcher_plant", "rose_bush", "sunflower", "tall_grass"].enumerated() {
            let lower = BlockPosition(x: index + 1, y: 47, z: 6)
            let upper = lower + SIMD3(0, 1, 0)
            let lowerState = try BlockCatalog.resolve(name)
            let upperState = try BlockCatalog.resolve(name + "[half=upper]")
            anchors.append(index.isMultiple(of: 2) ? (lower, lowerState) : (upper, upperState))
            expected += [(lower, lowerState), (upper, upperState)]
        }
        for version in [3700, 3837, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let document = fixture.document()
            let distant = try AnvilReader.payload(XCTUnwrap(AnvilReader(world: fixture.world).source(SaveWorldFixture.second)))
            let edits = try anchors.map { point, state in
                try SurfacePlacement.addingPairs(to: RegionEdit(selection: BlockSelection(point, point), state: state, cells: [point]))
            }
            let prepared = try await document.prepareEdit(edits, label: "Paint pairs", context: [door.column, bed.column, .init(x: 1, z: 0)])
            XCTAssertEqual(prepared.edit.command.changedBlocks, expected.count)
            let before = await document.status()
            XCTAssertFalse(before.isDirty)
            XCTAssertFalse(before.canUndo)
            let accepted = try await document.apply(prepared.edit, id: UUID())
            XCTAssertEqual(accepted?.changedBlocks, expected.count)
            let history = await document.history()
            XCTAssertEqual(history.entries.count, 1)
            XCTAssertEqual(history.entries.first?.commandID, prepared.edit.command.identifier)
            for step in 0..<3 {
                if step == 1 { _ = try await document.undo(id: UUID()) }
                if step == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                let states = expected.map { ($0.0, step == 1 ? BlockState.air : $0.1) }
                for (point, state) in states {
                    let saved = try XCTUnwrap(AnvilReader(world: fixture.world).read(point.column))
                    XCTAssertEqual(saved.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15) ?? .air, state)
                    XCTAssertEqual(try fixture.root(point.column)["test:foreign"], SaveWorldFixture.typed)
                    XCTAssertEqual(saved.sections[1]?.palette.first?.name, "test:ore")
                    XCTAssertEqual(
                        saved.blockEntities.filter { $0.data["id"]?.text == "minecraft:bed" }.count,
                        step == 1 ? 0 : 1)
                }
                XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(AnvilReader(world: fixture.world).source(SaveWorldFixture.second))), distant)
                XCTAssertEqual(try fixture.root(folder: "entities")["Entities"], .list(type: 10, [fixture.parent]))
                XCTAssertEqual(try Data(contentsOf: fixture.profile), fixture.profileBytes)
                try WorldEditNBTCheck.verify(fixture, states: states, version: version)
            }
        }
    }

    func testMissingSecondChunkLeavesTheWorldAndHistoryUntouched() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let document = fixture.document()
        let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
        let bytes = try Data(contentsOf: file)
        let point = BlockPosition(x: 31, y: 32, z: 3)
        let edit = try SurfacePlacement.addingPairs(
            to: RegionEdit(
                selection: BlockSelection(point, point),
                state: try BlockCatalog.resolve("red_bed[facing=east]"), cells: [point]))
        do {
            _ = try await document.prepareEdit([edit], label: "Paint bed")
            XCTFail("Invented the second chunk")
        } catch {}
        do {
            _ = try await document.edit([edit], label: "Paint bed", id: UUID())
            XCTFail("Applied half a bed")
        } catch {}
        let status = await document.status()
        XCTAssertEqual(status.revision, 0)
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        let first = try await document.column(point.column)
        XCTAssertNil(first?.sections[2])
    }

}
