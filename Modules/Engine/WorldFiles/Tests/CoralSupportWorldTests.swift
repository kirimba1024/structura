import Formats
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Document

final class CoralSupportWorldTests: XCTestCase {
    func testErasingCoralSupportsAcrossAChunkBoundaryKeepsWaterAndCoralBlocksThroughHistory() async throws {
        let stone = try BlockCatalog.resolve("stone")
        let slab = try BlockCatalog.resolve("stone_slab[type=top]")
        let water = try BlockCatalog.resolve("water")
        let below = BlockDirection.down.vector
        let west = BlockDirection.west.vector
        var before: [(BlockPosition, BlockState)] = []
        var after: [(BlockPosition, BlockState)] = []
        var cut = Set<BlockPosition>()
        for (familyIndex, family) in ["tube", "brain", "bubble", "fire", "horn"].enumerated() {
            for (variant, prefix) in ["", "dead_"].enumerated() {
                let z = 3 + familyIndex * 2 + variant
                let material = "\(prefix)\(family)_coral"
                let wet = variant == 0
                let plant = BlockPosition(x: 6, y: 8, z: z)
                let fan = BlockPosition(x: 9, y: 8, z: z)
                let wall = BlockPosition(x: 16, y: 8, z: z)
                let cube = BlockPosition(x: 12, y: 8, z: z)
                let supports = [(plant + below, stone), (fan + below, slab), (wall + west, stone), (cube + below, stone)]
                before += supports
                after += supports.map { ($0.0, .air) }
                cut.formUnion(supports.map { $0.0 })
                let full = try BlockCatalog.resolve(material + "_block")
                before += [
                    (plant, try BlockCatalog.resolve(material + "[waterlogged=\(wet)]")),
                    (fan, try BlockCatalog.resolve(material + "_fan[waterlogged=\(!wet)]")),
                    (wall, try BlockCatalog.resolve(material + "_wall_fan[facing=east,waterlogged=\(wet)]")),
                    (cube, full),
                ]
                after += [(plant, wet ? water : .air), (fan, wet ? .air : water), (wall, wet ? water : .air), (cube, full)]
            }
        }
        let selection = BlockSelection(BlockPosition(x: 6, y: 7, z: 3), BlockPosition(x: 15, y: 8, z: 12))
        let exact = RegionEdit(selection: selection, state: .air, cells: cut)
        let erase = try exact.updatingConnections(true)
        for version in [3700, 3837, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let document = try await seed(fixture, states: before)
            let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
            let original = try Data(contentsOf: file)
            let exactPreview = try await document.prepareEdit([exact], label: "Exact erase")
            XCTAssertEqual(exactPreview.edit.command.changedBlocks, 40)
            let preview = try await document.prepareEdit(
                [erase], label: "Erase coral supports", context: [SaveWorldFixture.first, SaveWorldFixture.neighbor])
            XCTAssertEqual(preview.edit.command.changedBlocks, 70)
            for (point, expected) in after {
                let section = try XCTUnwrap(preview.after[point.column]?.sections[point.section])
                XCTAssertEqual(section.state(point.x & 15, point.y & 15, point.z & 15), expected)
            }
            _ = try await document.apply(preview.edit, id: UUID())
            let history = await document.history()
            XCTAssertEqual(history.entries.count, 1)
            XCTAssertEqual(try Data(contentsOf: file), original)
            for step in 0..<3 {
                if step == 1 { _ = try await document.undo(id: UUID()) }
                if step == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                try WorldEditNBTCheck.verify(fixture, states: step == 1 ? before : after, version: version)
            }
        }
    }

    func testPaintRequiresTheSelectedFaceAndEraseIgnoresTheFrontOfAWallFan() async throws {
        let floor = BlockPosition(x: 6, y: 8, z: 6)
        let wrong = BlockPosition(x: 10, y: 8, z: 6)
        let wall = BlockPosition(x: 16, y: 8, z: 6)
        let east = BlockDirection.east.vector
        let west = BlockDirection.west.vector
        let front = wall + east
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let stone = try BlockCatalog.resolve("stone")
        let fence = try BlockCatalog.resolve("oak_fence")
        let water = try BlockCatalog.resolve("water")
        let document = try await seed(
            fixture,
            states: [
                (floor, .air), (floor + BlockDirection.down.vector, fence), (wrong, .air), (wrong + west, .air), (wrong + east, stone),
                (wall, water), (wall + west, stone), (front, stone),
            ])
        let fan = try SurfacePlacement.choice("brain_coral_fan")
        let wallFan = try SurfacePlacement.choice("horn_coral_wall_fan", on: .init(normal: .east))
        for (point, choice) in [(floor, fan), (wrong, wallFan)] {
            do {
                _ = try await document.edit([paint(choice, at: point)], label: "Paint without a sturdy face", id: UUID())
                XCTFail("Paint accepted coral without a sturdy face")
            } catch { XCTAssertTrue(error.localizedDescription.contains("known support"), error.localizedDescription) }
        }
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        _ = try await document.edit([paint(wallFan, at: wall)], label: "Paint wall fan", id: UUID())
        let erase = try RegionEdit(selection: BlockSelection(front, front), state: .air, cells: [front]).updatingConnections(true)
        let preview = try await document.prepareEdit([erase], label: "Erase in front of wall fan")
        XCTAssertEqual(preview.edit.command.changedBlocks, 1)
        _ = try await document.apply(preview.edit, id: UUID())
        _ = try await document.save()
        let expected = try BlockCatalog.resolve("horn_coral_wall_fan[facing=east,waterlogged=true]")
        try WorldEditNBTCheck.verify(fixture, states: [(wall, expected), (wall + west, stone), (front, .air)], version: 3955)
    }

    private func paint(_ choice: BlockPattern.Entry, at point: BlockPosition) throws -> RegionEdit {
        try RegionEdit(selection: BlockSelection(point, point), state: choice.state, pattern: BlockPattern(choice), cells: [point])
            .updatingConnections(true)
    }

    private func seed(_ fixture: SaveWorldFixture, states: [(BlockPosition, BlockState)]) async throws -> WorldDocument {
        let writer = fixture.document()
        let exact = states.map { point, state in RegionEdit(selection: BlockSelection(point, point), state: state) }
        _ = try await writer.edit(exact, label: "Prepare coral fixture", id: UUID())
        _ = try await writer.save()
        return fixture.document()
    }
}
