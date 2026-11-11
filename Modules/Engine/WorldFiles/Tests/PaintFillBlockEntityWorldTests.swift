import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Document

final class PaintFillBlockEntityWorldTests: XCTestCase {
    func testPreviewApplyUndoRedoSaveAndIndependentReadKeepCreatedAndExistingDataAcrossSeams() async throws {
        let cases: [(String, BlockPosition, String)] = [
            ("chest", .init(x: 15, y: 31, z: 3), "chest"), ("oak_wall_sign", .init(x: 16, y: 32, z: 3), "sign"),
            ("red_banner", .init(x: 15, y: 32, z: 4), "banner"), ("player_head", .init(x: 16, y: 31, z: 4), "skull"),
            ("blue_shulker_box", .init(x: 15, y: 47, z: 5), "shulker_box"), ("hopper", .init(x: 16, y: 48, z: 5), "hopper"),
            ("jigsaw", .init(x: 14, y: 32, z: 6), "jigsaw"), ("crafter[triggered=true]", .init(x: 17, y: 32, z: 6), "crafter"),
            ("structure_block[mode=save]", .init(x: 15, y: 48, z: 7), "structure_block"),
            ("bamboo_hanging_sign", .init(x: 16, y: 47, z: 7), "hanging_sign"),
        ]
        for version in [3700, 3837, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let document = fixture.document()
            let reader = AnvilReader(world: fixture.world)
            let addresses = [SaveWorldFixture.first, SaveWorldFixture.neighbor]
            let before = try Dictionary(uniqueKeysWithValues: addresses.map { ($0, try XCTUnwrap(reader.read($0))) })
            let distant = try AnvilReader.payload(XCTUnwrap(reader.source(SaveWorldFixture.second)))
            let region = fixture.world.appendingPathComponent("region/r.0.0.mca")
            let initialBytes = try Data(contentsOf: region)
            var edits: [RegionEdit] = []
            var expected: [(BlockPosition, BlockState, String?)] = []
            for (name, point, id) in cases {
                let state = try BlockCatalog.resolve(name)
                edits.append(RegionEdit(selection: BlockSelection(point, point), state: state, cells: [point]))
                expected.append((point, state, "minecraft:" + id))
            }
            let bed = BlockPosition(x: 15, y: 32, z: 8)
            let bedState = try BlockCatalog.resolve("cyan_bed[facing=east]")
            edits.append(try SurfacePlacement.addingPairs(to: RegionEdit(selection: BlockSelection(bed, bed), state: bedState, cells: [bed])))
            expected.append((bed, bedState, "minecraft:bed"))
            expected.append((bed + SIMD3(1, 0, 0), try BlockCatalog.resolve("cyan_bed[facing=east,part=head]"), "minecraft:bed"))
            let fill = BlockSelection(.init(x: 14, y: 49, z: 9), .init(x: 17, y: 49, z: 9))
            let banner = try BlockCatalog.resolve("white_banner")
            edits.append(RegionEdit(selection: fill, state: banner))
            expected += (14...17).map { (.init(x: $0, y: 49, z: 9), banner, "minecraft:banner") }
            let stone = BlockPosition(x: 15, y: 31, z: 10)
            let stoneState = try BlockCatalog.resolve("stone")
            edits.append(RegionEdit(selection: BlockSelection(stone, stone), state: stoneState, cells: [stone]))
            expected.append((stone, stoneState, nil))
            let prepared = try await document.prepareEdit(edits, label: "Paint and Fill block data", context: Set(addresses))
            XCTAssertEqual(prepared.edit.command.changedBlocks, 17)
            let status = await document.status()
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(status.canUndo)
            XCTAssertEqual(try Data(contentsOf: region), initialBytes)
            for (point, state, id) in expected {
                let preview = try XCTUnwrap(prepared.after[point.column])
                XCTAssertEqual(preview.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15), state)
                XCTAssertEqual(preview.blockEntities.first { $0.position == point }?.data["id"]?.text, id)
            }
            _ = try await document.apply(prepared.edit, id: UUID())
            let history = await document.history()
            XCTAssertEqual(history.entries.count, 1)
            XCTAssertEqual(try Data(contentsOf: region), initialBytes)
            for phase in 0..<3 {
                if phase == 1 { _ = try await document.undo(id: UUID()) }
                if phase == 2 { _ = try await document.redo(id: UUID()) }
                if phase != 1 {
                    for address in addresses {
                        let applied = try await document.column(address)
                        XCTAssertEqual(
                            Dictionary(uniqueKeysWithValues: (applied?.blockEntities ?? []).map { ($0.position, $0.data) }),
                            Dictionary(uniqueKeysWithValues: (prepared.after[address]?.blockEntities ?? []).map { ($0.position, $0.data) }))
                    }
                }
                _ = try await document.save()
                let states = expected.map { point, state, id in
                    (
                        point, phase == 1 ? before[point.column]!.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15) ?? .air : state,
                        phase == 1 ? nil : id
                    )
                }
                for address in addresses {
                    let saved = try XCTUnwrap(AnvilReader(world: fixture.world).read(address))
                    let originals = before[address]!.blockEntities
                    for object in originals { XCTAssertEqual(saved.blockEntities.first { $0.position == object.position }, object) }
                    XCTAssertEqual(saved.blockEntities.count, originals.count + states.filter { $0.0.column == address && $0.2 != nil }.count)
                    XCTAssertEqual(try fixture.root(address)["test:foreign"], SaveWorldFixture.typed)
                }
                try verifyIndependently(fixture, states: states, version: version)
                XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(AnvilReader(world: fixture.world).source(SaveWorldFixture.second))), distant)
                XCTAssertEqual(try fixture.root(folder: "entities")["Entities"], .list(type: 10, [fixture.parent]))
                XCTAssertEqual(try Data(contentsOf: fixture.profile), fixture.profileBytes)
            }
        }
    }

    func testARefusedDefaultInTheSecondChunkLeavesTheWholeProposalHistoryAndFilesUntouched() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let document = fixture.document()
        let region = fixture.world.appendingPathComponent("region/r.0.0.mca")
        let before = try Data(contentsOf: region)
        let first = BlockPosition(x: 15, y: 32, z: 3)
        let second = BlockPosition(x: 16, y: 32, z: 3)
        let edits = [
            RegionEdit(selection: BlockSelection(first, first), state: try BlockCatalog.resolve("chest")),
            RegionEdit(selection: BlockSelection(second, second), state: try BlockCatalog.resolve("moving_piston")),
        ]
        do {
            _ = try await document.prepareEdit(edits, label: "Paint", context: [first.column, second.column])
            XCTFail("Prepared a moving piston without its movement data")
        } catch { XCTAssertTrue(error.localizedDescription.contains("movement data")) }
        let status = await document.status()
        XCTAssertEqual(status.revision, 0)
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        XCTAssertEqual(try Data(contentsOf: region), before)
        for point in [first, second] {
            let column = try await document.column(point.column)
            XCTAssertNil(column?.blockEntities.first { $0.position == point })
            XCTAssertNil(column?.sections[point.section])
        }
    }

    private func verifyIndependently(_ fixture: SaveWorldFixture, states: [(BlockPosition, BlockState, String?)], version: Int) throws {
        let expected: NBT = .compound([
            "version": .int(Int32(version)), "foreign": SaveWorldFixture.typed,
            "cells": .list(
                type: 10,
                states.map { point, state, id in
                    .compound([
                        "x": .int(Int32(point.x)), "y": .int(Int32(point.y)), "z": .int(Int32(point.z)),
                        "name": .string(state.name), "properties": .compound(state.properties.mapValues(NBT.string)), "id": .string(id ?? ""),
                    ])
                }),
            "originals": .list(
                type: 10,
                try [SaveWorldFixture.first, SaveWorldFixture.neighbor].flatMap {
                    try XCTUnwrap(fixture.original[$0]?["block_entities"]).compounds("original block data")
                }),
        ])
        let reference = fixture.world.appendingPathComponent("expected-block-data.nbt")
        try NBTWriter.encode(expected).write(to: reference)
        var repository = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { repository.deleteLastPathComponent() }
        let script = """
            import sys
            from pathlib import Path
            sys.path.insert(0, sys.argv[1])
            import world_contracts as w
            expected = w.decode(Path(sys.argv[3]).read_bytes())
            chunks = {a:w.chunk(Path(sys.argv[2]),'region',a)[0] for a in [(0,0),(1,0)]}
            objects = [o for c in chunks.values() for o in c['block_entities'][1][1]]
            position = lambda o: tuple(o[k][1] for k in ['x','y','z'])
            by_position = {position(o):o for o in objects}
            assert len(by_position) == len(objects)
            for c in chunks.values():
                assert c['DataVersion'] == expected['version']
                assert c['test:foreign'] == expected['foreign']
            for original in expected['originals'][1][1]:
                assert by_position[position(original)] == original
            created = 0
            for cell in expected['cells'][1][1]:
                x,y,z = position(cell)
                chunk = chunks[(x//16,z//16)]
                sections = {s['Y'][1]:s for s in chunk['sections'][1][1]}
                section = sections.get(y//16)
                state = w.section_states(section)[(x&15)+(z&15)*16+(y&15)*256] if section else ('minecraft:air',())
                props = tuple(sorted((k,v[1]) for k,v in cell['properties'][1].items()))
                assert state == (cell['name'][1],props)
                identifier = cell['id'][1]
                obj = by_position.get((x,y,z))
                if not identifier:
                    assert obj is None
                    continue
                created += 1
                assert obj['id'] == (8,identifier)
                for axis,value in zip(['x','y','z'],[x,y,z]): assert obj[axis] == (3,value)
                if identifier in ['minecraft:sign','minecraft:hanging_sign']:
                    for side in ['front_text','back_text']:
                        text = obj[side][1]
                        assert text['messages'] == (9,(8,['\"\"']*4))
                        assert text['has_glowing_text'] == (1,0)
                if identifier == 'minecraft:chest': assert obj['Items'] == (9,(0,[]))
                if identifier == 'minecraft:hopper': assert obj['TransferCooldown'] == (3,-1)
                if identifier == 'minecraft:crafter': assert obj['triggered'] == (3,1)
                if identifier == 'minecraft:structure_block': assert obj['mode'] == (8,'SAVE')
                if identifier == 'minecraft:jigsaw': assert obj['pool'] == (8,'minecraft:empty')
            assert len(objects) == len(expected['originals'][1][1])+created
            print('Independent saved block data and original typed records passed')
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
