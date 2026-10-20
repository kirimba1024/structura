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

    func testDoorAndBedPreviewApplyUndoRedoSaveAcrossChunkBoundary() async throws {
        let expected: [(BlockPosition, BlockState)] = [
            (door, try BlockCatalog.resolve("oak_door[facing=south,hinge=right]")),
            (door + SIMD3(0, 1, 0), try BlockCatalog.resolve("oak_door[half=upper,facing=south,hinge=right]")),
            (bed, try BlockCatalog.resolve("cyan_bed[facing=east]")),
            (bed + SIMD3(1, 0, 0), try BlockCatalog.resolve("cyan_bed[part=head,facing=east]")),
        ]
        for version in [3700, 3837, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let document = fixture.document()
            let distant = try AnvilReader.payload(XCTUnwrap(AnvilReader(world: fixture.world).source(SaveWorldFixture.second)))
            let edits = try [expected[0], expected[2]].map { point, state in
                try SurfacePlacement.addingPairs(to: RegionEdit(selection: BlockSelection(point, point), state: state, cells: [point]))
            }
            let prepared = try await document.prepareEdit(edits, label: "Paint pairs", context: [door.column, bed.column, .init(x: 1, z: 0)])
            XCTAssertEqual(prepared.edit.command.changedBlocks, 4)
            let before = await document.status()
            XCTAssertFalse(before.isDirty)
            XCTAssertFalse(before.canUndo)
            let accepted = try await document.apply(prepared.edit, id: UUID())
            XCTAssertEqual(accepted?.changedBlocks, 4)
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
                try independentlyCheck(fixture, states: states, version: version)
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

    private func independentlyCheck(_ fixture: SaveWorldFixture, states: [(BlockPosition, BlockState)], version: Int) throws {
        let reference = fixture.world.appendingPathComponent("expected-pairs.nbt")
        let root: NBT = .compound([
            "version": .int(Int32(version)), "foreign": SaveWorldFixture.typed,
            "cells": .list(
                type: 10,
                states.map { point, state in
                    .compound([
                        "x": .int(Int32(point.x)), "y": .int(Int32(point.y)), "z": .int(Int32(point.z)),
                        "name": .string(state.name), "properties": .compound(state.properties.mapValues(NBT.string)),
                    ])
                }),
            "columns": .list(
                type: 10,
                try [SaveWorldFixture.first, SaveWorldFixture.neighbor].map { address in
                    .compound([
                        "x": .int(Int32(address.x)), "z": .int(Int32(address.z)),
                        "objects": try XCTUnwrap(fixture.original[address]?["block_entities"]),
                    ])
                }),
        ])
        try NBTWriter.encode(root).write(to: reference)
        var repository = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { repository.deleteLastPathComponent() }
        let script = """
            import sys
            from pathlib import Path
            sys.path.insert(0, sys.argv[1])
            import world_contracts as w
            expected = w.decode(Path(sys.argv[3]).read_bytes())
            columns = {}
            for entry in expected['columns'][1][1]:
                address = (entry['x'][1], entry['z'][1])
                chunk, _ = w.chunk(Path(sys.argv[2]), 'region', address)
                assert chunk['DataVersion'] == expected['version']
                assert chunk['test:foreign'] == expected['foreign']
                original = [obj for obj in chunk['block_entities'][1][1] if obj['id'][1] != 'minecraft:bed']
                assert (9, (10, original)) == entry['objects']
                columns[address] = chunk
            beds = []
            for cell in expected['cells'][1][1]:
                x, y, z = (cell[axis][1] for axis in ['x', 'y', 'z'])
                chunk = columns[(x // 16, z // 16)]
                sections = {s['Y'][1]: s for s in chunk['sections'][1][1]}
                section = sections.get(y // 16)
                actual = w.section_states(section)[(x & 15) + (z & 15) * 16 + (y & 15) * 256] if section else ('minecraft:air', ())
                properties = tuple(sorted((k, v[1]) for k, v in cell['properties'][1].items()))
                assert actual == (cell['name'][1], properties), (x, y, z, actual)
                if cell['name'][1].endswith('_bed'):
                    beds.append({'id': (8, 'minecraft:bed'), 'x': (3, x), 'y': (3, y), 'z': (3, z)})
            actual_beds = [obj for chunk in columns.values() for obj in chunk['block_entities'][1][1] if obj['id'][1] == 'minecraft:bed']
            key = lambda obj: (obj['x'][1], obj['y'][1], obj['z'][1])
            assert sorted(actual_beds, key=key) == sorted(beds, key=key)
            print('Paired placement: independent states and typed block entities passed')
            """
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-c", script, repository.appendingPathComponent("tools").path, fixture.world.path, reference.path]
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: output, as: UTF8.self))
    }
}
