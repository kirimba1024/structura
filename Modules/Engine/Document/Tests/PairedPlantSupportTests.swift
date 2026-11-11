import Formats
import Voxel
import WorldModel
import XCTest

@testable import Document

final class PairedPlantSupportTests: XCTestCase {
    private let root = BlockPosition(x: 15, y: 15, z: 15)

    func testGroundPairsAndEveryPitcherCropAgeLoseTheirSoilWithOneUndoAcrossSchemas() async throws {
        let ground = ["sunflower", "lilac", "rose_bush", "peony", "tall_grass", "large_fern", "pitcher_plant"]
        for version in [3700, 3837, 3955] {
            for (name, age) in ground.map({ ($0, -1) }) + (0...4).map({ ("pitcher_crop", $0) }) {
                let paired = age == -1 || age >= 3
                let suffix = age == -1 ? "half=lower" : "age=\(age),half=lower"
                var values = [root: try BlockCatalog.resolve(name + "[" + suffix + "]")]
                if paired {
                    values[root + SIMD3(0, 1, 0)] = try BlockCatalog.resolve(name + "[" + suffix.replacingOccurrences(of: "lower", with: "upper") + "]")
                }
                let soil = root + SIMD3(0, -1, 0)
                values[soil] = try BlockCatalog.resolve(age == -1 ? "dirt" : "farmland")
                let source = column(values, version: version)
                let document = document(source)
                let prepared = try await document.prepareEdit([stroke(soil, .air)], label: "Erase soil", context: [root.column])
                XCTAssertEqual(prepared.edit.command.changedBlocks, paired ? 3 : 2)
                XCTAssertEqual(state(root, in: prepared.after[root.column]), .air)
                if paired { XCTAssertEqual(state(root + SIMD3(0, 1, 0), in: prepared.after[root.column]), .air) }
                _ = try await document.apply(prepared.edit, id: UUID())
                _ = try await document.undo(id: UUID())
                let undone = await document.snapshot()
                XCTAssertEqual(undone.column(source).sections, source.sections)
                _ = try await document.redo(id: UUID())
                let redone = await document.snapshot()
                XCTAssertEqual(state(root, in: redone.column(source)), .air)
                let history = await document.history()
                XCTAssertEqual(history.entries.count, 1)
            }
        }
    }

    func testProtectedUpperHalfRejectsTheWholeSoilStroke() async throws {
        let upper = root + SIMD3(0, 1, 0)
        let soil = root + SIMD3(0, -1, 0)
        var source = column([
            root: try BlockCatalog.resolve("sunflower[half=lower]"), upper: try BlockCatalog.resolve("sunflower[half=upper]"),
            soil: try BlockCatalog.resolve("dirt"),
        ])
        source.blockEntities = [BlockEntity(position: upper, data: .compound(["id": .string("example:foreign"), "Value": .long(42)]))]
        let document = document(source)
        do {
            _ = try await document.edit([stroke(soil, .air)], label: "Erase soil", id: UUID())
            XCTFail("Removed a protected upper half")
        } catch { XCTAssertTrue(error.localizedDescription.contains("protected block data")) }
        let snapshot = await document.snapshot()
        XCTAssertEqual(snapshot.column(source), source)
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
    }

    func testChangingTheCeilingDoesNotRemoveAnUnrelatedGroundPlant() async throws {
        let plant = try BlockCatalog.resolve("wheat")
        let above = root + SIMD3(0, 1, 0)
        let source = column([root: plant, root + SIMD3(0, -1, 0): try BlockCatalog.resolve("stone")])
        let document = document(source)
        let prepared = try await document.prepareEdit([stroke(above, try BlockCatalog.resolve("dirt"))], label: "Paint ceiling", context: [root.column])
        XCTAssertEqual(prepared.edit.command.changedBlocks, 1)
        XCTAssertEqual(state(root, in: prepared.after[root.column]), plant)
    }

    func testRemovingAWaterloggedPropagulesSupportRetainsItsWaterInTheSameUndo() async throws {
        let leaves = root + SIMD3(0, 1, 0)
        let source = column([
            root: try BlockCatalog.resolve("mangrove_propagule[hanging=true,waterlogged=true,age=4]"),
            leaves: try BlockCatalog.resolve("mangrove_leaves"),
        ])
        let document = document(source)
        let prepared = try await document.prepareEdit([stroke(leaves, .air)], label: "Erase leaves", context: [root.column])
        XCTAssertEqual(state(root, in: prepared.after[root.column]), try BlockCatalog.resolve("water"))
        _ = try await document.apply(prepared.edit, id: UUID())
        _ = try await document.undo(id: UUID())
        let undone = await document.snapshot()
        XCTAssertEqual(undone.column(source).sections, source.sections)
    }

    func testMangroveUsesClayOrGroundAndItsHangingFormUsesOnlyMangroveLeaves() async throws {
        for version in [3700, 3837, 3955] {
            for support in ["clay", "dirt", "farmland", "stone", "oak_leaves", "mangrove_leaves"] {
                for hanging in [false, true] {
                    let plant = try BlockCatalog.resolve("mangrove_propagule[hanging=\(hanging),age=4]")
                    let anchor = root + SIMD3(0, hanging ? 1 : -1, 0)
                    let source = column([anchor: try BlockCatalog.resolve(support)], version: version)
                    let document = document(source)
                    let valid = hanging ? support == "mangrove_leaves" : ["clay", "dirt", "farmland"].contains(support)
                    do {
                        let prepared = try await document.prepareEdit([stroke(root, plant)], label: "Paint propagule", context: [root.column])
                        XCTAssertTrue(valid, "Accepted \(support), hanging=\(hanging)")
                        XCTAssertEqual(state(root, in: prepared.after[root.column]), plant)
                    } catch { XCTAssertFalse(valid, error.localizedDescription) }
                }
            }
            let leaves = root + SIMD3(0, 1, 0)
            let source = column(
                [
                    root: try BlockCatalog.resolve("mangrove_propagule[hanging=true,age=4]"),
                    leaves: try BlockCatalog.resolve("mangrove_leaves"),
                ], version: version)
            let document = document(source)
            let prepared = try await document.prepareEdit([stroke(leaves, .air)], label: "Erase leaves", context: [root.column])
            XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
            XCTAssertEqual(state(root, in: prepared.after[root.column]), .air)
        }
    }

    private func stroke(_ point: BlockPosition, _ target: BlockState) -> RegionEdit {
        var edit = RegionEdit(selection: BlockSelection(point, point), state: target, cells: [point])
        edit.updatesConnections = true
        return edit
    }

    private func state(_ point: BlockPosition, in column: ChunkColumn?) -> BlockState? {
        column?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15)
    }

    private func column(_ values: [BlockPosition: BlockState], version: Int = 3955) -> ChunkColumn {
        var sections: [Int: SectionPage] = [:]
        for (y, points) in Dictionary(grouping: values.keys, by: \.section) {
            var palette = [BlockState.air]
            var indices = [UInt16](repeating: 0, count: 4096)
            for point in points {
                palette.append(values[point]!)
                indices[point.index] = UInt16(palette.count - 1)
            }
            sections[y] = SectionPage(y: y, palette: palette, indices: indices)
        }
        return ChunkColumn(address: root.column, dataVersion: version, sections: sections, sourceBytes: 0, fingerprint: 0)
    }

    private func document(_ column: ChunkColumn) -> WorldDocument {
        WorldDocument(world: URL(fileURLWithPath: "/paired-plant-support/" + UUID().uuidString)) { address in
            address == column.address ? DocumentSource(column: column, digest: Data([1])) : nil
        }
    }
}
