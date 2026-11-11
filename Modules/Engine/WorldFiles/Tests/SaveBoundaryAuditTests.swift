import Document
import Formats
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class SaveBoundaryAuditTests: XCTestCase {
    func testLitematicSaveKeepsForeignMetadataOnAnUnchangedPaletteEntry() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("palette.litematic")
        let value = clipboard()
        var root = try LitematicFormat.root(value)
        let path: [NBTPath.Component] = [.key("Regions"), .key("Selection"), .key("BlockStatePalette"), .index(1)]
        root = try adding("test:exact", .long(9_007_199_254_740_993), to: root, at: path)
        root = try adding("test:empty", .list(type: 4, []), to: root, at: path)
        try StructureFormat.writeRoot(root, to: file)
        let document = try document(file)
        let point = BlockPosition(x: 1, y: 0, z: 0)
        _ = try await document.fill(BlockSelection(point, point), with: BlockState(name: "minecraft:glass", properties: [:]), id: UUID())
        for phase in 0..<3 {
            if phase == 1 { _ = try await document.undo(id: UUID()) }
            if phase == 2 { _ = try await document.redo(id: UUID()) }
            _ = try await document.save()
            let saved = try StructureFormat.decode(Data(contentsOf: file), format: .nbt)
            let stone = try XCTUnwrap(saved["Regions"]?["Selection"]?["BlockStatePalette"]?.items.first { $0["Name"]?.text == "minecraft:stone" })
            XCTAssertEqual(stone["test:exact"], .long(9_007_199_254_740_993))
            XCTAssertEqual(stone["test:empty"], .list(type: 4, []))
            XCTAssertEqual(try StructureFormat.read(file).state(point)?.name, phase == 1 ? "minecraft:air" : "minecraft:glass")
        }
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
    }

    func testSpongeSaveKeepsForeignFieldsOnEntityAndBlockEntityRecords() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("records.schem")
        let chest = BlockState(name: "minecraft:chest", properties: ["facing": "north", "type": "single", "waterlogged": "false"])
        let object = BlockEntity(position: .zero, data: .compound(["id": .string("minecraft:chest"), "Items": .list(type: 10, [])]))
        let pig: NBT = .compound([
            "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, 1]),
            "Pos": .list(type: 6, [.double(0.5), .double(0.25), .double(0.5)]),
        ])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [chest, .air], indices: [0, 1], objects: [object], entities: [pig])
        var root = try StructureFormat.root(value, spongeVersion: 3)
        root = try adding("test:record", .long(101), to: root, at: [.key("Schematic"), .key("Entities"), .index(0)])
        root = try adding("test:record", .long(202), to: root, at: [.key("Schematic"), .key("Blocks"), .key("BlockEntities"), .index(0)])
        try StructureFormat.writeRoot(root, to: file)
        let document = try document(file)
        let point = BlockPosition(x: 1, y: 0, z: 0)
        _ = try await document.fill(BlockSelection(point, point), with: BlockState(name: "minecraft:glass", properties: [:]), id: UUID())
        _ = try await document.save()
        let saved = try StructureFormat.decode(Data(contentsOf: file), format: .nbt)["Schematic"]
        XCTAssertEqual(saved?["Entities"]?.items.first?["test:record"], .long(101))
        XCTAssertEqual(saved?["Blocks"]?["BlockEntities"]?.items.first?["test:record"], .long(202))
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
    }

    func testExternalChunkStaysReadableIfRegionInstallFailsAfterPayloadReplacement() throws {
        for compression: UInt8 in [1, 2, 3, 4] { try checkExternalFailure(compression: compression) }
    }

    private func checkExternalFailure(compression: UInt8) throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let reader = AnvilReader(world: world)
        let address = ColumnAddress(x: 0, z: 0)
        var decoder = NBTReader(try AnvilReader.payload(XCTUnwrap(reader.source(address))))
        guard case .compound(var fields) = try decoder.read() else { return XCTFail("Invalid fixture") }
        var generator: UInt64 = 0x123_4567_89ab_cdef
        let noise = Data(
            (0..<1_100_000).map { _ -> UInt8 in
                generator ^= generator << 13
                generator ^= generator >> 7
                generator ^= generator << 17
                return UInt8(truncatingIfNeeded: generator)
            })
        fields["test:payload"] = .bytes(noise)
        let original = try NBTWriter.encode(.compound(fields))
        let region = world.appendingPathComponent("region/r.0.0.mca")
        let external = world.appendingPathComponent("region/c.0.0.mcc")
        let encoded: Data
        switch compression {
        case 1: encoded = try Deflater.encode(original, gzip: true)
        case 2: encoded = try Deflater.encode(original)
        case 4: encoded = try LZ4Chunk.encode(original)
        default: encoded = original
        }
        try encoded.write(to: external)
        var bytes = try Data(contentsOf: region)
        bytes.replaceSubrange(8192..<8197, with: [0, 0, 0, 1, 128 | compression])
        try bytes.write(to: region)
        XCTAssertNoThrow(try reader.read(address))
        let backing = DocumentPersistence.world(world)
        let sources = [address: try XCTUnwrap(backing.source(address)).digest]
        fields["test:changed"] = .long(42)
        let updated = try NBTWriter.encode(.compound(fields))
        let writes = try AnvilWriter.prepare([address: updated], to: world.appendingPathComponent("region"))
        XCTAssertEqual(writes.map(\.file), [external, region])
        let lease = try SaveLease(document: world, isWorld: true)
        defer { lease.release() }
        let prepared = DocumentWrite(
            backing: backing, writes: writes, lease: lease,
            installFile: { write in
                if write.file == region { throw WorldError.invalid("Injected region installation failure") }
                try write.install()
            })
        var receipt: [ColumnAddress: Data] = [:]
        do {
            _ = try prepared.install(sources: sources, absentVersions: [:])
            XCTFail("Expected partial save failure")
        } catch let failure as SaveInstallationFailure {
            receipt = failure.installation.sources
            XCTAssertEqual(failure.installation.files.map(\.file), [external])
        }
        let reopened = AnvilReader(world: world)
        XCTAssertNoThrow(try reopened.read(address))
        XCTAssertEqual(try reopened.source(address)?.compression, compression)
        XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(reopened.source(address))), updated)
        XCTAssertEqual(try Data(contentsOf: region), bytes)
        let retry = DocumentWrite(
            backing: backing, writes: try AnvilWriter.prepare([address: updated], to: world.appendingPathComponent("region")), lease: lease)
        _ = try retry.install(sources: receipt, absentVersions: [:])
        XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(AnvilReader(world: world).source(address))), updated)
    }

    func testAmbiguousLitematicPaletteRefusesSaveBeforeChangingTheFile() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("ambiguous.litematic")
        var root = try LitematicFormat.root(clipboard())
        let path = NBTPath(components: [.key("Regions"), .key("Selection"), .key("BlockStatePalette")])
        var palette = try XCTUnwrap(path.value(in: root)?.items)
        guard case .compound(var duplicate) = palette[1] else { return XCTFail("Invalid palette") }
        duplicate["Foreign"] = .long(42)
        palette.append(.compound(duplicate))
        root = try path.replacing(in: root, with: .list(type: 10, palette))
        try StructureFormat.writeRoot(root, to: file)
        let before = try Data(contentsOf: file)
        let document = try document(file)
        let point = BlockPosition(x: 1, y: 0, z: 0)
        _ = try await document.fill(BlockSelection(point, point), with: BlockState(name: "minecraft:glass", properties: [:]), id: UUID())
        do {
            _ = try await document.save()
            XCTFail("An ambiguous palette was saved")
        } catch { XCTAssertTrue(error.localizedDescription.contains("ambiguous")) }
        XCTAssertEqual(try Data(contentsOf: file), before)
        let status = await document.status()
        XCTAssertTrue(status.isDirty)
        XCTAssertTrue(status.canUndo)
    }

    func testLitematicGrowthKeepsPaletteMetadata() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("grown.litematic")
        var root = try LitematicFormat.root(clipboard())
        root = try adding("Foreign", .long(42), to: root, at: [.key("Regions"), .key("Selection"), .key("BlockStatePalette"), .index(1)])
        try StructureFormat.writeRoot(root, to: file)
        let document = try document(file)
        let extent = BlockSelection(.init(x: -1, y: 0, z: 0), .init(x: 2, y: 0, z: 0))
        _ = try await document.growStructure(to: extent, id: UUID())
        _ = try await document.save()
        let saved = try StructureFormat.decode(Data(contentsOf: file), format: .nbt)
        XCTAssertEqual(saved["Regions"]?["Selection"]?["BlockStatePalette"]?.items.first { $0["Name"]?.text == "minecraft:stone" }?["Foreign"], .long(42))
        XCTAssertEqual(try StructureSource(file: file).bounds, extent)
    }

    private func clipboard() -> BlockClipboard {
        BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [BlockState(name: "minecraft:stone", properties: [:]), .air], indices: [0, 1], objects: [])
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Structura-audit-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func document(_ file: URL) throws -> WorldDocument {
        let source = try StructureSource(file: file)
        let backing = DocumentPersistence.structure(source)
        return WorldDocument(world: file, bounds: source.bounds, persistence: backing) { address in
            source.columns[address] == nil ? nil : try backing.source(address)
        }
    }

    private func adding(_ key: String, _ value: NBT, to root: NBT, at components: [NBTPath.Component]) throws -> NBT {
        let path = NBTPath(components: components)
        guard case .compound(var fields)? = path.value(in: root) else { throw WorldError.invalid("Missing fixture record") }
        fields[key] = value
        return try path.replacing(in: root, with: .compound(fields))
    }
}
