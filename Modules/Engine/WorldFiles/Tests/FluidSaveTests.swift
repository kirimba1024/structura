import Document
import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class FluidSaveTests: XCTestCase {
    func testFirstLavaAndWaterTicksFollowTheResolvedBuiltinTypeAcrossUndoRedo() async throws {
        for (type, expected) in [("minecraft:overworld", 30), ("minecraft:the_nether", 10), ("minecraft:the_end", 30)] {
            let fixture = try SaveWorldFixture()
            defer { fixture.remove() }
            try profile(fixture, type: .string(type))
            let document = fixture.document()
            try await addFluids(document)
            for step in 0..<3 {
                if step == 1 { _ = try await document.travel(to: 0, id: UUID()) }
                if step == 2 { _ = try await document.travel(to: 3, id: UUID()) }
                _ = try await document.save()
                if step == 1 {
                    XCTAssertFalse(try fixture.root()["fluid_ticks"]!.items.contains { $0["y"] == .int(2) && $0["z"] == .int(8) })
                } else {
                    try verifyTicks(fixture, lavaDelay: expected)
                }
            }
        }
    }

    func testInlineAndEnabledPackUltrawarmOverrideTheWorldName() async throws {
        for inline in [false, true] {
            for ultrawarm in [false, true] {
                let fixture = try SaveWorldFixture()
                defer { fixture.remove() }
                if inline {
                    try profile(fixture, type: .compound(["min_y": .int(-64), "height": .int(384), "ultrawarm": .byte(ultrawarm ? 1 : 0)]))
                } else {
                    let file = fixture.world.appendingPathComponent("datapacks/profile/data/minecraft/dimension_type/overworld.json")
                    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try JSONSerialization.data(withJSONObject: ["min_y": -64, "height": 384, "ultrawarm": ultrawarm]).write(to: file)
                    try profile(fixture, type: .string("minecraft:overworld"), enabled: ["vanilla", "file/profile"])
                }
                let document = fixture.document()
                try await addFluids(document)
                _ = try await document.save()
                try verifyTicks(fixture, lavaDelay: ultrawarm ? 10 : 30)
            }
        }
    }

    func testUnavailableLavaProfileRefusesBeforePublicationAndCanRetry() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        try profile(fixture, type: .string("minecraft:overworld"))
        let files = ["region/r.0.0.mca", "poi/r.0.0.mca", "entities/r.0.0.mca"].map { fixture.world.appendingPathComponent($0) }
        let before = try files.map { try Data(contentsOf: $0) }
        let document = fixture.document()
        try await addFluids(document)
        try profile(fixture, type: .string("test:missing"))
        do {
            _ = try await document.save()
            XCTFail("Unavailable dimension types cannot become Overworld lava timing")
        } catch { XCTAssertTrue(error.localizedDescription.contains("dimension type"), error.localizedDescription) }
        for (file, bytes) in zip(files, before) { XCTAssertEqual(try Data(contentsOf: file), bytes) }
        let status = await document.status()
        XCTAssertTrue(status.isDirty)
        XCTAssertTrue(status.canUndo)
        try profile(fixture, type: .compound(["min_y": .int(-64), "height": .int(384), "ultrawarm": .byte(1)]))
        _ = try await document.save()
        try verifyTicks(fixture, lavaDelay: 10)
    }

    func testUnconsumedProfileIsNotReadForWaterExistingTicksOrEntityOnlySave() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        try profile(fixture, type: .compound(["min_y": .int(-64), "height": .int(384)]))
        var fields = try SaveWorldFixture.fields(fixture.root())
        var sections = try XCTUnwrap(fields["sections"]?.items)
        var section = try SaveWorldFixture.fields(sections[0])
        let column = try XCTUnwrap(AnvilReader(world: fixture.world).read(SaveWorldFixture.first))
        let page = try XCTUnwrap(column.sections[0])
        var indices = Array(page.indices)
        let lava = try BlockCatalog.resolve("lava")
        indices[BlockPosition(x: 8, y: 2, z: 8).index] = UInt16(page.palette.count)
        section["block_states"] = AnvilWriter.blockStates(SectionPage(y: 0, palette: page.palette + [lava], indices: indices))
        sections[0] = .compound(section)
        fields["sections"] = .list(type: 10, sections)
        let existing: NBT = .compound([
            "i": .string("minecraft:lava"), "x": .int(8), "y": .int(2), "z": .int(8), "t": .int(123), "p": .int(2), "foreign": .short(77),
        ])
        fields["fluid_ticks"] = .list(type: 10, fields["fluid_ticks"]!.items + [existing])
        try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(.compound(fields))], to: fixture.world.appendingPathComponent("region"))
        let document = fixture.document()
        let point = BlockPosition(x: 7, y: 2, z: 8)
        _ = try await document.fill(BlockSelection(point, point), with: .init(name: "minecraft:water", properties: ["level": "0"]), id: UUID())
        _ = try await document.save()
        XCTAssertTrue(try fixture.root()["fluid_ticks"]!.items.contains(existing))
        let changed = try NBTPath(components: [.key("test:entity"), .key("text")]).replacing(in: fixture.parent, with: .string("Changed"))
        _ = try await document.edit(
            [
                RegionEdit(
                    selection: BlockSelection(.zero, .init(x: 15, y: 15, z: 15)),
                    patchingEntities: EntityPatch(before: [fixture.parent], after: [changed], scoped: false, selected: true))
            ],
            label: "Entity NBT", id: UUID())
        _ = try await document.save()
        XCTAssertTrue(try fixture.root()["fluid_ticks"]!.items.contains(existing))
    }

    func testMalformedConsumedUltrawarmCannotBecomeAColdDimensionDefault() async throws {
        for flag in [NBT?.none, .some(.string("true")), .some(.byte(2))] {
            let fixture = try SaveWorldFixture()
            defer { fixture.remove() }
            var fields = NBTCompound(["min_y": .int(-64), "height": .int(384)])
            fields["ultrawarm"] = flag
            try profile(fixture, type: .compound(fields))
            let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
            let before = try Data(contentsOf: file)
            let document = fixture.document()
            try await addFluids(document)
            do {
                _ = try await document.save()
                XCTFail("A consumed ultrawarm flag must be valid")
            } catch { XCTAssertTrue(error.localizedDescription.contains("ultrawarm"), error.localizedDescription) }
            XCTAssertEqual(try Data(contentsOf: file), before)
        }
    }

    private func addFluids(_ document: WorldDocument) async throws {
        for (x, block) in [(8, "lava[level=0]"), (9, "lava[level=4]"), (10, "water[level=0]")] {
            let point = BlockPosition(x: x, y: 2, z: 8)
            _ = try await document.fill(BlockSelection(point, point), with: BlockCatalog.resolve(block), id: UUID())
        }
    }

    private func profile(_ fixture: SaveWorldFixture, type: NBT, enabled: [String] = ["vanilla"]) throws {
        let file = fixture.world.appendingPathComponent("level.dat")
        let root =
            try FileManager.default.fileExists(atPath: file.path)
            ? WorldMetadata.read(file) : NBT.compound(["Data": .compound(["DataVersion": .int(3955)])])
        var fields = try SaveWorldFixture.fields(root)
        var data = try SaveWorldFixture.fields(XCTUnwrap(fields["Data"]))
        data["WorldGenSettings"] = .compound(["dimensions": .compound(["minecraft:overworld": .compound(["type": type])])])
        data["DataPacks"] = .compound(["Enabled": .list(type: 8, enabled.map(NBT.string))])
        fields["Data"] = .compound(data)
        try Deflater.encode(NBTWriter.encode(.compound(fields)), gzip: true).write(to: file)
    }

    private func verifyTicks(_ fixture: SaveWorldFixture, lavaDelay: Int) throws {
        var repository = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { repository.deleteLastPathComponent() }
        let script = """
            import sys
            from pathlib import Path
            sys.path.insert(0, sys.argv[1])
            import world_contracts as w
            root, _ = w.chunk(Path(sys.argv[2]), 'region', (0, 0))
            ticks = root['fluid_ticks'][1][1]
            for x, kind, delay in [(8, 'lava', int(sys.argv[3])), (9, 'flowing_lava', int(sys.argv[3])), (10, 'water', 5)]:
                matches = [t for t in ticks if (t.get('x'), t.get('y'), t.get('z')) == ((3, x), (3, 2), (3, 8))]
                assert len(matches) == 1, matches
                assert matches[0]['i'] == (8, 'minecraft:' + kind), matches
                assert matches[0]['t'] == (3, delay), matches
            assert any(t.get('i') == (8, 'test:scheduled') and t.get('t') == (3, 7) for t in ticks)
            """
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-c", script, repository.appendingPathComponent("tools").path, fixture.world.path, String(lavaDelay)]
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: output, as: UTF8.self))
    }

    func testNewWaterAndItsNeighbourReceiveOneTickAndASavedUndoCanBeWrittenAgain() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let document = fixture.document()
        let point = BlockPosition(x: 15, y: 2, z: 3)
        let next = point + BlockDirection.east.vector
        let water = try BlockCatalog.resolve("water")
        _ = try await document.fill(BlockSelection(point, next), with: water, id: UUID())
        _ = try await document.save()
        for position in [point, next] {
            let root = try fixture.root(position.column)
            let ticks = root["fluid_ticks"]!.items.filter { $0["x"]?.integer == position.x && $0["y"]?.integer == position.y && $0["z"]?.integer == position.z }
            XCTAssertEqual(ticks.count, 1)
            XCTAssertEqual(ticks.first?["i"], .string("minecraft:water"))
            XCTAssertEqual(ticks.first?["t"], .int(5))
            XCTAssertEqual(root["test:foreign"], SaveWorldFixture.typed)
        }
        _ = try await document.undo(id: UUID())
        _ = try await document.save()
        for position in [point, next] {
            XCTAssertFalse(
                try fixture.root(position.column)["fluid_ticks"]!.items.contains {
                    $0["x"]?.integer == position.x && $0["y"]?.integer == position.y && $0["z"]?.integer == position.z
                })
        }
    }
}
