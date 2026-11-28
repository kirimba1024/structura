import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Document

final class ChorusSupportWorldTests: XCTestCase {
    func testErasingEndStoneDropsUnsupportedChorusAndKeepsAnAnchoredBranch() async throws {
        let endStone = try BlockCatalog.resolve("end_stone")
        let flower = try BlockCatalog.resolve("chorus_flower[age=4]")
        let root = BlockPosition(x: 4, y: 6, z: 4)
        let lateralRoot = BlockPosition(x: 15, y: 6, z: 4)
        let trunk = BlockPosition(x: 4, y: 7, z: 4)
        let tip = BlockPosition(x: 4, y: 8, z: 4)
        let lateralStem = BlockPosition(x: 15, y: 7, z: 4)
        let lateralFlower = BlockPosition(x: 15, y: 7, z: 3)
        let branch = BlockPosition(x: 16, y: 7, z: 4)
        let survivingStem = BlockPosition(x: 17, y: 7, z: 4)
        let survivingRoot = BlockPosition(x: 17, y: 6, z: 4)
        let anchored = try BlockCatalog.resolve("chorus_plant[down=true,west=true]")
        let before: [(BlockPosition, BlockState)] = [
            (root, endStone), (trunk, try BlockCatalog.resolve("chorus_plant[down=true,up=true]")), (tip, flower),
            (lateralRoot, endStone), (lateralStem, try BlockCatalog.resolve("chorus_plant[down=true,east=true,north=true]")), (lateralFlower, flower),
            (branch, try BlockCatalog.resolve("chorus_plant[east=true,west=true]")), (survivingStem, anchored), (survivingRoot, endStone),
        ]
        let after: [(BlockPosition, BlockState)] = [
            (root, .air), (trunk, .air), (tip, .air), (lateralRoot, .air), (lateralStem, .air), (lateralFlower, .air),
            (branch, try BlockCatalog.resolve("chorus_plant[east=true]")), (survivingStem, anchored), (survivingRoot, endStone),
        ]
        let exact = RegionEdit(selection: BlockSelection(root, lateralRoot), state: .air, cells: [root, lateralRoot])
        let erase = try exact.updatingConnections(true)
        for version in [3700, 3837, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let document = try await seed(fixture, blocks: before)
            let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
            let original = try Data(contentsOf: file)
            let exactPreview = try await document.prepareEdit([exact], label: "Exact erase")
            XCTAssertEqual(exactPreview.edit.command.changedBlocks, 2)
            let context = Set(before.map { $0.0.column })
            let preview = try await document.prepareEdit([erase], label: "Erase End Stone", context: context)
            XCTAssertEqual(preview.edit.command.changedBlocks, 7)
            for (point, state) in after {
                let section = try XCTUnwrap(preview.after[point.column]?.sections[0])
                XCTAssertEqual(section.state(point.x & 15, point.y, point.z), state)
            }
            _ = try await document.apply(preview.edit, id: UUID())
            let history = await document.history()
            XCTAssertEqual(history.entries.count, 1)
            XCTAssertEqual(try Data(contentsOf: file), original)

            _ = try await document.save()
            try WorldEditNBTCheck.verify(fixture, states: after, version: version)
            _ = try await document.undo(id: UUID())
            _ = try await document.save()
            try WorldEditNBTCheck.verify(fixture, states: before, version: version)
            _ = try await document.redo(id: UUID())
            _ = try await document.save()
            try WorldEditNBTCheck.verify(fixture, states: after, version: version)
        }
    }

    func testPaintChecksChorusSupportAndRespectsExplicitLinks() async throws {
        let first = BlockPosition(x: 5, y: 7, z: 4)
        let explicit = BlockPosition(x: 8, y: 7, z: 4)
        let unsupported = BlockPosition(x: 11, y: 7, z: 4)
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let endStone = try BlockCatalog.resolve("end_stone")
        let floor = BlockDirection.down.vector
        let document = try await seed(fixture, blocks: [(first + floor, endStone), (explicit + floor, endStone)])
        for name in ["chorus_plant", "chorus_flower[age=4]"] {
            do {
                _ = try await document.edit([paint(name, at: unsupported)], label: "Unsupported Chorus", id: UUID())
                XCTFail("Paint accepted a plant without support")
            } catch { XCTAssertTrue(error.localizedDescription.contains("known support"), error.localizedDescription) }
        }
        let unchanged = await document.status()
        XCTAssertFalse(unchanged.isDirty)
        XCTAssertFalse(unchanged.canUndo)
        _ = try await document.edit([paint("chorus_plant", at: first)], label: "Paint Chorus", id: UUID())
        _ = try await document.edit([paint("chorus_plant[down=false]", at: explicit)], label: "Paint exact link", id: UUID())
        _ = try await document.save()
        try WorldEditNBTCheck.verify(
            fixture,
            states: [
                (first, BlockCatalog.resolve("chorus_plant[down=true]")), (explicit, BlockCatalog.resolve("chorus_plant[down=false]")), (unsupported, .air),
            ],
            version: 3955)
    }

    private func paint(_ name: String, at point: BlockPosition) throws -> RegionEdit {
        let choice = try SurfacePlacement.choice(name)
        return try RegionEdit(selection: BlockSelection(point, point), state: choice.state, pattern: BlockPattern(choice), cells: [point])
            .updatingConnections(true)
    }

    private func seed(_ fixture: SaveWorldFixture, blocks: [(BlockPosition, BlockState)]) async throws -> WorldDocument {
        let writer = fixture.document()
        let edge = max(12, blocks.map { $0.0.x }.max() ?? 0) + 2
        let space = BlockSelection(BlockPosition(x: 3, y: 5, z: 2), BlockPosition(x: edge, y: 9, z: 6))
        let clear = RegionEdit(selection: space, state: .air)
        let fill = blocks.map { point, state in RegionEdit(selection: BlockSelection(point, point), state: state) }
        _ = try await writer.edit([clear] + fill, label: "Prepare Chorus fixture", id: UUID())
        _ = try await writer.save()
        return fixture.document()
    }
}
