import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Document

final class WaterPlacementWorldTests: XCTestCase {
    private let points = (4...9).map { BlockPosition(x: $0, y: 1, z: 4) }

    private func seed(_ fixture: SaveWorldFixture, address: ColumnAddress, states: [(BlockPosition, BlockState)]) throws {
        var root = try SaveWorldFixture.fields(fixture.root(address))
        var sections = try XCTUnwrap(root["sections"]?.items)
        var section = try SaveWorldFixture.fields(sections[0])
        let original = try XCTUnwrap(AnvilReader(world: fixture.world).read(address)?.sections[0])
        var palette = original.palette
        var indices = Array(original.indices)
        for (point, state) in states {
            if let index = palette.firstIndex(of: state) {
                indices[point.index] = UInt16(index)
            } else {
                indices[point.index] = UInt16(palette.count)
                palette.append(state)
            }
        }
        section["block_states"] = AnvilWriter.blockStates(SectionPage(y: 0, palette: palette, indices: indices))
        sections[0] = .compound(section)
        root["sections"] = .list(type: 10, sections)
        try AnvilWriter.write([address: NBTWriter.encode(.compound(root))], to: fixture.world.appendingPathComponent("region"))
    }

    private func edit(_ choice: BlockPattern.Entry, at point: BlockPosition) -> RegionEdit {
        RegionEdit(selection: BlockSelection(point, point), state: choice.state, pattern: BlockPattern(choice), cells: [point])
    }

    func testRemoving117AquaticPlantsPreservesWaterThroughPreviewApplyUndoRedoAndSave() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let names =
            [String](repeating: "kelp_plant", count: 47) + [String](repeating: "tall_seagrass", count: 38) + [String](repeating: "seagrass", count: 24)
            + [String](repeating: "kelp", count: 8)
        let plants = try names.map(BlockCatalog.resolve)
        let points = (0..<117).map { BlockPosition(x: 1 + $0 % 13, y: 1 + $0 / 13, z: 4) }
        try seed(fixture, address: SaveWorldFixture.first, states: Array(zip(points, plants)))
        let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
        let bytes = try Data(contentsOf: file)
        let document = fixture.document()
        let selection = BlockSelection(points.first!, points.last!)
        let source = try await document.readSelection(selection)
        let result = try FoliageCleanup.build(source, guide: nil)
        XCTAssertEqual(result.removed, 117)
        let edit = RegionEdit(selection: selection, pasting: result.value, includeAir: true)
        let prepared = try await document.prepareEdit([edit], label: "Remove foliage")
        XCTAssertEqual(prepared.edit.command.changedBlocks, 117)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        _ = try await document.apply(prepared.edit, id: UUID())
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.entries.first?.commandID, prepared.edit.command.identifier)
        let water = try BlockCatalog.resolve("water")
        for step in 0..<3 {
            if step == 1 { _ = try await document.undo(id: UUID()) }
            if step == 2 { _ = try await document.redo(id: UUID()) }
            _ = try await document.save()
            let states = Array(zip(points, step == 1 ? plants : [BlockState](repeating: water, count: 117)))
            let saved = try XCTUnwrap(AnvilReader(world: fixture.world).read(SaveWorldFixture.first))
            for (point, state) in states { XCTAssertEqual(saved.sections[0]?.state(point.x, point.y, point.z), state) }
            XCTAssertEqual(try fixture.root(SaveWorldFixture.neighbor), try fixture.relitNeighbor())
            XCTAssertEqual(try Data(contentsOf: fixture.profile), fixture.profileBytes)
            try WorldEditNBTCheck.verify(fixture, states: states, version: 3955)
        }
    }

    func testPruningRestoresGrowingTipsAndKeepsWaterThroughSaveAndHistory() async throws {
        let families = [
            ("twisting_vines[age=25]", "twisting_vines_plant", "twisting_vines[age=0]", 1, "air"),
            ("weeping_vines[age=25]", "weeping_vines_plant", "weeping_vines[age=0]", -1, "air"),
            ("cave_vines[age=25,berries=false]", "cave_vines_plant[berries=true]", "cave_vines[age=0,berries=true]", -1, "air"),
            ("kelp[age=25]", "kelp_plant", "kelp[age=0]", 1, "water"),
        ]
        let stone = try BlockCatalog.resolve("stone")
        var before: [(BlockPosition, BlockState)] = []
        var after: [(BlockPosition, BlockState)] = []
        var cut = Set<BlockPosition>()
        for (index, family) in families.enumerated() {
            let (oldTip, body, newTip, step, replacement) = family
            let stem = BlockPosition(x: 4 + index, y: 7, z: 4)
            let support = stem + SIMD3(0, -step, 0)
            let end = stem + SIMD3(0, step, 0)
            before += [(support, stone), (stem, try BlockCatalog.resolve(body)), (end, try BlockCatalog.resolve(oldTip))]
            after += [(support, stone), (stem, try BlockCatalog.resolve(newTip)), (end, try BlockCatalog.resolve(replacement))]
            cut.insert(end)
        }
        let selection = BlockSelection(BlockPosition(x: 4, y: 6, z: 4), BlockPosition(x: 7, y: 8, z: 4))
        let erase = BlockPattern(BlockPattern.Entry(state: .air, retainsWater: true))
        let exact = RegionEdit(selection: selection, state: .air, pattern: erase, cells: cut)
        let stroke = try exact.updatingConnections(true)
        for version in [3700, 3837, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let address = SaveWorldFixture.first
            try seed(fixture, address: address, states: before)
            let region = fixture.world.appendingPathComponent("region/r.0.0.mca")
            let original = try Data(contentsOf: region)
            let document = fixture.document()
            let exactPreview = try await document.prepareEdit([exact], label: "Exact erase")
            XCTAssertEqual(exactPreview.edit.command.changedBlocks, cut.count)
            let preview = try await document.prepareEdit([stroke], label: "Prune plants", context: [address])
            XCTAssertEqual(preview.edit.command.changedBlocks, cut.count * 2)
            let section = try XCTUnwrap(preview.after[address]?.sections[0])
            for (point, state) in after { XCTAssertEqual(section.state(point.x, point.y, point.z), state) }
            XCTAssertEqual(try Data(contentsOf: region), original)

            _ = try await document.apply(preview.edit, id: UUID())
            let history = await document.history()
            XCTAssertEqual(history.entries.count, 1)
            XCTAssertEqual(try Data(contentsOf: region), original)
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

    func testPaintingAnExtensionKeepsOnlyTheNewGrowingTipThroughSaveAndHistory() async throws {
        let families = [
            ("twisting_vines[age=25]", "twisting_vines_plant", "twisting_vines[age=6]", "air", 1),
            ("weeping_vines[age=25]", "weeping_vines_plant", "weeping_vines[age=6]", "air", -1),
            ("cave_vines[age=25,berries=true]", "cave_vines_plant[berries=true]", "cave_vines[age=6,berries=false]", "air", -1),
            ("kelp[age=25]", "kelp_plant", "kelp[age=6]", "water", 1),
        ]
        let stone = try BlockCatalog.resolve("stone")
        var before: [(BlockPosition, BlockState)] = []
        var after: [(BlockPosition, BlockState)] = []
        var paints: [(oldTip: BlockPosition, stem: BlockState, newTip: BlockPosition, choice: BlockPattern.Entry)] = []
        for (index, family) in families.enumerated() {
            let (oldTip, stemName, newTip, medium, step) = family
            let start = BlockPosition(x: 4 + index, y: 7, z: 4)
            let support = start + SIMD3(0, -step, 0)
            let end = start + SIMD3(0, step, 0)
            let stem = try BlockCatalog.resolve(stemName)
            let choice = try SurfacePlacement.choice(newTip)
            before += [(support, stone), (start, try BlockCatalog.resolve(oldTip)), (end, try BlockCatalog.resolve(medium))]
            after += [(support, stone), (start, stem), (end, choice.state)]
            paints.append((start, stem, end, choice))
        }
        for version in [3700, 3837, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let address = SaveWorldFixture.first
            try seed(fixture, address: address, states: before)
            let region = fixture.world.appendingPathComponent("region/r.0.0.mca")
            let original = try Data(contentsOf: region)
            let document = fixture.document()
            for paint in paints {
                let exact = edit(paint.choice, at: paint.newTip)
                let exactPreview = try await document.prepareEdit([exact], label: "Exact fill")
                XCTAssertEqual(exactPreview.edit.command.changedBlocks, 1)
                let preview = try await document.prepareEdit([try exact.updatingConnections(true)], label: "Extend plant", context: [address])
                XCTAssertEqual(preview.edit.command.changedBlocks, 2)
                let section = try XCTUnwrap(preview.after[address]?.sections[0])
                let old = paint.oldTip
                let new = paint.newTip
                XCTAssertEqual(section.state(old.x, old.y, old.z), paint.stem)
                XCTAssertEqual(section.state(new.x, new.y, new.z), paint.choice.state)
                let accepted = try await document.apply(preview.edit, id: UUID())
                XCTAssertEqual(accepted?.changedBlocks, 2)
            }
            let history = await document.history()
            XCTAssertEqual(history.entries.count, paints.count)
            XCTAssertEqual(try Data(contentsOf: region), original)
            _ = try await document.save()
            try WorldEditNBTCheck.verify(fixture, states: after, version: version)
            for _ in paints { _ = try await document.undo(id: UUID()) }
            _ = try await document.save()
            try WorldEditNBTCheck.verify(fixture, states: before, version: version)
            for _ in paints { _ = try await document.redo(id: UUID()) }
            _ = try await document.save()
            try WorldEditNBTCheck.verify(fixture, states: after, version: version)
        }
    }

    func testErasingUpperHalvesClearsTheirPartnersAndRetainsWaterThroughSaveAndHistory() async throws {
        let families = [
            ("sunflower", "", "dirt", "air", true),
            ("pitcher_crop", "age=3,", "farmland", "air", true),
            ("tall_seagrass", "", "stone", "water", true),
            ("small_dripleaf", "facing=north,waterlogged=true,", "clay", "water", true),
            ("pitcher_crop", "age=2,", "farmland", "air", false),
        ]
        var before: [(BlockPosition, BlockState)] = []
        var after: [(BlockPosition, BlockState)] = []
        var cut = Set<BlockPosition>()
        for (index, family) in families.enumerated() {
            let (name, properties, floorName, replacementName, paired) = family
            let lower = BlockPosition(x: 4 + index, y: 7, z: 4)
            let upper = lower + SIMD3(0, 1, 0)
            let floor = lower + SIMD3(0, -1, 0)
            let support = try BlockCatalog.resolve(floorName)
            let base = try BlockCatalog.resolve(name + "[" + properties + "half=lower]")
            let tip = try BlockCatalog.resolve(name + "[" + properties + "half=upper]")
            let replacement = try BlockCatalog.resolve(replacementName)
            before += [(floor, support), (lower, base), (upper, tip)]
            after += [(floor, support), (lower, paired ? replacement : base), (upper, replacement)]
            cut.insert(upper)
        }
        let selection = BlockSelection(BlockPosition(x: 4, y: 8, z: 4), BlockPosition(x: 8, y: 8, z: 4))
        let erase = BlockPattern(BlockPattern.Entry(state: .air, retainsWater: true))
        let exact = RegionEdit(selection: selection, state: .air, pattern: erase, cells: cut)
        let stroke = try exact.updatingConnections(true)
        for version in [3700, 3837, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let address = SaveWorldFixture.first
            try seed(fixture, address: address, states: before)
            let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
            let original = try Data(contentsOf: file)
            let document = fixture.document()
            let exactPreview = try await document.prepareEdit([exact], label: "Exact erase")
            XCTAssertEqual(exactPreview.edit.command.changedBlocks, 5)
            let preview = try await document.prepareEdit([stroke], label: "Erase upper halves", context: [address])
            XCTAssertEqual(preview.edit.command.changedBlocks, 9)
            let section = try XCTUnwrap(preview.after[address]?.sections[0])
            for (point, state) in after { XCTAssertEqual(section.state(point.x, point.y, point.z), state) }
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

    func testWaterStatesSurviveExactPreviewApplyUndoRedoAndIndependentSaveRead() async throws {
        let water = try BlockCatalog.resolve("water")
        let fence = try BlockCatalog.resolve("oak_fence[waterlogged=true]")
        let source = [
            water, try BlockCatalog.resolve("water[level=7]"), try BlockCatalog.resolve("water[level=8]"), water, fence,
            try BlockCatalog.resolve("stone"),
        ]
        let choices = [
            try SurfacePlacement.choice("oak_stairs[facing=west,half=top]"),
            try SurfacePlacement.choice("oak_slab"),
            try SurfacePlacement.choice("oak_stairs"),
            try SurfacePlacement.choice("oak_stairs[waterlogged=false]"),
            BlockPattern.Entry(state: .air, retainsWater: true),
            try SurfacePlacement.choice("sea_pickle"),
        ]
        let expected = [
            try BlockCatalog.resolve("oak_stairs[facing=west,half=top,waterlogged=true]"),
            try BlockCatalog.resolve("oak_slab[waterlogged=false]"),
            try BlockCatalog.resolve("oak_stairs[waterlogged=false]"),
            try BlockCatalog.resolve("oak_stairs[waterlogged=false]"), water,
            try BlockCatalog.resolve("sea_pickle[waterlogged=false]"),
        ]
        for version in [3700, 3837, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            try seed(fixture, address: SaveWorldFixture.first, states: Array(zip(points, source)))
            let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
            let bytes = try Data(contentsOf: file)
            let document = fixture.document()
            let edits = zip(points, choices).map { edit($0.1, at: $0.0) }
            let prepared = try await document.prepareEdit(edits, label: "Water placement", context: [SaveWorldFixture.first])
            XCTAssertEqual(prepared.edit.command.changedBlocks, points.count)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            let applied = try await document.apply(prepared.edit, id: UUID())
            XCTAssertEqual(applied?.changedBlocks, points.count)
            let history = await document.history()
            XCTAssertEqual(history.entries.count, 1)
            XCTAssertEqual(history.entries.first?.commandID, prepared.edit.command.identifier)
            for step in 0..<3 {
                if step == 1 { _ = try await document.undo(id: UUID()) }
                if step == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                let states = Array(zip(points, step == 1 ? source : expected))
                let saved = try XCTUnwrap(AnvilReader(world: fixture.world).read(SaveWorldFixture.first))
                for (point, state) in states { XCTAssertEqual(saved.sections[0]?.state(point.x, point.y, point.z), state) }
                XCTAssertEqual(try fixture.root(SaveWorldFixture.neighbor), try fixture.relitNeighbor())
                XCTAssertEqual(try Data(contentsOf: fixture.profile), fixture.profileBytes)
                try WorldEditNBTCheck.verify(fixture, states: states, version: version)
            }
        }
    }

    func testSeaPickleSupportAcceptsAFenceAndRestoresWaterThroughSaveAndUndo() async throws {
        let wet = BlockPosition(x: 6, y: 1, z: 6)
        let dry = BlockPosition(x: 8, y: 1, z: 6)
        let blocked = BlockPosition(x: 10, y: 1, z: 6)
        let below = BlockDirection.down.vector
        let water = try BlockCatalog.resolve("water")
        let fence = try BlockCatalog.resolve("oak_fence[north=true,east=true,south=true,west=true]")
        let top = try BlockCatalog.resolve("stone_slab[type=top]")
        let bottom = try BlockCatalog.resolve("stone_slab[type=bottom]")
        let supports = [(wet + below, fence), (dry + below, top), (blocked + below, bottom)]
        let targets: [(BlockPosition, BlockState)] = [(wet, water), (dry, .air), (blocked, .air)]
        let choice = try SurfacePlacement.choice("sea_pickle[pickles=4]")
        let selection = BlockSelection(wet, blocked)
        let rejected = try RegionEdit(selection: selection, state: choice.state, pattern: BlockPattern(choice), cells: [wet, blocked])
            .updatingConnections(true)
        let paint = try RegionEdit(selection: selection, state: choice.state, pattern: BlockPattern(choice), cells: [wet, dry])
            .updatingConnections(true)
        let erase = RegionEdit(selection: BlockSelection(wet + below, dry + below), state: .air, cells: [wet + below, dry + below])
        let brushErase = try erase.updatingConnections(true)
        let placed: [(BlockPosition, BlockState)] = [
            (wet, try BlockCatalog.resolve("sea_pickle[pickles=4,waterlogged=true]")),
            (dry, try BlockCatalog.resolve("sea_pickle[pickles=4,waterlogged=false]")),
            (blocked, .air),
        ]
        let removed: [(BlockPosition, BlockState)] = [(wet + below, .air), (dry + below, .air), supports[2]] + targets
        for version in [3700, 3837, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let address = SaveWorldFixture.first
            try seed(fixture, address: address, states: supports + targets)
            let document = fixture.document()
            do {
                _ = try await document.edit([rejected], label: "Paint above bottom slab", id: UUID())
                XCTFail("Paint accepted sea pickles on a bottom slab")
            } catch { XCTAssertTrue(error.localizedDescription.contains("known support"), error.localizedDescription) }
            let status = await document.status()
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(status.canUndo)
            _ = try await document.edit([paint], label: "Paint on fence and top slab", id: UUID())
            _ = try await document.save()
            try WorldEditNBTCheck.verify(fixture, states: supports + placed, version: version)

            let exact = try await document.prepareEdit([erase], label: "Exact erase")
            XCTAssertEqual(exact.edit.command.changedBlocks, 2)
            let preview = try await document.prepareEdit([brushErase], label: "Erase sea pickle supports", context: [address])
            XCTAssertEqual(preview.edit.command.changedBlocks, 4)
            let section = try XCTUnwrap(preview.after[address]?.sections[0])
            for (point, state) in removed { XCTAssertEqual(section.state(point.x, point.y, point.z), state) }
            let region = fixture.world.appendingPathComponent("region/r.0.0.mca")
            let beforeErase = try Data(contentsOf: region)
            _ = try await document.apply(preview.edit, id: UUID())
            let history = await document.history()
            XCTAssertEqual(history.entries.count, 2)
            XCTAssertEqual(try Data(contentsOf: region), beforeErase)
            for step in 0..<3 {
                if step == 1 { _ = try await document.undo(id: UUID()) }
                if step == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                try WorldEditNBTCheck.verify(fixture, states: step == 1 ? supports + placed : removed, version: version)
            }
        }
    }

    func testMixedSchemaFailureCannotApplyTheKnownWaterCellFirst() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let water = try BlockCatalog.resolve("water")
        let first = points[0]
        let other = BlockPosition(x: 16, y: 1, z: 4)
        try seed(fixture, address: first.column, states: [(first, water)])
        try seed(fixture, address: other.column, states: [(other, try BlockCatalog.resolve("water[level=8]"))])
        var root = try SaveWorldFixture.fields(fixture.root(other.column))
        root["DataVersion"] = .int(3465)
        try AnvilWriter.write([other.column: NBTWriter.encode(.compound(root))], to: fixture.world.appendingPathComponent("region"))
        let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
        let bytes = try Data(contentsOf: file)
        let document = fixture.document()
        let choice = try SurfacePlacement.choice("oak_stairs")
        let edits = [edit(choice, at: first), edit(choice, at: other)]
        do {
            _ = try await document.prepareEdit(edits, label: "Water placement")
            XCTFail("Accepted an unknown schema")
        } catch { XCTAssertTrue(error.localizedDescription.contains("3465")) }
        do {
            _ = try await document.edit(edits, label: "Water placement", id: UUID())
            XCTFail("Applied the first cell")
        } catch { XCTAssertTrue(error.localizedDescription.contains("3465")) }
        let status = await document.status()
        XCTAssertEqual(status.revision, 0)
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        let unchanged = try await document.column(first.column)
        XCTAssertEqual(unchanged?.sections[0]?.state(first.x, first.y, first.z), water)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }
}
