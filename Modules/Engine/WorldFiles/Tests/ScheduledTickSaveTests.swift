import Document
import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class ScheduledTickSaveTests: XCTestCase {
    func testPressedButtonRotationPreservesItsReleaseThroughSaveUndoRedo() async throws {
        for version in [3465, 3955] {
            for button in ["stone_button", "oak_button", "polished_blackstone_button"] {
                try await propertyChange("\(button)[face=floor,facing=north,powered=true]", tick: "minecraft:" + button, version: version)
            }
        }
    }

    func testRepeaterObserverAndFrostedIceChangesKeepTheirPendingBlockTick() async throws {
        for (before, after, tick) in [
            ("repeater[delay=1,facing=north,locked=false,powered=true]", "repeater[delay=4,facing=east,locked=false,powered=true]", "minecraft:repeater"),
            ("observer[facing=north,powered=true]", "observer[facing=east,powered=false]", "minecraft:observer"),
            ("frosted_ice[age=0]", "frosted_ice[age=2]", "minecraft:frosted_ice"),
        ] {
            try await propertyChange(before, after: after, tick: tick)
        }
    }

    func testRotatingWaterloggedStairsPreservesTheExactPendingFluidTickThroughHistory() async throws {
        for version in [3465, 3955] {
            try await propertyChange(
                "oak_stairs[facing=north,half=bottom,shape=straight,waterlogged=true]", tick: "minecraft:water", fluid: true, version: version)
        }
    }

    func testFlowingLevelsAndBubbleDirectionKeepTheSameScheduledFluidType() async throws {
        for (before, after, tick) in [
            ("water[level=1]", "water[level=7]", "minecraft:flowing_water"),
            ("lava[level=2]", "lava[level=9]", "minecraft:flowing_lava"),
            ("bubble_column[drag=false]", "bubble_column[drag=true]", "minecraft:water"),
        ] {
            try await propertyChange(before, after: after, tick: tick, fluid: true)
        }
    }

    func testChangingTheWaterloggedHostKeepsTheSameWaterEvent() async throws {
        try await propertyChange(
            "oak_stairs[facing=north,half=bottom,shape=straight,waterlogged=true]",
            after: "oak_fence[east=false,north=false,south=false,west=false,waterlogged=true]", tick: "minecraft:water", fluid: true)
        try await propertyChange("seagrass", after: "kelp_plant", tick: "minecraft:water", fluid: true)
    }

    func testShortTickIDsKeepTheirOriginalPayloadWithoutCreatingDuplicates() async throws {
        try await propertyChange("stone_button[face=floor,facing=north,powered=true]", tick: "stone_button")
        try await propertyChange("water[level=1]", after: "water[level=6]", tick: "flowing_water", fluid: true)
        try await propertyChange(
            "oak_stairs[facing=north,half=bottom,shape=straight,waterlogged=true]", tick: "water", fluid: true)
    }

    func testReplacementRemovesOnlyTicksThatDoNotMatchTheNewBlockType() async throws {
        let initial = try BlockCatalog.resolve("stone_button[face=floor,facing=north,powered=true]")
        let release = TickSaveFixture.event("minecraft:stone_button")
        for name in ["glass", "air", "oak_button[face=floor,facing=east,powered=true]"] {
            let fixture = try TickSaveFixture(initial: initial, blockTicks: [release, TickSaveFixture.other])
            defer { fixture.remove() }
            let after = try BlockCatalog.resolve(name)
            let document = fixture.document()
            _ = try await document.fill(fixture.selection, with: after, id: UUID())
            _ = try await document.save()
            try await assertSaved(document, fixture: fixture, state: after, field: "block_ticks", ticks: [TickSaveFixture.other])
        }
    }

    func testAPendingEventForTheNewBlockTypeRemainsApplicableAfterReplacement() async throws {
        let initial = try BlockCatalog.resolve("stone_button[face=floor,facing=north,powered=true]")
        let release = TickSaveFixture.event("minecraft:stone_button")
        let future = TickSaveFixture.event("minecraft:oak_button", delay: 19)
        let fixture = try TickSaveFixture(initial: initial, blockTicks: [release, future, TickSaveFixture.other])
        defer { fixture.remove() }
        let after = try BlockCatalog.resolve("oak_button[face=floor,facing=east,powered=true]")
        let document = fixture.document()
        _ = try await document.fill(fixture.selection, with: after, id: UUID())
        _ = try await document.save()
        try await assertSaved(document, fixture: fixture, state: after, field: "block_ticks", ticks: [future, TickSaveFixture.other])
    }

    func testRemovingFluidAndChangingSourceOrFlowingTypeDropsOnlyTheIncompatibleEvent() async throws {
        for (before, after, oldID, newID) in [
            ("water[level=0]", "water[level=1]", "minecraft:water", "minecraft:flowing_water"),
            ("water[level=4]", "water[level=0]", "minecraft:flowing_water", "minecraft:water"),
            ("water[level=0]", "lava[level=0]", "minecraft:water", "minecraft:lava"),
            (
                "oak_stairs[facing=north,half=bottom,shape=straight,waterlogged=true]",
                "oak_stairs[facing=east,half=bottom,shape=straight,waterlogged=false]", "minecraft:water", ""
            ),
            ("water[level=0]", "glass", "minecraft:water", ""),
        ] {
            let old = TickSaveFixture.event(oldID)
            let fixture = try TickSaveFixture(initial: BlockCatalog.resolve(before), fluidTicks: [old, TickSaveFixture.other])
            defer { fixture.remove() }
            let document = fixture.document()
            let state = try BlockCatalog.resolve(after)
            _ = try await document.fill(fixture.selection, with: state, id: UUID())
            _ = try await document.save()
            let ticks = try XCTUnwrap(fixture.root()["fluid_ticks"]?.items)
            XCTAssertFalse(ticks.contains(old))
            XCTAssertTrue(ticks.contains(TickSaveFixture.other))
            let actual = ticks.filter { $0["x"] == .int(1) && $0["y"] == .int(1) && $0["z"] == .int(1) }
            XCTAssertEqual(actual.count, newID.isEmpty ? 0 : 1)
            if !newID.isEmpty {
                XCTAssertEqual(actual.first?["i"], .string(newID))
                XCTAssertEqual(actual.first?["t"], .int(newID == "minecraft:lava" ? 30 : 5))
            }
            let reopened = try XCTUnwrap(AnvilReader(world: fixture.world).read(SaveWorldFixture.first))
            XCTAssertEqual(reopened.sections[0]?.state(1, 1, 1), state)
            let status = await document.status()
            XCTAssertFalse(status.isDirty)
        }
    }

    func testEditingAnotherCellKeepsTheWholePendingListIncludingStaleIDs() async throws {
        let initial = try BlockCatalog.resolve("stone_button[face=floor,facing=north,powered=true]")
        let ticks = [TickSaveFixture.event("minecraft:stone_button"), TickSaveFixture.event("test:pending"), TickSaveFixture.other]
        let fixture = try TickSaveFixture(initial: initial, blockTicks: ticks, fluidTicks: ticks)
        defer { fixture.remove() }
        let point = BlockPosition(x: 3, y: 1, z: 1)
        let document = fixture.document()
        _ = try await document.fill(BlockSelection(point, point), with: SaveWorldFixture.glass, id: UUID())
        _ = try await document.save()
        try await assertSaved(document, fixture: fixture, state: initial, field: "block_ticks", ticks: ticks)
        XCTAssertEqual(try fixture.root()["fluid_ticks"], .list(type: 10, ticks))
    }

    func testRecordsWithUnknownCoordinatesOrIDArePreservedAsOpaqueData() async throws {
        let initial = try BlockCatalog.resolve("stone_button[face=floor,facing=north,powered=true]")
        let missingID: NBT = .compound(["x": .int(1), "y": .int(1), "z": .int(1), "i": .long(42), "mod:typed": .list(type: 4, [])])
        let unknownCoordinate: NBT = .compound(["x": .string("unknown"), "y": .int(1), "z": .int(1), "i": .string("test:tick")])
        let outside = TickSaveFixture.event("test:tick", point: BlockPosition(x: 17, y: 1, z: 1))
        let otherSection = TickSaveFixture.event("test:tick", point: BlockPosition(x: 1, y: 33, z: 1))
        let retained = [missingID, unknownCoordinate, outside, otherSection, TickSaveFixture.other]
        let fixture = try TickSaveFixture(initial: initial, blockTicks: retained, fluidTicks: retained)
        defer { fixture.remove() }
        let document = fixture.document()
        _ = try await document.fill(fixture.selection, with: SaveWorldFixture.glass, id: UUID())
        _ = try await document.save()
        try await assertSaved(document, fixture: fixture, state: SaveWorldFixture.glass, field: "block_ticks", ticks: retained)
        XCTAssertEqual(try fixture.root()["fluid_ticks"], .list(type: 10, retained))
    }

    func testUnknownModFluidDoesNotBecomeAnEmptyFluidDuringPropertyChanges() async throws {
        let initial = BlockState(name: "test:channel", properties: ["facing": "north"])
        let after = BlockState(name: initial.name, properties: ["facing": "east"])
        let ticks = [TickSaveFixture.event("test:fluid"), TickSaveFixture.other]
        let fixture = try TickSaveFixture(initial: initial, fluidTicks: ticks)
        defer { fixture.remove() }
        let document = fixture.document()
        _ = try await document.fill(fixture.selection, with: after, id: UUID())
        _ = try await document.save()
        try await assertSaved(document, fixture: fixture, state: after, field: "fluid_ticks", ticks: ticks)
    }

    func testNegativeSectionAndChunkEdgeUseThePendingEventAtTheActualPosition() async throws {
        try await propertyChange(
            "stone_button[face=floor,facing=north,powered=true]", tick: "minecraft:stone_button", point: BlockPosition(x: 15, y: -1, z: 15))
    }

    private func propertyChange(
        _ before: String, after: String? = nil, tick: String, fluid: Bool = false, version: Int = 3955, point: BlockPosition = SaveWorldFixture.point
    ) async throws {
        let initial = try BlockCatalog.resolve(before)
        let pending = TickSaveFixture.event(tick, point: point)
        let ticks = [pending, TickSaveFixture.other]
        let fixture = try TickSaveFixture(
            initial: initial, blockTicks: fluid ? [] : ticks, fluidTicks: fluid ? ticks : [], version: version, point: point)
        defer { fixture.remove() }
        let document = fixture.document()
        if let after {
            _ = try await document.fill(fixture.selection, with: BlockCatalog.resolve(after), id: UUID())
        } else {
            let request = SelectionRequest(selection: fixture.selection)
            let captured = try await document.readSelection(request)
            let plan = try PlacementPlan(clipboard: captured.value, origin: point, source: captured).transformed(BlockTransform(axis: .y, mirror: false))
            _ = try await document.edit(plan.edits(), label: "Rotate", id: UUID())
        }
        let column = try await document.column(point.column)
        let accepted = try XCTUnwrap(column?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15))
        XCTAssertNotEqual(accepted, initial)
        if after == nil { XCTAssertNotEqual(accepted.properties["facing"], initial.properties["facing"]) }
        for step in 0..<3 {
            if step == 1 { _ = try await document.undo(id: UUID()) }
            if step == 2 { _ = try await document.redo(id: UUID()) }
            _ = try await document.save()
            try await assertSaved(document, fixture: fixture, state: step == 1 ? initial : accepted, field: fluid ? "fluid_ticks" : "block_ticks", ticks: ticks)
        }
    }

    private func assertSaved(_ document: WorldDocument, fixture: TickSaveFixture, state: BlockState, field: String, ticks: [NBT]) async throws {
        let reopened = try XCTUnwrap(AnvilReader(world: fixture.world).read(fixture.point.column))
        XCTAssertEqual(reopened.sections[fixture.point.section]?.state(fixture.point.x & 15, fixture.point.y & 15, fixture.point.z & 15), state)
        XCTAssertEqual(try fixture.root()[field], .list(type: 10, ticks))
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.saving)
    }
}

private struct TickSaveFixture {
    static let other = event("test:scheduled", point: BlockPosition(x: 5, y: 1, z: 1), delay: 7)
    let base: SaveWorldFixture
    let point: BlockPosition
    var world: URL { base.world }
    var selection: BlockSelection { BlockSelection(point, point) }

    init(initial: BlockState, blockTicks: [NBT] = [], fluidTicks: [NBT] = [], version: Int = 3955, point: BlockPosition = SaveWorldFixture.point) throws {
        base = try SaveWorldFixture(version: version)
        self.point = point
        do {
            let column = try XCTUnwrap(AnvilReader(world: base.world).read(point.column))
            let page =
                column.sections[point.section]
                ?? SectionPage(y: point.section, palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [UInt16](repeating: 0, count: 4096))
            var indices = Array(page.indices)
            indices[point.index] = UInt16(page.palette.count)
            let patched = SectionPage(y: point.section, palette: page.palette + [initial], indices: indices)
            var fields = try SaveWorldFixture.fields(base.root())
            var sections = try XCTUnwrap(fields["sections"]?.items)
            if let index = sections.firstIndex(where: { $0["Y"]?.integer == point.section }) {
                var section = try SaveWorldFixture.fields(sections[index])
                section["block_states"] = AnvilWriter.blockStates(patched)
                sections[index] = .compound(section)
            } else {
                sections.append(
                    .compound([
                        "Y": .byte(Int8(point.section)), "block_states": AnvilWriter.blockStates(patched),
                        "biomes": .compound(["palette": .list(type: 8, [.string("minecraft:plains")])]),
                    ]))
            }
            fields["sections"] = .list(type: 10, sections)
            fields["Heightmaps"] = nil
            fields["block_ticks"] = .list(type: 10, blockTicks)
            fields["fluid_ticks"] = .list(type: 10, fluidTicks)
            try AnvilWriter.write([point.column: NBTWriter.encode(.compound(fields))], to: base.world.appendingPathComponent("region"))
            let metadata: NBT = .compound([
                "Data": .compound([
                    "DataVersion": .int(Int32(version)), "DataPacks": .compound(["Enabled": .list(type: 8, [.string("vanilla")])]),
                    "WorldGenSettings": .compound([
                        "dimensions": .compound([
                            "minecraft:overworld": .compound([
                                "type": .compound(["min_y": .int(-64), "height": .int(384), "ultrawarm": .byte(0)])
                            ])
                        ])
                    ]),
                ])
            ])
            try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: base.world.appendingPathComponent("level.dat"))
        } catch {
            base.remove()
            throw error
        }
    }

    static func event(_ kind: String, point: BlockPosition = SaveWorldFixture.point, delay: Int32 = 3) -> NBT {
        .compound([
            "i": .string(kind), "x": .int(Int32(point.x)), "y": .int(Int32(point.y)), "z": .int(Int32(point.z)), "t": .int(delay), "p": .int(-2),
            "mod:foreign": .long(9_007_199_254_740_993), "mod:typed": .list(type: 4, []),
        ])
    }

    func root() throws -> NBT { try base.root() }
    func document() -> WorldDocument { base.document() }
    func remove() { base.remove() }
}
