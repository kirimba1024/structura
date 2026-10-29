import Formats
import TestSupport
import WorldModel
import XCTest

enum WorldEditNBTCheck {
    static func verify(_ fixture: SaveWorldFixture, states: [(BlockPosition, BlockState)], version: Int, columns: [ColumnAddress: NBT]? = nil) throws {
        let originals = columns ?? fixture.original.filter { $0.key == SaveWorldFixture.first || $0.key == SaveWorldFixture.neighbor }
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
                try originals.keys.sorted().map { address in
                    .compound([
                        "x": .int(Int32(address.x)), "z": .int(Int32(address.z)),
                        "objects": try XCTUnwrap(originals[address]?["block_entities"]),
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
            print('Edit: independent states and typed block entities passed')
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
