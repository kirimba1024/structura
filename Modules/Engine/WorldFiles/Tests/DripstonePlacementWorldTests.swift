import Formats
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Document

final class DripstonePlacementWorldTests: XCTestCase {
    func testExtendingAndPruningDripstoneReshapesAcrossASectionAndSavesWater() async throws {
        let root = BlockPosition(x: 6, y: 13, z: 6)
        let base = root + SIMD3(0, 1, 0)
        let neck = root + SIMD3(0, 2, 0)
        let tip = root + SIMD3(0, 3, 0)
        let extensionPoint = root + SIMD3(0, 4, 0)
        let water = try BlockCatalog.resolve("water")
        let before: [(BlockPosition, BlockState)] = [
            (root, try BlockCatalog.resolve("stone")), (base, try dripstone(.up, "base")), (neck, try dripstone(.up, "frustum")),
            (tip, try dripstone(.up, "tip", wet: true)), (extensionPoint, water), (extensionPoint + BlockDirection.up.vector, .air),
        ]
        let extended: [(BlockPosition, BlockState)] = [
            before[0], before[1], (neck, try dripstone(.up, "middle")), (tip, try dripstone(.up, "frustum", wet: true)),
            (extensionPoint, try dripstone(.up, "tip", wet: true)), before[5],
        ]
        let paint = try edit(SurfacePlacement.choice("pointed_dripstone"), at: extensionPoint)
        let erase = edit(.init(state: .air, retainsWater: true), at: extensionPoint)
        for version in [3700, 3837, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let document = try await seed(fixture, blocks: before)
            let region = fixture.world.appendingPathComponent("region/r.0.0.mca")
            let original = try Data(contentsOf: region)
            let exact = try await document.prepareEdit([paint], label: "Exact extension")
            XCTAssertEqual(exact.edit.command.changedBlocks, 1)
            let preview = try await document.prepareEdit([paint.updatingConnections(true)], label: "Extend dripstone", context: [root.column])
            XCTAssertEqual(preview.edit.command.changedBlocks, 3)
            for (point, expected) in extended {
                XCTAssertEqual(preview.after[point.column]?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15), expected)
            }
            _ = try await document.apply(preview.edit, id: UUID())
            let history = await document.history()
            XCTAssertEqual(history.entries.count, 1)
            XCTAssertEqual(try Data(contentsOf: region), original)
            _ = try await document.save()
            try WorldEditNBTCheck.verify(fixture, states: extended, version: version)
            _ = try await document.undo(id: UUID())
            _ = try await document.save()
            try WorldEditNBTCheck.verify(fixture, states: before, version: version)
            _ = try await document.redo(id: UUID())
            _ = try await document.edit([erase.updatingConnections(true)], label: "Prune dripstone", id: UUID())
            _ = try await document.save()
            try WorldEditNBTCheck.verify(fixture, states: before, version: version)
        }
    }

    func testErasingCeilingDetachesTheMergedStalactiteAndKeepsTheOtherTip() async throws {
        let bottom = BlockPosition(x: 8, y: 13, z: 6)
        let rising = bottom + SIMD3(0, 1, 0)
        let falling = bottom + SIMD3(0, 2, 0)
        let hanging = bottom + SIMD3(0, 3, 0)
        let roof = bottom + SIMD3(0, 4, 0)
        let stone = try BlockCatalog.resolve("stone")
        let water = try BlockCatalog.resolve("water")
        let up = try dripstone(.up, "tip")
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let document = try await seed(
            fixture, blocks: [(bottom, stone), (rising, up), (falling, water), (hanging, try dripstone(.down, "tip")), (roof, stone)])
        let paint = try edit(SurfacePlacement.choice("pointed_dripstone[vertical_direction=down]"), at: falling).updatingConnections(true)
        _ = try await document.edit([paint], label: "Merge tips", id: UUID())
        _ = try await document.save()
        let merged: [(BlockPosition, BlockState)] = [
            (rising, try dripstone(.up, "tip_merge")), (falling, try dripstone(.down, "tip_merge", wet: true)),
            (hanging, try dripstone(.down, "frustum")), (roof, stone),
        ]
        try WorldEditNBTCheck.verify(fixture, states: merged, version: 3955)
        let erase = try edit(.init(state: .air, retainsWater: true), at: roof).updatingConnections(true)
        let preview = try await document.prepareEdit([erase], label: "Erase roof")
        XCTAssertEqual(preview.edit.command.changedBlocks, 4)
        _ = try await document.apply(preview.edit, id: UUID())
        let detached: [(BlockPosition, BlockState)] = [(rising, up), (falling, water), (hanging, .air), (roof, .air)]
        _ = try await document.save()
        try WorldEditNBTCheck.verify(fixture, states: detached, version: 3955)
        _ = try await document.undo(id: UUID())
        _ = try await document.save()
        try WorldEditNBTCheck.verify(fixture, states: merged, version: 3955)
        _ = try await document.redo(id: UUID())
        _ = try await document.save()
        try WorldEditNBTCheck.verify(fixture, states: detached, version: 3955)
    }

    func testPaintRequiresTheSelectedSupportFaceAndKeepsExplicitThickness() async throws {
        let open = BlockPosition(x: 6, y: 7, z: 6)
        let supported = BlockPosition(x: 8, y: 7, z: 6)
        let below = BlockDirection.down.vector
        let stone = try BlockCatalog.resolve("stone")
        let top = try BlockCatalog.resolve("stone_slab[type=top]")
        let bottom = try BlockCatalog.resolve("stone_slab[type=bottom]")
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let document = try await seed(
            fixture, blocks: [(open, .air), (open + below, bottom), (open + BlockDirection.up.vector, stone), (supported, .air), (supported + below, top)])
        let choice = try SurfacePlacement.choice("pointed_dripstone[vertical_direction=up,thickness=middle]")
        do {
            _ = try await document.edit([edit(choice, at: open).updatingConnections(true)], label: "Unsupported dripstone", id: UUID())
            XCTFail("Paint accepted a dripstone on a non-sturdy face")
        } catch { XCTAssertTrue(error.localizedDescription.contains("known support"), error.localizedDescription) }
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        _ = try await document.edit([edit(choice, at: supported).updatingConnections(true)], label: "Paint exact thickness", id: UUID())
        _ = try await document.save()
        try WorldEditNBTCheck.verify(fixture, states: [(open, .air), (supported, try dripstone(.up, "middle"))], version: 3955)
    }

    private func dripstone(_ direction: BlockDirection, _ thickness: String, wet: Bool = false) throws -> BlockState {
        try BlockCatalog.resolve("pointed_dripstone[vertical_direction=\(direction.rawValue),thickness=\(thickness),waterlogged=\(wet)]")
    }

    private func edit(_ choice: BlockPattern.Entry, at point: BlockPosition) -> RegionEdit {
        RegionEdit(selection: BlockSelection(point, point), state: choice.state, pattern: BlockPattern(choice), cells: [point])
    }

    private func seed(_ fixture: SaveWorldFixture, blocks: [(BlockPosition, BlockState)]) async throws -> WorldDocument {
        let writer = fixture.document()
        let exact = blocks.map { point, state in RegionEdit(selection: BlockSelection(point, point), state: state) }
        _ = try await writer.edit(exact, label: "Prepare dripstone fixture", id: UUID())
        _ = try await writer.save()
        return fixture.document()
    }
}
