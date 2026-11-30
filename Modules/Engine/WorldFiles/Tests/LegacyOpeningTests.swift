import Document
import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class LegacyOpeningTests: XCTestCase {
    func testWorldDirectorySuffixDoesNotChangeHowWorldAndLevelDatOpen() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["Village.nbt", "Village.zip", "level.dat"] {
            let fixture = try makeTestWorld()
            defer { try? FileManager.default.removeItem(at: fixture) }
            let world = folder.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.moveItem(at: fixture, to: world)
            let level = world.appendingPathComponent("level.dat")
            let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "LevelName": .string("Village")])])
            try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: level)
            for input in [world, level] {
                for kind in [DocumentOpening.InputKind.automatic, .world] {
                    let opened = try DocumentOpening(input, region: nil, paletteIndex: 0, kind: kind)
                    XCTAssertNil(opened.structure)
                    XCTAssertEqual(opened.world.standardizedFileURL.path, world.standardizedFileURL.path)
                    XCTAssertEqual(opened.profileWorld?.path, world.resolvingSymlinksInPath().standardizedFileURL.path)
                    XCTAssertEqual(opened.worldDataVersion, 3955)
                }
                XCTAssertEqual(try DocumentOpening.storage(input).standardizedFileURL.path, world.standardizedFileURL.path)
            }
        }
        let file = folder.appendingPathComponent("Room.nbt")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
        try StructureFormat.write(value, to: file)
        XCTAssertNotNil(try DocumentOpening(file, region: nil, paletteIndex: 0).structure)
    }

    func testUnusableLegacyEntityPositionsAreVisibleInOpeningIssues() throws {
        guard case .compound(var fields) = root() else { return XCTFail() }
        fields["Blocks"] = .bytes(Data([1]))
        fields["Data"] = .bytes(Data([0]))
        fields["AddBlocks"] = nil
        let entity: NBT = .compound([
            "id": .string("Arrow"), "Pos": .list(type: 6, [.double(.nan), .double(.nan), .double(.nan)]), "Exact": .long(9_007_199_254_740_993),
        ])
        fields["Entities"] = .list(type: 10, [entity])
        let file = URL(fileURLWithPath: "/recorded-corpus/unplaced.schematic")
        let data = try StructureFormat.encodedRoot(.compound(fields), format: .schematic)
        let source = try StructureSource(file: file, data: data)
        let marker = try XCTUnwrap(source.clipboard.entities?.first)
        XCTAssertEqual(marker[LegacyBlockContext.unplacedField], entity)
        XCTAssertTrue(source.openingIssues.contains { $0.message.contains("Unplaced legacy entities") })
        XCTAssertThrowsError(try source.encoded(source.clipboard, to: file, output: .game))
    }

    func testExternalEntityKeepsItsPositionThroughOpenEditAndSave() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("external.nbt")
        let entity: NBT = .compound([
            "id": .string("minecraft:ocelot"), "Pos": .list(type: 6, [.double(-0.28125), .double(1), .double(0.5)]), "Foreign": .short(300),
        ])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 2, 2), palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: Array(repeating: 0, count: 8),
            objects: [], entities: [entity])
        let source = try StructureSource(value: value, file: file)
        let external = try XCTUnwrap(source.columns[.init(x: -1, z: 0)])
        XCTAssertTrue(external.sections.isEmpty)
        XCTAssertEqual(external.entities.first?.data["Pos"], entity["Pos"])
        XCTAssertTrue(try ClipboardCapture.read(source.bounds, columns: source.columns).entities?.isEmpty != false)
        XCTAssertEqual(try ClipboardCapture.read(source.bounds, columns: source.columns, includingExternalEntities: true).entities, [entity])
        let backing = DocumentPersistence.structure(source)
        let document = WorldDocument(world: file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
        _ = try await document.fill(BlockSelection(.zero, .zero), with: BlockState(name: "minecraft:dirt", properties: [:]), id: UUID())
        _ = try await document.save()
        let reopened = try StructureSource(file: file)
        XCTAssertEqual(reopened.clipboard.size, value.size)
        XCTAssertEqual(reopened.clipboard.entities, [entity])
        XCTAssertEqual(reopened.clipboard.state(.zero)?.name, "minecraft:dirt")
    }
    func testRecoveredFieldsStayInDocumentsButCannotBeExportedAsGameData() throws {
        let entity = recoveredEntity()
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [.air], indices: [0], objects: [], entities: [entity])
        let file = URL(fileURLWithPath: "/recorded-corpus/recovered.nbt")
        let source = try StructureSource(value: value, file: file)
        let saved = try source.encoded(value, to: file)
        let loaded = try StructureFormat.load(saved, format: .nbt)
        XCTAssertEqual(try StructureFormat.read(loaded.root, blocks: loaded.blocks).entities, [entity])
        XCTAssertThrowsError(try source.encoded(value, to: file, output: .game))
        XCTAssertThrowsError(try LegacyBlockContext.validateGameOutput(value))
    }

    func testEntityOnlyWorldSaveRefusesRecoveredFieldsWithoutChangingTheFile() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let file = fixture.world.appendingPathComponent("entities/r.0.0.mca")
        let original = try Data(contentsOf: file)
        guard case .compound(var fields) = fixture.parent else { return XCTFail() }
        fields[LegacyBlockContext.recoveryField] = recoveredEntity()[LegacyBlockContext.recoveryField]
        let before = try XCTUnwrap(WorldEntity.read(.list(type: 10, [fixture.parent]), dataVersion: 3955).first)
        let after = try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)]), dataVersion: 3955).first)
        let document = fixture.document()
        let plan = EntityTransformPlan(before: before, after: after, label: "Preserve recovered NBT")
        _ = try await document.edit(plan.edits(), label: plan.label, id: UUID())
        do {
            _ = try await document.save()
            XCTFail("Expected unnamed NBT refusal")
        } catch { XCTAssertTrue(error.localizedDescription.contains("unnamed"), error.localizedDescription) }
        XCTAssertEqual(try Data(contentsOf: file), original)
        let status = await document.status()
        XCTAssertTrue(status.isDirty)
    }

    private func recoveredEntity() -> NBT {
        .compound([
            "id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(0.5), .double(0.5), .double(0.5)]),
            LegacyBlockContext.recoveryField: .list(type: 10, [.compound(["Value": .long(9_007_199_254_740_993)])]),
        ])
    }
    func testUnknownNumericBlocksOpenWithVisibleDataAndOpeningIssues() throws {
        let file = URL(fileURLWithPath: "/recorded-corpus/unknown.schematic")
        let data = try StructureFormat.encodedRoot(root(), format: .schematic)
        let source = try StructureSource(file: file, data: data)
        let state = try XCTUnwrap(source.clipboard.state(.zero))
        XCTAssertEqual(state.name, LegacyBlockContext.unresolvedName)
        XCTAssertEqual(state.properties["id"], "4095")
        XCTAssertEqual(state.properties["data"], "15")
        XCTAssertFalse(state.isAir)
        XCTAssertEqual(source.columns[.init(x: 0, z: 0)]?.sections[0]?.state(0, 0, 0), state)
        let opening = try DocumentOpening(file, region: nil, paletteIndex: 0, structure: source)
        XCTAssertEqual(opening.openingIssues, source.openingIssues)
        XCTAssertTrue(opening.openingIssues.contains { $0.message.contains("4095:15") })
        XCTAssertThrowsError(try source.encoded(source.clipboard, to: file, output: .game))
    }

    func testStaleRegistryMappingsCannotSilentlyChangeTheSavedBlocks() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("mapped.schematic")
        guard case .compound(var fields) = root() else { return XCTFail() }
        fields["Blocks"] = .bytes(Data([1]))
        fields["Data"] = .bytes(Data([0]))
        fields["AddBlocks"] = nil
        fields["BlockIDs"] = .compound(["1": .string("minecraft:planks"), "5": .string("minecraft:stone")])
        let original = try StructureFormat.encodedRoot(.compound(fields), format: .schematic)
        try original.write(to: file)
        let source = try StructureSource(file: file)
        XCTAssertEqual(source.clipboard.state(.zero)?.name, "minecraft:oak_planks")
        let output = directory.appendingPathComponent("exported.schematic")
        XCTAssertThrowsError(try source.export(source.clipboard, to: output))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testNumericPlaceholdersCannotBeWrittenIntoExistingOrNewWorldChunks() throws {
        let marker = BlockState(name: LegacyBlockContext.unresolvedName, properties: ["id": "4095", "data": "15"])
        let page = SectionPage(y: 0, palette: [marker], indices: Array(repeating: 0, count: 4096))
        let address = ColumnAddress(x: 0, z: 0)
        let original = ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)
        let root = try AnvilWriter.emptyRoot(original, dimension: "minecraft:overworld")
        let column = try AnvilReader.column(root, address: address, sourceBytes: 0, fingerprint: 0)
        XCTAssertThrowsError(try AnvilWriter.patch(root, column: column, patches: [0: PagePatch(page: page, removedObjects: [])]))
        let marked = ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0)
        XCTAssertThrowsError(try AnvilWriter.emptyRoot(marked, dimension: "minecraft:overworld"))
        XCTAssertNoThrow(try LegacyBlockContext.validateGameOutput([BlockState(name: "example:machine", properties: [:])]))
    }

    private func root() -> NBT {
        .compound([
            "Materials": .string("Alpha"), "Width": .short(1), "Height": .short(1), "Length": .short(1),
            "Blocks": .bytes(Data([255])), "Data": .bytes(Data([15])), "AddBlocks": .bytes(Data([15])),
            "TileEntities": .list(type: 10, []), "Entities": .list(type: 10, []),
        ])
    }
}
