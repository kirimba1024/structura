import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Document

final class EntityPersistenceWorldTests: XCTestCase {
    func testNewCreaturePersistenceAndExplicitFalseSurvivePreviewUndoAndSave() async throws {
        let point = BlockPosition(x: 8, y: 2, z: 6)
        for version in [3700, 3837, 3955] {
            for explicitFalse in [false, true] {
                let fixture = try SaveWorldFixture(version: version)
                defer { fixture.remove() }
                let terrain = fixture.world.appendingPathComponent("region/r.0.0.mca")
                let bytes = try Data(contentsOf: terrain)
                let node = try EntityCreation(identifier: "minecraft:zombie", nbt: explicitFalse ? "{PersistenceRequired:0b,Custom:7L}" : "{Custom:7L}")
                    .build(at: SIMD3(0.25, 0, 0.5), dataVersion: version)
                let clipboard = BlockClipboard(
                    dataVersion: version, size: SIMD3(repeating: 1), palette: [.air],
                    indices: [BlockClipboard.omitted], objects: [], entities: [node], entityScope: .entity)
                let document = fixture.document()
                let edit = RegionEdit(selection: BlockSelection(point, point), pasting: clipboard, blocks: false)
                let prepared = try await document.prepareEdit([edit], label: "Place zombie", context: [point.column])
                let installed = try XCTUnwrap(prepared.after[point.column]?.entities.first { $0.id == "minecraft:zombie" })
                XCTAssertEqual(installed.data["PersistenceRequired"], .byte(explicitFalse ? 0 : 1))
                let property = try XCTUnwrap(
                    NBTProperties.read(
                        .compound(["Entities": .list(type: 10, [installed.data])]),
                        entities: true, dataVersion: version
                    ).first { $0.title == "Prevent despawning" })
                XCTAssertEqual(property.text, explicitFalse ? "0" : "1")
                let accepted = try await document.apply(prepared.edit, id: UUID())
                XCTAssertEqual(accepted?.placedEntityID, EntityIdentity(installed.data))
                let history = await document.history()
                XCTAssertEqual(history.entries.count, 1)
                XCTAssertEqual(history.entries.first?.commandID, prepared.edit.command.identifier)
                for step in 0..<3 {
                    if step == 1 { _ = try await document.undo(id: UUID()) }
                    if step == 2 { _ = try await document.redo(id: UUID()) }
                    _ = try await document.save()
                    let saved = try XCTUnwrap(DocumentPersistence.world(fixture.world).source(point.column)?.column)
                    XCTAssertEqual(saved.entities.filter { $0.id == "minecraft:zombie" }.map(\.data), step == 1 ? [] : [installed.data])
                    XCTAssertEqual(try Data(contentsOf: terrain), bytes)
                    XCTAssertEqual(try Data(contentsOf: fixture.profile), fixture.profileBytes)
                    try independentlyCheck(fixture, expected: step == 1 ? [fixture.parent] : [fixture.parent, installed.data])
                }
            }
        }
    }

    private func independentlyCheck(_ fixture: SaveWorldFixture, expected: [NBT]) throws {
        let reference = fixture.world.appendingPathComponent("expected-entities.nbt")
        try NBTWriter.encode(.compound(["Entities": .list(type: 10, expected), "test:root": SaveWorldFixture.typed])).write(to: reference)
        var repository = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { repository.deleteLastPathComponent() }
        let script = """
            import sys
            from pathlib import Path
            sys.path.insert(0, sys.argv[1])
            import world_contracts as w
            expected = w.decode(Path(sys.argv[3]).read_bytes())
            actual, _ = w.chunk(Path(sys.argv[2]), 'entities', (0, 0))
            assert actual['test:root'] == expected['test:root']
            key = lambda entity: tuple(entity['UUID'][1])
            assert sorted(actual['Entities'][1][1], key=key) == sorted(expected['Entities'][1][1], key=key)
            print('Entity persistence: independent typed entity NBT passed')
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
