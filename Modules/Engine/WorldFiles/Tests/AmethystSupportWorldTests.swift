import Formats
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Document

final class AmethystSupportWorldTests: XCTestCase {
    func testErasingAmethystSupportsPreservesWaterAcrossAllStagesAndFaces() async throws {
        let names = ["small_amethyst_bud", "medium_amethyst_bud", "large_amethyst_bud", "amethyst_cluster"]
        let faces: [(BlockDirection, Int, Int)] = [(.down, 6, 4), (.up, 9, 4), (.north, 6, 8), (.south, 9, 8), (.west, 12, 4), (.east, 16, 8)]
        let stone = try BlockCatalog.resolve("stone")
        let upperSlab = try BlockCatalog.resolve("stone_slab[type=top]")
        let lowerSlab = try BlockCatalog.resolve("stone_slab[type=bottom]")
        let water = try BlockCatalog.resolve("water")
        var before: [(BlockPosition, BlockState)] = []
        var after: [(BlockPosition, BlockState)] = []
        var cut = Set<BlockPosition>()
        for (stage, name) in names.enumerated() {
            for (index, entry) in faces.enumerated() {
                let (face, x, z) = entry
                let point = BlockPosition(x: x, y: 4 + stage * 3, z: z)
                let anchor = point + face.opposite.vector
                let wet = !(stage + index).isMultiple(of: 2)
                var properties = ["waterlogged": String(wet)]
                if stage != 0 || face != .up { properties["facing"] = face.rawValue }
                let crystal = BlockState(name: "minecraft:\(name)", properties: properties)
                let support: BlockState
                switch face {
                case .up: support = upperSlab
                case .down: support = lowerSlab
                default: support = stone
                }
                before += [(anchor, support), (point, crystal)]
                after += [(anchor, .air), (point, wet ? water : .air)]
                cut.insert(anchor)
            }
        }
        for (z, name) in [(11, "amethyst_block"), (13, "budding_amethyst")] {
            let point = BlockPosition(x: 12, y: 7, z: z)
            let anchor = point + BlockDirection.down.vector
            let state = try BlockCatalog.resolve(name)
            before += [(anchor, stone), (point, state)]
            after += [(anchor, .air), (point, state)]
            cut.insert(anchor)
        }
        let selection = BlockSelection(BlockPosition(x: 6, y: 3, z: 4), BlockPosition(x: 15, y: 14, z: 13))
        let exact = RegionEdit(selection: selection, state: .air, cells: cut)
        let erase = try exact.updatingConnections(true)
        for version in [3700, 3837, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let document = try await seed(fixture, states: before)
            let region = fixture.world.appendingPathComponent("region/r.0.0.mca")
            let original = try Data(contentsOf: region)
            let exactPreview = try await document.prepareEdit([exact], label: "Exact erase")
            XCTAssertEqual(exactPreview.edit.command.changedBlocks, 26)
            let preview = try await document.prepareEdit(
                [erase], label: "Erase amethyst supports", context: [SaveWorldFixture.first, SaveWorldFixture.neighbor])
            XCTAssertEqual(preview.edit.command.changedBlocks, 50)
            for (point, expected) in after {
                let section = try XCTUnwrap(preview.after[point.column]?.sections[point.section])
                XCTAssertEqual(section.state(point.x & 15, point.y & 15, point.z & 15), expected)
            }
            _ = try await document.apply(preview.edit, id: UUID())
            let history = await document.history()
            XCTAssertEqual(history.entries.count, 1)
            XCTAssertEqual(try Data(contentsOf: region), original)
            for step in 0..<3 {
                if step == 1 { _ = try await document.undo(id: UUID()) }
                if step == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                try WorldEditNBTCheck.verify(fixture, states: step == 1 ? before : after, version: version)
            }
        }
    }

    func testPaintingAmethystChecksTheActualFacingAndKeepsExplicitProperties() async throws {
        let floor = BlockPosition(x: 6, y: 8, z: 6)
        let ceiling = BlockPosition(x: 8, y: 8, z: 6)
        let wall = BlockPosition(x: 11, y: 8, z: 6)
        let wrong = BlockPosition(x: 14, y: 8, z: 6)
        let up = BlockDirection.up.vector
        let down = BlockDirection.down.vector
        let west = BlockDirection.west.vector
        let stone = try BlockCatalog.resolve("stone")
        let slab = try BlockCatalog.resolve("stone_slab[type=bottom]")
        let water = try BlockCatalog.resolve("water")
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let document = try await seed(
            fixture,
            states: [
                (floor, .air), (floor + down, slab), (ceiling, water), (ceiling + up, slab), (wall, water), (wall + west, stone),
                (wrong, .air), (wrong + west, .air), (wrong + up, stone),
            ])
        let floorChoice = try SurfacePlacement.choice("amethyst_cluster", on: .init(normal: .up))
        let ceilingChoice = try SurfacePlacement.choice("medium_amethyst_bud", on: .init(normal: .down))
        let explicit = try SurfacePlacement.choice("large_amethyst_bud[facing=east,waterlogged=false]", on: .init(normal: .down))
        for (point, choice) in [(floor, floorChoice), (wrong, explicit)] {
            do {
                _ = try await document.edit([paint(choice, at: point)], label: "Paint without the selected support face", id: UUID())
                XCTFail("Paint accepted a crystal without the required face")
            } catch { XCTAssertTrue(error.localizedDescription.contains("known support"), error.localizedDescription) }
        }
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        _ = try await document.edit([paint(ceilingChoice, at: ceiling)], label: "Paint ceiling bud", id: UUID())
        _ = try await document.edit([paint(explicit, at: wall)], label: "Paint the chosen bud state", id: UUID())
        _ = try await document.save()
        try WorldEditNBTCheck.verify(
            fixture,
            states: [
                (floor, .air), (wrong, .air), (ceiling, try BlockCatalog.resolve("medium_amethyst_bud[facing=down,waterlogged=true]")),
                (wall, try BlockCatalog.resolve("large_amethyst_bud[facing=east,waterlogged=false]")),
            ],
            version: 3955)
    }

    private func paint(_ choice: BlockPattern.Entry, at point: BlockPosition) throws -> RegionEdit {
        try RegionEdit(selection: BlockSelection(point, point), state: choice.state, pattern: BlockPattern(choice), cells: [point])
            .updatingConnections(true)
    }

    private func seed(_ fixture: SaveWorldFixture, states: [(BlockPosition, BlockState)]) async throws -> WorldDocument {
        let writer = fixture.document()
        let edits = states.map { point, state in RegionEdit(selection: BlockSelection(point, point), state: state) }
        _ = try await writer.edit(edits, label: "Prepare amethyst fixture", id: UUID())
        _ = try await writer.save()
        return fixture.document()
    }
}
