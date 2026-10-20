import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Document

final class MaterialReplaceWorldTests: XCTestCase {
    func testMaterialReplacePreviewApplyUndoRedoSaveKeepsTypedContentsAndNeighbors() async throws {
        for version in [3700, 3837, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let original = try seed(fixture, version: version)
            let document = fixture.document()
            let before = try XCTUnwrap(AnvilReader(world: fixture.world).read(SaveWorldFixture.first))
            let originalPage = try XCTUnwrap(before.sections[0])
            let replacements = ["oak_leaves": "spruce_leaves", "oak_sign": "spruce_sign", "red_shulker_box": "blue_shulker_box", "white_banner": "blue_banner"]
            let selection = BlockSelection(.zero, BlockPosition(x: 15, y: 15, z: 15))
            let edits = try replacements.sorted(by: { $0.key < $1.key }).map { source, target in
                var edit = RegionEdit(selection: selection, state: try BlockCatalog.resolve(target), predicate: .name("minecraft:" + source))
                edit.materialReplacement = try BlockState(identifier: target)
                return edit
            }
            let prepared = try await document.prepareEdit(edits, label: "Replace material", context: [SaveWorldFixture.first])
            let preview = try XCTUnwrap(prepared.after[SaveWorldFixture.first])
            XCTAssertEqual(preview.blockEntities, before.blockEntities)
            let clean = await document.status()
            XCTAssertFalse(clean.isDirty)
            XCTAssertFalse(clean.canUndo)
            XCTAssertEqual(try fixture.root(), original)
            let accepted = try await document.apply(prepared.edit, id: UUID())
            XCTAssertEqual(accepted?.changedBlocks, 23)
            let history = await document.history()
            XCTAssertEqual(history.entries.count, 1)
            XCTAssertEqual(history.entries.first?.commandID, prepared.edit.command.identifier)
            for step in 0..<3 {
                if step == 1 { _ = try await document.undo(id: UUID()) }
                if step == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                let saved = try XCTUnwrap(AnvilReader(world: fixture.world).read(SaveWorldFixture.first))
                let page = try XCTUnwrap(saved.sections[0])
                for i in 0..<4096 {
                    let old = originalPage.palette[Int(originalPage.indices[i])]
                    let state = page.palette[Int(page.indices[i])]
                    let replacement = replacements[String(old.name.dropFirst("minecraft:".count))]
                    XCTAssertEqual(state.name, step == 1 ? old.name : replacement.map { "minecraft:" + $0 } ?? old.name)
                    XCTAssertEqual(state.properties, old.properties)
                }
                XCTAssertEqual(saved.blockEntities, before.blockEntities)
                XCTAssertEqual(saved.sections[1], before.sections[1])
                XCTAssertEqual(try fixture.root()["test:foreign"], SaveWorldFixture.typed)
                XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(AnvilReader(world: fixture.world).source(SaveWorldFixture.neighbor))), fixture.neighborPayload)
                XCTAssertEqual(try fixture.root(SaveWorldFixture.second), fixture.original[SaveWorldFixture.second])
                XCTAssertEqual(try fixture.root(folder: "entities")["Entities"], .list(type: 10, [fixture.parent]))
                XCTAssertEqual(try Data(contentsOf: fixture.profile), fixture.profileBytes)
                try independentlyCheckBlockData(in: fixture, expected: original)
            }
        }
    }

    func testMixedVersionFailureLeavesTheWholeEditAndFilesUnchanged() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        var neighbor = try SaveWorldFixture.fields(fixture.root(SaveWorldFixture.neighbor))
        neighbor["DataVersion"] = .int(3465)
        try AnvilWriter.write([SaveWorldFixture.neighbor: NBTWriter.encode(.compound(neighbor))], to: fixture.world.appendingPathComponent("region"))
        let document = fixture.document()
        let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
        let bytes = try Data(contentsOf: file)
        var edit = RegionEdit(selection: BlockSelection(.init(x: 15, y: 1, z: 1), .init(x: 16, y: 1, z: 1)), state: SaveWorldFixture.glass)
        edit.materialReplacement = try BlockState(identifier: "glass")
        do {
            _ = try await document.prepareEdit([edit], label: "Replace material")
            XCTFail("Prepared an unknown material schema")
        } catch { XCTAssertTrue(error.localizedDescription.contains("3465"), error.localizedDescription) }
        do {
            _ = try await document.edit([edit], label: "Replace material", id: UUID())
            XCTFail("Applied only the first column")
        } catch { XCTAssertTrue(error.localizedDescription.contains("3465"), error.localizedDescription) }
        let status = await document.status()
        XCTAssertEqual(status.revision, 0)
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        let unchanged = try await document.column(SaveWorldFixture.first)
        XCTAssertEqual(unchanged?.sections[0]?.state(15, 1, 1).name, "minecraft:stone")
    }

    private func seed(_ fixture: SaveWorldFixture, version: Int) throws -> NBT {
        let column = try XCTUnwrap(AnvilReader(world: fixture.world).read(SaveWorldFixture.first))
        let page = try XCTUnwrap(column.sections[0])
        var palette = page.palette
        var indices = Array(page.indices)
        var objects = column.blockEntities
        for i in 0..<20 {
            indices[64 + i] = UInt16(palette.count)
            palette.append(try BlockCatalog.resolve("oak_leaves[distance=\(i%7+1),persistent=\(i%2 == 0 ? "true" : "false"),waterlogged=true]"))
        }
        let messages: NBT = .list(
            type: 8,
            [
                .string(#"{"text":"Привет 🌿"}"#), .string(#"{"text":""}"#), .string(#"{"text":""}"#), .string(#"{"text":""}"#),
            ])
        let modern = version >= ItemStackSchema.componentsVersion
        let contents: [(String, [String: NBT])] = [
            ("oak_sign[rotation=9,waterlogged=true]", ["front_text": .compound(["messages": messages]), "back_text": .compound(["messages": messages])]),
            (
                "red_shulker_box[facing=west]",
                [
                    "Items": .list(
                        type: 10,
                        [
                            .compound([
                                "Slot": .byte(7), "id": .string("minecraft:diamond"), modern ? "count" : "Count": modern ? .int(3) : .byte(3),
                                modern ? "components" : "tag": .compound(["mod:item": SaveWorldFixture.typed]),
                            ])
                        ])
                ]
            ),
            (
                "white_banner[rotation=5]",
                [
                    modern ? "patterns" : "Patterns": .list(
                        type: 10,
                        [
                            .compound([
                                modern ? "pattern" : "Pattern": .string(modern ? "minecraft:stripe_bottom" : "bs"),
                                modern ? "color" : "Color": modern ? .string("red") : .int(14), "mod:pattern": SaveWorldFixture.typed,
                            ])
                        ])
                ]
            ),
        ]
        for (i, entry) in contents.enumerated() {
            let index = 512 + i
            let state = try BlockCatalog.resolve(entry.0)
            let point = BlockPosition(x: i, y: 2, z: 0)
            indices[index] = UInt16(palette.count)
            palette.append(state)
            var fields = entry.1
            fields.merge([
                "id": .string(BlockEntityType.id(for: state)), "x": .int(Int32(point.x)), "y": .int(Int32(point.y)), "z": .int(Int32(point.z)),
                "mod:block": SaveWorldFixture.typed,
            ]) { _, value in value }
            objects.append(BlockEntity(position: point, data: .compound(fields)))
        }
        var root = try SaveWorldFixture.fields(fixture.root())
        var sections = try XCTUnwrap(root["sections"]?.items)
        var section = try SaveWorldFixture.fields(sections[0])
        section["block_states"] = AnvilWriter.blockStates(SectionPage(y: 0, palette: palette, indices: indices))
        sections[0] = .compound(section)
        root["sections"] = .list(type: 10, sections)
        root["block_entities"] = .list(type: 10, objects.map(\.data))
        let original = NBT.compound(root)
        try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(original)], to: fixture.world.appendingPathComponent("region"))
        return original
    }

    private func independentlyCheckBlockData(in fixture: SaveWorldFixture, expected: NBT) throws {
        let reference = fixture.world.appendingPathComponent("expected-material.nbt")
        try NBTWriter.encode(expected).write(to: reference)
        var repository = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { repository.deleteLastPathComponent() }
        let script = """
            import sys
            from pathlib import Path
            sys.path.insert(0, sys.argv[1])
            import world_contracts as w
            actual, _ = w.chunk(Path(sys.argv[2]), 'region', (0, 0))
            expected = w.decode(Path(sys.argv[3]).read_bytes())
            for key in ['DataVersion', 'block_entities', 'test:foreign']:
                assert actual[key] == expected[key], key
            print('Material replacement: independent typed NBT check passed')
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
