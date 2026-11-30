import Assets
import Concurrency
import CoreGraphics
import Document
import Editing
import Formats
import ImageIO
import MapsCore
import Meshing
import Streaming
import Voxel
import Workshop
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class CompletionTests: XCTestCase {
    func testLegacyFragmentCatalogReportsTheExactDamagedRecordAndKeepsOtherRecords() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = root.appendingPathComponent("legacy")
        let version = String(repeating: "a", count: 32)
        for name in ["good", "bad-pointer", "bad-record", "foreign"] {
            try FileManager.default.createDirectory(at: legacy.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let pointer = Data(("{\"current\":\"" + version + "\"}").utf8)
        for name in ["good", "bad-record"] { try pointer.write(to: legacy.appendingPathComponent(name + "/current.json")) }
        let valid = legacy.appendingPathComponent("good/" + version)
        try FileManager.default.createDirectory(at: valid, withIntermediateDirectories: true)
        let metadata = Data(#"{"schema":1,"name":"Legacy chest","foreign":42}"#.utf8)
        try metadata.write(to: valid.appendingPathComponent("record.json"))
        let broken = legacy.appendingPathComponent("bad-pointer/current.json")
        let badBytes = Data(#"{"current":"../outside"}"#.utf8)
        try badBytes.write(to: broken)
        let catalog = try FragmentLibrary.catalog(at: root.appendingPathComponent("absent"), legacy: legacy)
        XCTAssertEqual(catalog.items.map(\.name), ["Legacy chest"])
        XCTAssertTrue(catalog.items.allSatisfy(\.legacy))
        XCTAssertEqual(
            Set(catalog.issues.map { Array($0.file.pathComponents.suffix(5)) }),
            Set([broken, legacy.appendingPathComponent("bad-record/" + version + "/record.json")].map { Array($0.pathComponents.suffix(5)) }))
        XCTAssertEqual(try Data(contentsOf: broken), badBytes)
        XCTAssertEqual(try Data(contentsOf: valid.appendingPathComponent("record.json")), metadata)
        XCTAssertThrowsError(try FragmentLibrary.catalog(at: root, legacy: legacy, check: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    @MainActor func testLegacyFragmentFailuresReachIssuesWithTheirFullPaths() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = root.appendingPathComponent("legacy")
        let broken = legacy.appendingPathComponent("broken/current.json")
        try FileManager.default.createDirectory(at: broken.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = Data("broken".utf8)
        try bytes.write(to: broken)
        let missing = legacy.appendingPathComponent("missing")
        try FileManager.default.createDirectory(at: missing, withIntermediateDirectories: true)
        let version = String(repeating: "a", count: 32)
        try Data(("{\"current\":\"" + version + "\"}").utf8).write(to: missing.appendingPathComponent("current.json"))
        let log = IssueLog(directory: nil)
        let collection = StructureCollection(
            store: CollectionNotesStore(directory: nil), work: WorkPool(name: "Test structures", count: 1), report: { log.report($0) })
        let saved = root.appendingPathComponent("absent")
        collection.configureSavedCopies(directory: saved, legacy: legacy)
        collection.load(saved)
        await collection.waitUntilIdle()
        XCTAssertEqual(log.occurrenceCount, 2)
        XCTAssertTrue(log.details.contains(broken.resolvingSymlinksInPath().path))
        XCTAssertTrue(log.details.contains(missing.appendingPathComponent(version + "/record.json").resolvingSymlinksInPath().path))
        XCTAssertEqual(try Data(contentsOf: broken), bytes)
    }

    func testDamagedFragmentIsReportedWithoutHidingValidRecords() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
        let record = FragmentRecord(name: "Good", tags: [], anchor: .zero, clipboard: value)
        let good = try FragmentLibrary.save(record, to: folder)
        let bad = folder.appendingPathComponent("broken.json")
        let bytes = Data("{broken".utf8)
        try bytes.write(to: bad)
        let catalog = try FragmentLibrary.catalog(at: folder, legacy: folder.appendingPathComponent("absent"))
        XCTAssertEqual(catalog.items.map { $0.file.resolvingSymlinksInPath() }, [good.resolvingSymlinksInPath()])
        XCTAssertEqual(catalog.issues.map { $0.file.resolvingSymlinksInPath() }, [bad.resolvingSymlinksInPath()])
        XCTAssertEqual(try FragmentLibrary.list(at: folder, legacy: folder.appendingPathComponent("absent")).map(\.name), ["Good"])
        XCTAssertEqual(try Data(contentsOf: bad), bytes)
    }

    private let stone = BlockState(name: "minecraft:stone", properties: [:])
    private func folder() throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        return file
    }
    func testBedrockEndianTypesAndUnicode() throws {
        let root: NBT = .compound([
            "text": .string("A\u{0}猫🧱"), "short": .short(-123), "long": .long(-987_654_321), "float": .float(1.25), "double": .double(-2.5),
            "array": .ints([-1, 0, 123456]), "longs": .longs([0, .max]),
        ])
        let bytes = try NBTWriter.encode(root, littleEndian: true)
        var reader = NBTReader(bytes, littleEndian: true)
        XCTAssertEqual(try reader.read(), root)
        XCTAssertTrue(bytes.contains(0xf0))
        var java = NBTReader(try NBTWriter.encode(root))
        XCTAssertEqual(try java.read(), root)
    }
    func testBedrockSparseAxisOrderAndNativeUnknownMetadata() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let value = BlockClipboard(
            dataVersion: 3953, size: SIMD3(2, 2, 3), palette: [stone, BlockState.air], indices: [0, 1, .max, 0, 1, 0, 1, 0, 0, 1, 0, .max], objects: [])
        guard case .compound(var fields) = try BedrockDocument.root(value) else { return XCTFail() }
        fields["Unknown"] = .string("Preserved")
        let root = NBT.compound(fields)
        let input = folder.appendingPathComponent("source.mcstructure")
        let output = folder.appendingPathComponent("copy.mcstructure")
        try StructureFormat.writeRoot(root, to: input)
        let restored = try StructureFormat.read(input)
        XCTAssertEqual(restored.indices, value.indices)
        XCTAssertEqual(restored.palette, value.palette)
        _ = try StructureConversion.convert(input, to: output)
        XCTAssertEqual(try StructureFormat.decode(Data(contentsOf: output), format: .mcstructure), root)
        XCTAssertThrowsError(try BedrockStates.java(.compound(["name": .string("unknown:block"), "states": .compound([:])])))
    }
    func testLegacyIDsAndExtendedIDsRejectWithoutGuessing() throws {
        let root: NBT = .compound([
            "Materials": .string("Alpha"), "Width": .short(2), "Height": .short(1), "Length": .short(1), "Blocks": .bytes(Data([35, 17])),
            "Data": .bytes(Data([14, 5])),
        ])
        let value = try LegacySchematic.read(root)
        XCTAssertEqual(value.palette[0].name, "minecraft:red_wool")
        XCTAssertEqual(value.palette[1], BlockState(name: "minecraft:spruce_log", properties: ["axis": "x"]))
        XCTAssertThrowsError(try LegacySchematic.state(4095, data: 0))
    }
    func testNBTBatchPreservesTypesAndPassengers() throws {
        let node: NBT = .compound(["id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]), "Health": .float(10)])
        var value = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [stone], indices: [0], objects: [], entities: [node])
        value = try NBTEditing.replacing(value, path: "Health", literal: "20f")
        XCTAssertEqual(value.entities?.first?["Health"], .float(20))
        XCTAssertThrowsError(try NBTEditing.replacing(value, path: "Health", literal: "20"))
        XCTAssertThrowsError(try NBTEditing.replacing(value, path: "Missing", literal: "20f"))
        let array: NBT = .compound(["values": .bytes(Data([0, 255]))])
        XCTAssertEqual(try NBTPath("values[1]").replacing(in: array, with: .byte(4))["values"], .bytes(Data([0, 4])))
    }
    func testEntityTransformPositionMotionYawAndPassengerRoundTrip() throws {
        let node: NBT = .compound([
            "id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(0.25), .double(0.5), .double(1.75)]),
            "Rotation": .list(type: 5, [.float(30), .float(15)]), "Motion": .list(type: 6, [.double(1), .double(0), .double(-2)]),
        ])
        var result = node
        var size = SIMD3(2, 3, 4)
        for _ in 0..<4 {
            let transform = BlockTransform(axis: .y, mirror: false)
            result = try transform.entity(result, size: size)
            size = SIMD3(size.z, size.y, size.x)
        }
        XCTAssertEqual(try EntityTree.position(result), try EntityTree.position(node))
        XCTAssertEqual(result["Motion"], node["Motion"])
        XCTAssertEqual(result["Rotation"]?.items[0].number ?? 0, 30, accuracy: 0.0001)
        let mirror = BlockTransform(axis: .x, mirror: true)
        XCTAssertEqual(try EntityTree.position(mirror.entity(mirror.entity(node, size: size), size: size)), try EntityTree.position(node))
    }
    func testDimensionResolutionKeepsWorldRootAndRejectsRandomSubdirectory() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: root.appendingPathComponent("level.dat"))
        let nether = root.appendingPathComponent("DIM-1")
        try FileManager.default.createDirectory(at: nether.appendingPathComponent("region"), withIntermediateDirectories: true)
        let dimension = try WorldDirectory(nether)
        XCTAssertEqual(dimension.root.path, root.path)
        XCTAssertEqual(dimension.dimension.id, "minecraft:the_nether")
        XCTAssertEqual(try dimension.dimensions().map(\.id), ["minecraft:the_nether"])
        XCTAssertThrowsError(try WorldDirectory(root.appendingPathComponent("arbitrary")))
    }
    func testFragmentsRetainSparseCellsAndAnchor() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [stone], indices: [.max, 0], objects: [])
        let record = FragmentRecord(name: "Test", tags: ["wall"], anchor: BlockPosition(x: 1, y: 0, z: 0), clipboard: value)
        let file = try FragmentLibrary.save(record, to: folder)
        let copy = try FragmentLibrary.load(file)
        XCTAssertEqual(copy.clipboard.indices, value.indices)
        XCTAssertEqual(copy.anchor, record.anchor)
        XCTAssertEqual(try FragmentLibrary.list(at: folder, legacy: folder.appendingPathComponent("absent")).count, 1)
    }
}

extension CompletionTests {
    func testFlatFluidsMergeWithoutChangingHeight() throws {
        let shape = FluidSurface.flag | (0..<4).reduce(UInt32(0)) { $0 | 113 << ($1 * 7) }
        let quads = (0..<256).map { i in
            TerrainQuad(position: UInt32(i % 16) | 2048 << 8 | UInt32(i / 16) << 24, surface: 3 << 16 | 2 << 19, tint: .max, shape: shape)
        }
        let merged = QuadMerge.merge(quads)
        XCTAssertEqual(merged.count, 1)
        let face = try SurfaceMesh.unpack(merged[0], offset: .zero, models: [])
        for point in face.points { XCTAssertEqual(point.y, Float(113) / 127, accuracy: 0.00001) }
        XCTAssertEqual(Set(face.points.map(\.x)), [0, 16])
        XCTAssertEqual(Set(face.points.map(\.z)), [0, 16])
        let packet = TerrainPacket(
            address: ColumnAddress(x: 0, z: 0), opaque: [], translucent: merged, minimumY: 0, maximumY: 1, sourceFingerprint: 0, approximateStates: [])
        let bytes = try XCTUnwrap(TerrainPacketCodec.encode(packet))
        XCTAssertEqual(try TerrainPacketCodec.decode(bytes, address: packet.address, layerCount: 1).translucent.count, 1)
    }
    func testTextureMapKeepsBlockCoordinatesWhenZoomed() throws {
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [stone], indices: [0], objects: [])
        let columns = try ClipboardColumns.build(value)
        let bounds = value.selection(at: BlockPosition.zero)
        let geometry = MapGeometry(bounds: bounds, projection: .top, mode: .surface, plane: 0)
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let map = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
        let pixels = try MapTextureRaster.build(map, geometry: geometry, columns: columns, materials: materials, scale: 8)
        let frame = MapFrame(origin: bounds.lower.column, width: 1, pixels: pixels, loaded: 1, total: 1, geometry: geometry, depths: map.depths, pixelScale: 8)
        XCTAssertEqual(frame.imageWidth, 8)
        XCTAssertEqual(pixels.count, 256)
        XCTAssertEqual(frame.position(x: 0.75, z: 0.25), bounds.lower)
        XCTAssertEqual(frame.coordinates(bounds.lower), SIMD2(0.5, 0.5))
    }
    func testVanillaCatalogCompletesAndValidatesAllBlockDefaults() throws {
        let catalog = try BlockCatalog.shared.get()
        XCTAssertEqual(catalog.blocks.count, 1060)
        let stairs = try catalog.state("oak_stairs[facing=east]")
        XCTAssertEqual(stairs.properties, ["facing": "east", "half": "bottom", "shape": "straight", "waterlogged": "false"])
        for (name, definition) in catalog.blocks {
            XCTAssertEqual(try catalog.state(name).properties, definition.defaults)
            for (key, value) in definition.defaults { XCTAssertTrue(definition.properties[key]?.contains(value) == true) }
        }
        XCTAssertThrowsError(try catalog.state("oak_stairs[facing=up]"))
    }
    func testNewColumnsStayInMemoryUntilSaveAndUndoInTheSameSession() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "LevelName": .string("Growth test")])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: root.appendingPathComponent("level.dat"))
        let store = WorldStore(world: root)
        let document = WorldDocument(world: root, persistence: DocumentPersistence.world(root), sourcesChanged: { await store.refresh($0, affected: $1) }) {
            try await store.documentSource($0)
        }
        let p = BlockPosition(x: -1, y: 70, z: 33)
        let selection = BlockSelection(p, p)
        _ = try await document.createColumns(selection, id: UUID())
        XCTAssertNil(try AnvilReader(world: root).read(p.column))
        _ = try await document.fill(selection, with: stone, id: UUID())
        let restored = WorldDocument(world: root, persistence: DocumentPersistence.world(root)) { try await store.documentSource($0) }
        let pending = try await restored.column(p.column)
        XCTAssertNil(pending)
        let fresh = await restored.status()
        XCTAssertFalse(fresh.canUndo)
        XCTAssertFalse(fresh.canRedo)
        _ = try await document.save()
        XCTAssertEqual(try AnvilReader(world: root).read(p.column)?.sections[p.section]?.state(p.x & 15, p.y & 15, p.z & 15), stone)
        _ = try await document.undo(id: UUID())
        _ = try await document.save()
        XCTAssertTrue(try AnvilReader(world: root).read(p.column)?.sections[p.section]?.state(p.x & 15, p.y & 15, p.z & 15).isAir == true)
        let editing = await EditingSession(document: document) { _ in }
        await editing.refreshStatus()
        await expectSelectiveUndoRestriction(.chunkCreation, in: editing)
        await editing.finish()
    }
}

extension CompletionTests {
    func testInventorySlotsPreserveNBTTypesAndComponents() throws {
        let components: NBT = .compound(["minecraft:custom_name": .string("Precious")])
        let root: NBT = .compound([
            "id": .string("minecraft:chest"),
            "Items": .list(type: 10, [.compound(["Slot": .byte(4), "id": .string("minecraft:diamond"), "count": .int(3), "components": components])]),
        ])
        let changed = try InventoryEditing.update(root, slot: 4, item: "diamond", count: 8, dataVersion: 3955)
        let entry = try XCTUnwrap(changed["Items"]?.items.first)
        XCTAssertEqual(entry["count"], .int(8))
        XCTAssertEqual(entry["components"], components)
        XCTAssertEqual(try InventoryEditing.update(changed, slot: 4, item: "diamond", count: 0, dataVersion: 3955)["Items"], .list(type: 10, []))
        let old = try InventoryEditing.update(.compound([:]), slot: 0, item: "stone", count: 64, dataVersion: 1343)
        XCTAssertEqual(old["Items"]?.items.first?["Count"], .byte(64))
    }
    func testAlternatePalettesRetainPerCellVariantsWhenEditing() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("variants.nbt")
        let output = root.appendingPathComponent("edited.nbt")
        let dirt = BlockState(name: "minecraft:dirt", properties: [:])
        let gold = BlockState(name: "minecraft:gold_block", properties: [:])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [stone, dirt], indices: [0, 1], objects: [])
        guard case .compound(var fields) = try StructureFormat.root(value, spongeVersion: nil) else { return XCTFail() }
        fields["palette"] = nil
        fields["palettes"] = .list(type: 9, [.list(type: 10, [stone.nbt, stone.nbt]), .list(type: 10, [dirt.nbt, gold.nbt])])
        try StructureFormat.writeRoot(.compound(fields), to: input)
        let source = try StructureSource(file: input)
        try source.export(source.clipboard, to: output)
        let written = try StructureFormat.decode(Data(contentsOf: output), format: .nbt)
        let alternate = try StructureFormat.read(written, paletteIndex: 1)
        XCTAssertEqual(alternate.state(BlockPosition.zero), dirt)
        XCTAssertEqual(alternate.state(BlockPosition(x: 1, y: 0, z: 0)), gold)
    }
    func testFluidHeightsAgreeAcrossColumnsAndReachExport() throws {
        let water = (0...7).map { BlockState(name: "minecraft:water", properties: ["level": String($0)]) }
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(18, 1, 2), palette: water, indices: (0..<36).map { UInt32($0 % 18 == 16 ? 5 : 0) }, objects: [])
        let materials = MaterialLibrary(textures: [TexturePixels(name: "water", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["water_still": 0])
        let columns = try ClipboardColumns.build(value)
        let left = ColumnAddress(x: 0, z: 0)
        let right = ColumnAddress(x: 1, z: 0)
        let a = TerrainMesher.build(columns[left]!, neighbors: [right: columns[right]!], materials: materials)
        let b = TerrainMesher.build(columns[right]!, neighbors: [left: columns[left]!], materials: materials)
        let qa = try XCTUnwrap(a.translucent.first { $0.surface >> 16 & 7 == 3 && $0.position & 255 == 15 && $0.position >> 24 == 0 })
        let qb = try XCTUnwrap(b.translucent.first { $0.surface >> 16 & 7 == 3 && $0.position & 255 == 0 && $0.position >> 24 == 0 })
        for z: Float in [0, 1] { XCTAssertEqual(FluidSurface.height(qa.shape, x: 1, z: z), FluidSurface.height(qb.shape, x: 0, z: z)) }
        let face = try SurfaceMesh.unpack(qb, offset: .zero, models: [])
        XCTAssertTrue(face.points.allSatisfy { $0.y > 0 && $0.y < 1 })
        let record = try XCTUnwrap(TerrainPacketCodec.encode(b))
        XCTAssertEqual(try TerrainPacketCodec.decode(record, address: right, layerCount: 1).translucent.map(\.shape), b.translucent.map(\.shape))
        XCTAssertEqual(FluidKind.of(try BlockCatalog.resolve("oak_slab[waterlogged=true]")), 1)
    }
    func testAmbientCornerOcclusionAndBiomePacking() throws {
        var halo = [UInt32](repeating: 0, count: 18 * 18 * 18)
        let center = 9 + 9 * 18 + 9 * 324
        halo[center + 324 - 1] = 1
        halo[center + 324 + 18] = 1
        let packed = AmbientOcclusion.packed(face: 3, center: center, halo: halo, solid: [false, true])
        XCTAssertEqual(AmbientOcclusion.factor(packed, corner: 0), 0.4, accuracy: 0.0001)
        XCTAssertFalse(AmbientOcclusion.uniform(packed))
        let biome = try BiomePage.read(
            .compound(["palette": .list(type: 8, [.string("minecraft:plains"), .string("minecraft:swamp")]), "data": .longs([0xaaaa_aaaa_aaaa_aaaa])]))
        XCTAssertEqual(biome.name(0, 0, 0), "minecraft:plains")
        XCTAssertEqual(biome.name(4, 0, 0), "minecraft:swamp")
        XCTAssertThrowsError(try BiomePage.read(.compound(["palette": .list(type: 8, [.string("a"), .string("b")])])))
    }
    func testInstalledResourceFontHasCyrillicAndBiomeTints() throws {
        guard let jar = try? LaunchOptions([]).assetURL(), FileManager.default.fileExists(atPath: jar.path) else {
            throw XCTSkip("Installed Minecraft resources are unavailable")
        }
        let archive = try ZipArchive(url: jar)
        var atlas = try ObjectAtlas.load(archive)
        let glyphs = try BitmapFont.load(archive, atlas: &atlas)
        let biomes = try BiomeColors.load(archive)
        XCTAssertNotNil(glyphs[0x041c])
        XCTAssertNotNil(glyphs[0x0438])
        XCTAssertNotNil(glyphs[0x0440])
        XCTAssertNotEqual(biomes.entries["minecraft:plains"]?.grass, biomes.entries["minecraft:badlands"]?.grass)
        XCTAssertNotEqual(biomes.entries["minecraft:swamp"]?.water, biomes.entries["minecraft:plains"]?.water)
    }
    func testStructureGrowthNegativeOriginSaveAndUndo() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("structure.nbt")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 2, 2), palette: [stone], indices: [UInt32](repeating: 0, count: 8), objects: [])
        try StructureFormat.write(value, to: file)
        let source = try StructureSource(file: file)
        let store = WorldStore(world: file, structure: source)
        let document = WorldDocument(
            world: file, bounds: source.bounds, persistence: DocumentPersistence.structure(source), sourcesChanged: { await store.refresh($0, affected: $1) }
        ) { try await store.documentSource($0) }
        let extent = BlockSelection(BlockPosition(x: -2, y: -1, z: -2), BlockPosition(x: 2, y: 2, z: 2))
        _ = try await document.growStructure(to: extent, id: UUID())
        _ = try await document.save()
        let grown = try StructureSource(file: file)
        XCTAssertEqual(grown.bounds, extent)
        XCTAssertEqual(grown.clipboard.size, SIMD3(5, 4, 5))
        XCTAssertEqual(grown.clipboard.state(BlockPosition(x: 2, y: 1, z: 2)), stone)
        _ = try await document.undo(id: UUID())
        let undone = await document.bounds
        XCTAssertEqual(undone, source.bounds)
        _ = try await document.save()
        XCTAssertEqual(try StructureSource(file: file).bounds, source.bounds)
        let reopenedSource = try StructureSource(file: file)
        let reopenedStore = WorldStore(world: file, structure: reopenedSource)
        let reopened = WorldDocument(world: file, bounds: reopenedSource.bounds, persistence: DocumentPersistence.structure(reopenedSource)) {
            try await reopenedStore.documentSource($0)
        }
        let fresh = await reopened.status()
        XCTAssertFalse(fresh.canUndo)
        XCTAssertFalse(fresh.canRedo)
        _ = try await document.redo(id: UUID())
        let redone = await document.bounds
        XCTAssertEqual(redone, extent)
    }
    func testOmittedPocketsAndPlacementPreparationAreExplicit() throws {
        var indices = [UInt32](repeating: 0, count: 27)
        indices[13] = .max
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(3, 3, 3), palette: [stone], indices: indices, objects: [])
        XCTAssertEqual(try PlacementAnalysis.report(value).enclosedOmittedVolumes, [1])
        let result = try PlacementCleanup.prepare(value)
        XCTAssertTrue(result.state(BlockPosition(x: 1, y: 1, z: 1))?.isAir == true)
        XCTAssertEqual(value.indices[13], .max)
    }
}
