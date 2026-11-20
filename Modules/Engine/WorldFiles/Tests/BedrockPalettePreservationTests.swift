import Document
import Formats
import Foundation
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class BedrockPalettePreservationTests: XCTestCase {
    func testNativeSaveUndoRedoKeepsEachCellsTypedPaletteRecordInBothLayers() async throws {
        for waterlogged in [false, true] {
            let folder = try temporaryFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let source = try source(in: folder, waterlogged: waterlogged)
            let copy = folder.appendingPathComponent("copy.mcstructure")
            try source.export(source.clipboard, to: copy)
            try verifyMarkers(copy, indices: [0, 1], waterlogged: waterlogged)
            let backing = DocumentPersistence.structure(source)
            let document = WorldDocument(world: source.file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
            let point = BlockPosition(x: 2, y: 0, z: 0)
            _ = try await document.fill(BlockSelection(point, point), with: .init(name: "minecraft:glass", properties: [:]), id: UUID())
            for step in 0..<3 {
                if step == 1 { _ = try await document.undo(id: UUID()) }
                if step == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                try verifyMarkers(source.file, indices: [0, 1], waterlogged: waterlogged)
                let reopened = try StructureSource(file: source.file)
                XCTAssertEqual(reopened.clipboard.state(point)?.name, step == 1 ? "minecraft:dirt" : "minecraft:glass")
                XCTAssertEqual(reopened.root["structure_world_origin"], source.root["structure_world_origin"])
            }
        }
    }

    func testGrowthRemapsPositionsWithoutMergingDistinctRecords() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try source(in: folder, waterlogged: true)
        let size = SIMD3(5, 2, 2)
        var indices = [UInt32](repeating: BlockClipboard.omitted, count: 20)
        for x in 0..<3 { indices[(x + 1) + size.x + size.x * size.z] = source.clipboard.indices[x] }
        var palette = source.clipboard.palette
        indices[0] = UInt32(palette.count)
        palette.append(.init(name: "minecraft:glass", properties: [:]))
        let grown = BlockClipboard(dataVersion: 3955, size: size, palette: palette, indices: indices, objects: [])
        let extent = grown.selection(at: .init(x: -1, y: -1, z: -1))
        let output = folder.appendingPathComponent("grown.mcstructure")
        try source.encoded(grown, to: output, extent: extent).write(to: output)
        try verifyMarkers(output, indices: [7, 11], waterlogged: true)
        let reopened = try StructureSource(file: output)
        XCTAssertEqual(reopened.bounds, extent)
        XCTAssertEqual(reopened.clipboard.state(.zero)?.name, "minecraft:glass")
    }

    func testAmbiguousChangedCellRefusesSaveWithoutInstallingAnyFile() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try source(in: folder, waterlogged: false)
        let before = try Data(contentsOf: source.file)
        let backing = DocumentPersistence.structure(source)
        let document = WorldDocument(world: source.file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
        let point = BlockPosition(x: 2, y: 0, z: 0)
        _ = try await document.fill(BlockSelection(point, point), with: .init(name: "minecraft:stone", properties: [:]), id: UUID())
        do {
            _ = try await document.save()
            XCTFail("A changed cell has no proof of which foreign record to use")
        } catch { XCTAssertTrue(error.localizedDescription.contains("ambiguous Bedrock palette"), error.localizedDescription) }
        XCTAssertEqual(try Data(contentsOf: source.file), before)
        let status = await document.status()
        XCTAssertTrue(status.isDirty)
        XCTAssertTrue(status.canUndo)
        let files = await document.savedFiles
        XCTAssertTrue(files.isEmpty)
    }

    private func source(in folder: URL, waterlogged: Bool) throws -> StructureSource {
        let block =
            waterlogged
            ? BlockState(name: "minecraft:oak_stairs", properties: ["facing": "north", "half": "bottom", "shape": "straight", "waterlogged": "true"])
            : .init(name: "minecraft:stone", properties: [:])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(3, 1, 1), palette: [block, .init(name: "minecraft:dirt", properties: [:])], indices: [0, 0, 1], objects: [])
        guard case .compound(var fields) = try BedrockDocument.root(value),
            case .compound(var structure)? = fields["structure"],
            case .compound(var palettes)? = structure["palette"],
            case .compound(var palette)? = palettes["default"], let entries = palette["block_palette"]?.items
        else { throw WorldError.invalid("Invalid Bedrock fixture") }
        func marked(_ entry: NBT, _ label: String, type: UInt8) throws -> NBT {
            guard case .compound(var fields) = entry else { throw WorldError.invalid("Invalid Bedrock fixture entry") }
            fields["Marker"] = .string(label)
            fields["Empty"] = .list(type: type, [])
            if type == 8, let version = fields["version"]?.integer { fields["version"] = .long(Int64(version)) }
            return .compound(fields)
        }
        var stored = try [marked(entries[0], "P-A", type: 4), marked(entries[0], "P-B", type: 8), entries[1]]
        if waterlogged { stored += try [marked(entries[2], "W-A", type: 4), marked(entries[2], "W-B", type: 8)] }
        palette["block_palette"] = .list(type: 10, stored)
        palettes["default"] = .compound(palette)
        structure["palette"] = .compound(palettes)
        structure["block_indices"] = .list(
            type: 9,
            [.list(type: 3, [.int(0), .int(1), .int(2)]), .list(type: 3, waterlogged ? [.int(3), .int(4), .int(-1)] : [.int(-1), .int(-1), .int(-1)])])
        fields["structure"] = .compound(structure)
        fields["structure_world_origin"] = .list(type: 3, [.int(13), .int(-2), .int(31)])
        let file = folder.appendingPathComponent("source.mcstructure")
        try StructureFormat.writeRoot(.compound(fields), to: file)
        return try StructureSource(file: file)
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func verifyMarkers(_ file: URL, indices: [Int], waterlogged: Bool) throws {
        var repository = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { repository.deleteLastPathComponent() }
        let script = """
            import sys, struct
            from pathlib import Path
            sys.path.insert(0, sys.argv[1])
            import world_contracts as w
            class Reader(w._package.NBTReader):
                def number(self, kind):
                    return struct.unpack('<' + kind, self.take(struct.calcsize(kind)))[0]
            reader = Reader(Path(sys.argv[2]).read_bytes())
            assert reader.number('B') == 10
            reader.string()
            root = reader.payload(10)
            assert reader.offset == len(reader.data)
            structure = root['structure'][1]
            palette = structure['palette'][1]['default'][1]['block_palette'][1][1]
            layers = structure['block_indices'][1][1]
            for layer in range(2 if sys.argv[5] == 'true' else 1):
                for cell, label, tag, version_tag in [(int(sys.argv[3]), 'A', 4, 3), (int(sys.argv[4]), 'B', 8, 4)]:
                    entry = palette[layers[layer][1][cell]]
                    assert entry['Marker'] == (8, ('P-' if layer == 0 else 'W-') + label), entry
                    assert entry['Empty'] == (9, (tag, [])), entry
                    assert entry['version'][0] == version_tag, entry
            assert root['structure_world_origin'] == (9, (3, [13, -2, 31]))
            """
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [
            "python3", "-c", script, repository.appendingPathComponent("tools").path, file.path, String(indices[0]), String(indices[1]), String(waterlogged),
        ]
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: bytes, as: UTF8.self))
    }
}
