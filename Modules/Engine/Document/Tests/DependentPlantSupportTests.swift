import Formats
import Voxel
import WorldModel
import XCTest

@testable import Document

final class DependentPlantSupportTests: XCTestCase {
    private let root = BlockPosition(x: 15, y: 16, z: 15)

    func testRemovingFruitDetachesTheStemAcrossChunkBoundariesAndSchemas() async throws {
        for version in [3700, 3837, 3955] {
            for (fruit, stem) in [("pumpkin", "pumpkin_stem"), ("melon", "melon_stem")] {
                for side in BlockDirection.horizontal {
                    let attached = try BlockCatalog.resolve("attached_" + stem + "[facing=" + side.rawValue + "]")
                    let point = root + side.vector
                    let sources = try columns(
                        [root: attached, point: BlockCatalog.resolve(fruit), root + SIMD3(0, -1, 0): BlockCatalog.resolve("farmland")], version: version)
                    let document = document(sources, version: version)
                    let prepared = try await document.prepareEdit([stroke(point, .air)], label: "Harvest fruit", context: Set(sources.keys))
                    XCTAssertEqual(state(root, in: prepared.after), try BlockCatalog.resolve(stem + "[age=7]"))
                    XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
                    _ = try await document.apply(prepared.edit, id: UUID())
                    _ = try await document.undo(id: UUID())
                    let restored = try await document.column(root.column)
                    XCTAssertEqual(state(root, in: restored), attached)
                    _ = try await document.redo(id: UUID())
                    let redone = try await document.column(root.column)
                    XCTAssertEqual(state(root, in: redone), try BlockCatalog.resolve(stem + "[age=7]"))
                }
            }
        }
    }

    func testRemovingDiagonalWaterRemovesTheWholeCaneStackWithOneUndo() async throws {
        for version in [3700, 3837, 3955] {
            let water = root + SIMD3(1, -1, 0)
            let points = (0...2).map { root + SIMD3(0, $0, 0) }
            var values = try Dictionary(uniqueKeysWithValues: points.map { ($0, try BlockCatalog.resolve("sugar_cane")) })
            values[water] = try BlockCatalog.resolve("water")
            values[root + SIMD3(0, -1, 0)] = try BlockCatalog.resolve("sand")
            let sources = try columns(values, version: version)
            let document = document(sources, version: version)
            let prepared = try await document.prepareEdit([stroke(water, .air)], label: "Remove water", context: Set(sources.keys))
            XCTAssertEqual(prepared.edit.command.changedBlocks, 4)
            for point in points { XCTAssertTrue(state(point, in: prepared.after)?.isAir == true) }
            _ = try await document.apply(prepared.edit, id: UUID())
            _ = try await document.undo(id: UUID())
            let restored = try await document.column(root.column)
            for point in points { XCTAssertEqual(state(point, in: restored), try BlockCatalog.resolve("sugar_cane")) }
        }
    }

    func testAPlantIsRevisitedWhenAnotherChangedCellRemovesItsSupportLater() async throws {
        let root = BlockPosition(x: 16, y: 16, z: 15)
        let upper = root + SIMD3(0, 1, 0)
        let soil = root + SIMD3(0, -1, 0)
        let side = root + SIMD3(-1, 0, 0)
        let sources = try columns([
            root: BlockCatalog.resolve("sugar_cane"), upper: BlockCatalog.resolve("sugar_cane"), soil: BlockCatalog.resolve("sand"),
            side: BlockCatalog.resolve("stone"), soil + SIMD3(1, 0, 0): BlockCatalog.resolve("water"),
        ])
        let document = document(sources)
        var edit = RegionEdit(selection: BlockSelection(soil, side), state: .air, cells: [soil, side])
        edit.updatesConnections = true
        let prepared = try await document.prepareEdit([edit], label: "Remove support", context: Set(sources.keys))
        XCTAssertTrue(state(root, in: prepared.after)?.isAir == true)
        XCTAssertTrue(state(upper, in: prepared.after)?.isAir == true)
    }

    func testSolidSidesAndLiquidAboveBreakCactusButGlassAndWaterDiffer() async throws {
        for (neighbour, offset, removed) in [
            ("stone", SIMD3(1, 0, 0), true), ("glass", SIMD3(1, 0, 0), true), ("water", SIMD3(1, 0, 0), false), ("lava", SIMD3(1, 0, 0), true),
            ("water", SIMD3(0, 1, 0), true),
        ] {
            let sources = try columns([root: BlockCatalog.resolve("cactus"), root + SIMD3(0, -1, 0): BlockCatalog.resolve("sand")])
            let document = document(sources)
            let prepared = try await document.prepareEdit(
                [stroke(root + offset, BlockCatalog.resolve(neighbour))], label: "Change cactus neighbour", context: Set(sources.keys))
            XCTAssertEqual(state(root, in: prepared.after)?.isAir, removed, neighbour)
        }
    }

    func testAquaticPairsAndKelpKeepWaterAfterLosingTheirFloor() async throws {
        for plant in ["tall_seagrass", "kelp"] {
            let upper = root + SIMD3(0, 1, 0)
            let lowerState = try BlockCatalog.resolve(plant == "kelp" ? "kelp_plant" : "tall_seagrass[half=lower]")
            let upperState = try BlockCatalog.resolve(plant == "kelp" ? "kelp[age=25]" : "tall_seagrass[half=upper]")
            let sources = try columns([root: lowerState, upper: upperState, root + SIMD3(0, -1, 0): BlockCatalog.resolve("stone")])
            let document = document(sources)
            let prepared = try await document.prepareEdit([stroke(root + SIMD3(0, -1, 0), .air)], label: "Remove floor", context: Set(sources.keys))
            for point in [root, upper] { XCTAssertEqual(state(point, in: prepared.after), try BlockCatalog.resolve("water")) }
            _ = try await document.apply(prepared.edit, id: UUID())
            _ = try await document.undo(id: UUID())
            let restored = try await document.column(root.column)
            XCTAssertEqual(state(root, in: restored), lowerState)
            XCTAssertEqual(state(upper, in: restored), upperState)
        }
    }

    func testMushroomsFungiAndAttachmentsLoseTheRelevantSupport() async throws {
        for (plant, soil, offset) in [
            ("red_mushroom", "mycelium", SIMD3(0, -1, 0)), ("warped_fungus", "warped_nylium", SIMD3(0, -1, 0)),
            ("torch", "stone", SIMD3(0, -1, 0)), ("wall_torch[facing=west]", "stone", SIMD3(1, 0, 0)),
            ("lantern[hanging=true]", "stone", SIMD3(0, 1, 0)), ("hanging_roots", "dirt", SIMD3(0, 1, 0)),
        ] {
            let sources = try columns([root: BlockCatalog.resolve(plant), root + offset: BlockCatalog.resolve(soil)])
            let document = document(sources)
            let prepared = try await document.prepareEdit([stroke(root + offset, .air)], label: "Remove support", context: Set(sources.keys))
            XCTAssertTrue(state(root, in: prepared.after)?.isAir == true, plant)
            XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
        }
    }

    func testUnknownOrProtectedSupportRejectsTheWholeStrokeWithoutHistory() async throws {
        let support = root + SIMD3(1, 0, 0)
        for protected in [false, true] {
            var sources = try columns([root: BlockCatalog.resolve("wall_torch[facing=west]"), support: BlockCatalog.resolve("stone")])
            if protected {
                sources[root.column]?.blockEntities = [BlockEntity(position: root, data: .compound(["id": .string("example:protected"), "Keep": .long(42)]))]
            }
            let document = document(sources, unavailable: protected ? nil : support.column)
            do {
                let edit = try protected ? stroke(support, .air) : stroke(root, BlockCatalog.resolve("soul_wall_torch[facing=west]"))
                _ = try await document.edit([edit], label: "Remove support", id: UUID())
                XCTFail("Accepted unavailable or protected support")
            } catch {}
            let status = await document.status()
            XCTAssertEqual(status.revision, 0)
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(status.canUndo)
        }
    }

    func testMultifaceRemovalKeepsTheOtherFaceAndWaterUntilItsLastSupportIsRemoved() async throws {
        let east = root + SIMD3(1, 0, 0)
        let ceiling = root + SIMD3(0, 1, 0)
        let plant = try BlockCatalog.resolve("glow_lichen[east=true,up=true,waterlogged=true]")
        let sources = try columns([root: plant, east: BlockCatalog.resolve("stone"), ceiling: BlockCatalog.resolve("stone")])
        let document = document(sources)
        _ = try await document.edit([stroke(east, .air)], label: "Remove one face", id: UUID())
        let partial = try await document.column(root.column)
        XCTAssertEqual(state(root, in: partial)?.properties["east"], "false")
        XCTAssertEqual(state(root, in: partial)?.properties["up"], "true")
        XCTAssertEqual(state(root, in: partial)?.properties["waterlogged"], "true")
        _ = try await document.edit([stroke(ceiling, .air)], label: "Remove last face", id: UUID())
        let removed = try await document.column(root.column)
        XCTAssertEqual(state(root, in: removed), try BlockCatalog.resolve("water"))
        _ = try await document.undo(id: UUID())
        let restored = try await document.column(root.column)
        XCTAssertEqual(state(root, in: restored), state(root, in: partial))
    }

    func testVinesInheritTheirFaceFromTheVineAboveAndFallAsOneChain() async throws {
        let upper = root + SIMD3(0, 1, 0)
        let support = upper + SIMD3(1, 0, 0)
        let plant = try BlockCatalog.resolve("vine[east=true]")
        let sources = try columns([root: plant, upper: plant, support: BlockCatalog.resolve("stone")])
        let document = document(sources)
        let prepared = try await document.prepareEdit([stroke(support, .air)], label: "Remove vine support", context: Set(sources.keys))
        XCTAssertTrue(state(root, in: prepared.after)?.isAir == true)
        XCTAssertTrue(state(upper, in: prepared.after)?.isAir == true)
        XCTAssertEqual(prepared.edit.command.changedBlocks, 3)
    }

    func testAquaticPaintNeedsKnownFullSourceWaterEvenWithAValidFloor() async throws {
        for original in ["air", "water[level=1]", "water[level=0]"] {
            let sources = try columns([root: BlockCatalog.resolve(original), root + SIMD3(0, -1, 0): BlockCatalog.resolve("stone")])
            let document = document(sources)
            do {
                _ = try await document.edit([stroke(root, BlockCatalog.resolve("seagrass"))], label: "Paint seagrass", id: UUID())
                XCTAssertEqual(original, "water[level=0]")
            } catch { XCTAssertNotEqual(original, "water[level=0]", error.localizedDescription) }
            let status = await document.status()
            XCTAssertEqual(status.isDirty, original == "water[level=0]")
        }
    }

    private func stroke(_ point: BlockPosition, _ target: BlockState) -> RegionEdit {
        var edit = RegionEdit(selection: BlockSelection(point, point), state: target, cells: [point])
        edit.updatesConnections = true
        return edit
    }

    private func columns(_ values: [BlockPosition: BlockState], version: Int = 3955) throws -> [ColumnAddress: ChunkColumn] {
        Dictionary(
            uniqueKeysWithValues: Dictionary(grouping: values.keys, by: \.column).map { address, points in
                var sections: [Int: SectionPage] = [:]
                for (y, cells) in Dictionary(grouping: points, by: \.section) {
                    var palette = [BlockState.air]
                    var indices = [UInt16](repeating: 0, count: 4096)
                    for point in cells {
                        palette.append(values[point]!)
                        indices[point.index] = UInt16(palette.count - 1)
                    }
                    sections[y] = SectionPage(y: y, palette: palette, indices: indices)
                }
                return (address, ChunkColumn(address: address, dataVersion: version, sections: sections, sourceBytes: 0, fingerprint: 0))
            })
    }

    private func document(_ columns: [ColumnAddress: ChunkColumn], version: Int = 3955, unavailable: ColumnAddress? = nil) -> WorldDocument {
        WorldDocument(world: URL(fileURLWithPath: "/dependent-plant-support/" + UUID().uuidString)) { address in
            guard address != unavailable else { return nil }
            let column = columns[address] ?? ChunkColumn(address: address, dataVersion: version, sections: [:], sourceBytes: 0, fingerprint: 0)
            return DocumentSource(column: column, digest: Data([1]))
        }
    }

    private func state(_ point: BlockPosition, in columns: [ColumnAddress: ChunkColumn]) -> BlockState? { state(point, in: columns[point.column]) }
    private func state(_ point: BlockPosition, in column: ChunkColumn?) -> BlockState? {
        guard let column else { return nil }
        return column.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15) ?? .air
    }
}
