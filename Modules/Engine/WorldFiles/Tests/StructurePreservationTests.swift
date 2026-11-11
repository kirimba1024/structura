import Document
import Formats
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import WorldModel

final class StructurePreservationTests: XCTestCase {
    func testNativeSaveUndoRedoPreservesTypedMetadataOfUnchangedPaletteEntries() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (file, document) = try paletteDocument(in: folder)
        let point = BlockPosition(x: 1, y: 0, z: 0)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        _ = try await document.fill(BlockSelection(point, point), with: glass, id: UUID())
        for index in 0..<3 {
            if index == 1 { _ = try await document.undo(id: UUID()) }
            if index == 2 { _ = try await document.redo(id: UUID()) }
            _ = try await document.save()
            try verifyPalette(file, edited: index == 1 ? "minecraft:dirt" : glass.name)
            let status = await document.status()
            XCTAssertFalse(status.isDirty)
        }
    }

    func testNativeAmbiguousPaletteMetadataRefusesSaveWithoutInstallingAFile() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (file, document) = try paletteDocument(in: folder, ambiguous: true)
        let before = try Data(contentsOf: file)
        let point = BlockPosition(x: 1, y: 0, z: 0)
        _ = try await document.fill(BlockSelection(point, point), with: BlockState(name: "minecraft:glass", properties: [:]), id: UUID())
        do {
            _ = try await document.save()
            XCTFail("Expected ambiguous palette refusal")
        } catch { XCTAssertTrue(error.localizedDescription.contains("ambiguous"), error.localizedDescription) }
        XCTAssertEqual(try Data(contentsOf: file), before)
        let status = await document.status()
        let files = await document.savedFiles
        XCTAssertTrue(status.isDirty)
        XCTAssertTrue(status.canUndo)
        XCTAssertTrue(files.isEmpty)
    }

    private func paletteDocument(in folder: URL, ambiguous: Bool = false) throws -> (URL, WorldDocument) {
        let file = folder.appendingPathComponent("palette.nbt")
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(3, 1, 1),
            palette: [BlockState(name: "minecraft:stone", properties: [:]), BlockState(name: "minecraft:dirt", properties: [:])], indices: [0, 1, 0],
            objects: [])
        var root = try StructureFormat.root(value, spongeVersion: nil)
        for (name, field) in ["test:exact": NBT.long(9_007_199_254_740_993), "test:empty": .list(type: 4, []), "test:short": .short(300)] {
            root = try adding(name, field, to: root, at: [.key("palette"), .index(0)])
        }
        if ambiguous, case .compound(var fields) = root, var palette = fields["palette"]?.items, case .compound(var duplicate) = palette[0] {
            duplicate["test:short"] = .short(301)
            palette.append(.compound(duplicate))
            fields["palette"] = .list(type: 10, palette)
            root = .compound(fields)
        }
        try StructureFormat.writeRoot(root, to: file)
        let source = try StructureSource(file: file)
        let backing = DocumentPersistence.structure(source)
        return (file, WorldDocument(world: file, bounds: source.bounds, persistence: backing) { try backing.source($0) })
    }

    private func verifyPalette(_ file: URL, edited: String) throws {
        let root = try StructureFormat.decode(Data(contentsOf: file), format: .nbt)
        let stone = try XCTUnwrap(root["palette"]?.items.first { $0["Name"]?.text == "minecraft:stone" })
        XCTAssertEqual(stone["test:exact"], .long(9_007_199_254_740_993))
        XCTAssertEqual(stone["test:empty"], .list(type: 4, []))
        XCTAssertEqual(stone["test:short"], .short(300))
        let value = try StructureFormat.read(file)
        XCTAssertEqual(value.state(.zero)?.name, "minecraft:stone")
        XCTAssertEqual(value.state(.init(x: 2, y: 0, z: 0))?.name, "minecraft:stone")
        XCTAssertEqual(value.state(.init(x: 1, y: 0, z: 0))?.name, edited)
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func structure(entities: [NBT] = []) throws -> NBT {
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(8, 2, 1), palette: [.air], indices: Array(repeating: 0, count: 16), objects: [], entities: entities)
        return try StructureFormat.root(value, spongeVersion: nil)
    }

    private func pig(_ x: Double, uuid: [Int32]? = nil) -> NBT {
        var fields: [String: NBT] = ["id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(x), .double(0), .double(0.5)])]
        if let uuid { fields["UUID"] = .ints(uuid) }
        return .compound(fields)
    }

    private func adding(_ key: String, _ value: NBT, to root: NBT, at components: [NBTPath.Component]) throws -> NBT {
        let path = NBTPath(components: components)
        guard case .compound(var fields)? = path.value(in: root) else { throw WorldError.invalid("Missing fixture record") }
        fields[key] = value
        return try path.replacing(in: root, with: .compound(fields))
    }

    func testNativeWidthDoesNotInheritSpongeShortLimit() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var indices = Array(repeating: BlockClipboard.omitted, count: 65_536)
        indices[65_535] = 0
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(65_536, 1, 1), palette: [.air], indices: indices, objects: [])
        let file = folder.appendingPathComponent("wide.nbt")
        try StructureFormat.write(value, to: file)
        let restored = try StructureFormat.read(file)
        XCTAssertEqual(restored.size, value.size)
        XCTAssertEqual(restored.indices, value.indices)
        XCTAssertThrowsError(try StructureFormat.root(value, spongeVersion: 2))
    }

    func testStrictConversionReportsUnknownBlockAndEntityRecordFieldsBeforeWriting() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.nbt")
        let output = folder.appendingPathComponent("converted.schem")
        var root = try structure(entities: [pig(0.5, uuid: [1, 2, 3, 4])])
        root = try adding("CustomBlock", .long(42), to: root, at: [.key("blocks"), .index(0)])
        root = try adding("CustomEntity", .string("Keep"), to: root, at: [.key("entities"), .index(0)])
        try StructureFormat.writeRoot(root, to: input)
        let before = try Data(contentsOf: input)
        let existing = Data([1, 2, 3])
        try existing.write(to: output)
        XCTAssertThrowsError(try StructureConversion.convert(input, to: output)) { XCTAssertTrue($0.localizedDescription.contains("record fields")) }
        XCTAssertEqual(try Data(contentsOf: output), existing)
        let result = try StructureConversion.convert(input, to: output, strict: false)
        XCTAssertTrue(result.warnings.contains { $0.contains("CustomBlock") })
        XCTAssertTrue(result.warnings.contains { $0.contains("entity record") })
        XCTAssertEqual(try Data(contentsOf: input), before)
    }

    func testStrictConversionReportsPaletteFieldsAndNativeRoundTripPreservesTheirTypes() throws {
        for alternate in [false, true] {
            let folder = try folder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let input = folder.appendingPathComponent("source.nbt")
            let output = folder.appendingPathComponent("converted.schem")
            let native = folder.appendingPathComponent("native.nbt")
            var root = try adding("CustomPalette", .long(9_007_199_254_740_993), to: structure(), at: [.key("palette"), .index(0)])
            root = try adding("EmptyLongList", .list(type: 4, []), to: root, at: [.key("palette"), .index(0)])
            if alternate {
                var fields = try SaveWorldFixture.fields(root)
                fields["palettes"] = .list(type: 9, [try XCTUnwrap(fields["palette"]), try XCTUnwrap(fields["palette"])])
                fields["palette"] = nil
                root = .compound(fields)
            }
            try StructureFormat.writeRoot(root, to: input)
            let before = try Data(contentsOf: input)
            let existing = Data([1, 2, 3])
            XCTAssertThrowsError(try StructureConversion.convert(input, to: output)) { XCTAssertTrue($0.localizedDescription.contains("Palette entry fields")) }
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
            try existing.write(to: output)
            XCTAssertThrowsError(try StructureConversion.convert(input, to: output))
            XCTAssertEqual(try Data(contentsOf: output), existing)
            let result = try StructureConversion.convert(input, to: output, strict: false)
            XCTAssertTrue(result.warnings.contains { $0.contains("CustomPalette") && $0.contains("EmptyLongList") })
            XCTAssertTrue(try StructureConversion.convert(input, to: native).warnings.isEmpty)
            let restored = try StructureFormat.decode(Data(contentsOf: native), format: .nbt)
            XCTAssertEqual(restored[alternate ? "palettes" : "palette"], root[alternate ? "palettes" : "palette"])
            XCTAssertEqual(try Data(contentsOf: input), before)
        }
    }

    func testNativeSaveKeepsEntityRecordMetadataWhenMovingAndGrowing() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.nbt")
        let output = folder.appendingPathComponent("moved.nbt")
        var root = try structure(entities: [pig(1.5, uuid: [1, 2, 3, 4])])
        root = try adding("CustomEntity", .long(9_007_199_254_740_993), to: root, at: [.key("entities"), .index(0)])
        try StructureFormat.writeRoot(root, to: input)
        let before = try Data(contentsOf: input)
        let source = try StructureSource(file: input)
        var moved = source.clipboard
        moved.entities = try EntityTree.translated(moved.entities ?? [], by: SIMD3(2, 0, 0))
        let extent = BlockSelection(BlockPosition(x: -1, y: 0, z: 0), BlockPosition(x: 6, y: 1, z: 0))
        try source.export(moved, to: output, extent: extent)
        let restored = try StructureFormat.decode(Data(contentsOf: output), format: .nbt)
        XCTAssertEqual(restored["entities"]?.items.first?["CustomEntity"], .long(9_007_199_254_740_993))
        XCTAssertEqual(try StructureFormat.read(output).entities?.first?["UUID"], .ints([1, 2, 3, 4]))
        XCTAssertEqual(try EntityTree.position(StructureFormat.read(output).entities![0]), SIMD3(3.5, 0, 0.5))
        XCTAssertEqual(try Data(contentsOf: input), before)
    }

    func testAmbiguousEntityRecordMappingRefusesInsteadOfDroppingMetadata() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.nbt")
        let output = folder.appendingPathComponent("moved.nbt")
        var root = try structure(entities: [pig(1.5), pig(2.5)])
        root = try adding("CustomEntity", .long(10), to: root, at: [.key("entities"), .index(0)])
        try StructureFormat.writeRoot(root, to: input)
        let source = try StructureSource(file: input)
        var changed = source.clipboard
        changed.entities = [pig(5.5), pig(6.5)]
        XCTAssertThrowsError(try source.export(changed, to: output)) { XCTAssertTrue($0.localizedDescription.contains("ambiguous")) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testNativeSaveKeepsRecordMetadataWithTheMovedUUIDInsteadOfTheNewOccupant() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.nbt")
        let output = folder.appendingPathComponent("moved.nbt")
        var root = try structure(entities: [pig(1.5, uuid: [1, 2, 3, 4])])
        root = try adding("CustomEntity", .long(9_007_199_254_740_993), to: root, at: [.key("entities"), .index(0)])
        try StructureFormat.writeRoot(root, to: input)
        let before = try Data(contentsOf: input)
        let source = try StructureSource(file: input)
        var changed = source.clipboard
        changed.entities = [pig(1.5, uuid: [5, 6, 7, 8]), pig(5.5, uuid: [1, 2, 3, 4])]
        try source.export(changed, to: output)
        let restored = try StructureFormat.decode(Data(contentsOf: output), format: .nbt)["entities"]!.items
        XCTAssertNil(restored[0]["CustomEntity"])
        XCTAssertEqual(restored[1]["CustomEntity"], .long(9_007_199_254_740_993))
        XCTAssertEqual(try StructureFormat.read(output).entities, changed.entities)
        XCTAssertEqual(try Data(contentsOf: input), before)
    }
}
