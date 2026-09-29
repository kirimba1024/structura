import XCTest
@testable import Structura

final class MigrationParityTests: XCTestCase {
    private let zero = BlockPosition(x: 0,y: 0,z: 0)
    private let stone = BlockState(name: "minecraft:stone",properties: [:])
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url,withIntermediateDirectories: true)
        return url
    }
    func testSQLiteHistoryRestoresUndoRedoAndPersistsAfterSave() async throws {
        let folder = try folder(); defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/LegacyProject.sqlite")
        let file = folder.appendingPathComponent("Recovered.nbt")
        try LegacyProjectImport.recover(fixture,to: file)
        let source = try StructureSource(file: file)
        XCTAssertNotNil(source.root["StructuraImportedHistory"],source.root["StructuraRecoveryNotice"]?.text ?? "")
        let store = WorldStore(world: file,structure: source),draft = DocumentDraft(world: file,directory: folder.appendingPathComponent("draft"))
        let document = WorldDocument(world: file,draft: draft,bounds: source.bounds,persistence: .structure(source),sourcesChanged: { await store.refresh($0) }) { try await store.documentSource($0) }
        try await document.restore()
        let status = await document.status()
        XCTAssertTrue(status.canUndo); XCTAssertFalse(status.canRedo); XCTAssertFalse(status.isDirty)
        _ = try await document.undo(id: UUID())
        let first = try await document.copy(source.bounds,id: UUID())
        XCTAssertEqual(first.state(zero)?.name,"minecraft:gold_block")
        XCTAssertNotEqual(first.state(BlockPosition(x: 19,y: 1,z: 2))?.name,"minecraft:glass")
        _ = try await document.undo(id: UUID())
        let initial = try await document.copy(source.bounds,id: UUID())
        XCTAssertEqual(initial.state(zero),stone)
        XCTAssertEqual(initial.objects.first?.data["Items"]?.items.first?["count"],.int(3))
        _ = try await document.save()
        let saved = try StructureSource(file: file)
        XCTAssertNil(saved.root["StructuraImportedHistory"])
        let reopened = WorldDocument(world: file,draft: draft,bounds: saved.bounds,persistence: .structure(saved),sourcesChanged: { await store.refresh($0) }) { try await store.documentSource($0) }
        try await reopened.restore()
        _ = try await reopened.redo(id: UUID()); _ = try await reopened.redo(id: UUID())
        let final = try await reopened.copy(saved.bounds,id: UUID())
        for i in final.indices.indices {
            let p = PlacementAnalysis.position(i,size: final.size)
            XCTAssertEqual(final.state(p),source.clipboard.state(p))
        }
        XCTAssertEqual(final.objects,source.clipboard.objects)
    }
    func testLegacySignsAndHangingEntitiesRetainTypedData() throws {
        let root: NBT = .compound(["Materials":.string("Alpha"),"Width":.short(1),"Height":.short(1),"Length":.short(1),"Blocks":.bytes(Data([63])),"Data":.bytes(Data([0])),
            "TileEntities":.list(type: 10,[.compound(["id":.string("Sign"),"x":.int(0),"y":.int(0),"z":.int(0),"Text1":.string("Hello Мир"),"Custom":.short(7)])]),
            "Entities":.list(type: 10,[.compound(["id":.string("Painting"),"TileX":.int(0),"TileY":.int(0),"TileZ":.int(0),"Direction":.byte(1),"Motive":.string("SkullAndRoses"),"Custom":.long(42)])])])
        let value = try LegacySchematic.read(root)
        XCTAssertEqual(value.objects.first?.data["id"],.string("minecraft:sign"))
        XCTAssertEqual(value.objects.first?.data["Custom"],.short(7))
        XCTAssertTrue(value.objects.first?.data["front_text"]?["messages"]?.items.first?.text?.contains("Hello Мир") == true)
        XCTAssertEqual(value.entities?.first?["id"],.string("minecraft:painting"))
        XCTAssertEqual(value.entities?.first?["Facing"],.byte(4))
        XCTAssertEqual(value.entities?.first?["variant"],.string("minecraft:skull_and_roses"))
        XCTAssertEqual(value.entities?.first?["Custom"],.long(42))
    }
    func testCopyAndRotationTransformSleepingLeashAndPortalAnchors() throws {
        let entity: NBT = .compound(["id":.string("minecraft:fox"),"Pos":.list(type: 6,[.double(1),.double(2),.double(3)]),
            "SleepingX":.int(1),"SleepingY":.int(2),"SleepingZ":.int(3),"Leash":.compound(["X":.int(1),"Y":.int(2),"Z":.int(3)])])
        let moved = try XCTUnwrap(EntityTree.translated([entity],by: SIMD3(4,5,6)).first)
        XCTAssertEqual(moved["SleepingX"],.int(5)); XCTAssertEqual(moved["Leash"]?["Z"],.int(9))
        let rotated = try BlockTransform(axis: .y,mirror: false).entity(entity,size: SIMD3(8,8,8))
        XCTAssertEqual(rotated["SleepingX"],.int(4)); XCTAssertEqual(rotated["Leash"]?["Z"],.int(1))
        let portal = BlockEntity(position: zero,data: .compound(["id":.string("minecraft:end_gateway"),"ExitPortal":.compound(["X":.int(1),"Y":.int(2),"Z":.int(3)])]))
        let transformed = try BlockTransform(axis: .y,mirror: false).blockEntity(portal,size: SIMD3(8,8,8))
        XCTAssertEqual(transformed.data["ExitPortal"]?["X"],.int(4))
    }
    func testDiagonalComponentsAndMinimumFilterPreserveEntitiesAndObjects() throws {
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(3,3,3),palette: [stone,BlockFill.air],indices: (0..<27).map { [0,13,26].contains($0) ? 0 : 1 },objects: [])
        XCTAssertEqual(try ComponentFilter.components(value).map(\.count),[3])
        XCTAssertEqual(try ComponentFilter.components(value,connectivity: 6).map(\.count),[1,1,1])
        XCTAssertEqual(try ComponentFilter.keeping(value,minimum: 3).indices.filter { $0 == 0 }.count,3)
        XCTAssertTrue(try ComponentFilter.keeping(value,minimum: 4).indices.allSatisfy { $0 == 1 })
        let color = try XCTUnwrap(PaletteColourReport.measure(value,colors: [stone.identifier:SIMD3(1,0,0)]))
        XCTAssertEqual(color.luminanceMean,0.299,accuracy: 0.000001); XCTAssertEqual(color.warmShare,1)
    }
    func testMapRasterKeepsSlabGeometryAndTransparentCoverage() throws {
        let face = SurfaceFace(points: [SIMD3(0,0,0),SIMD3(1,0,0),SIMD3(1,0.5,0),SIMD3(0,0.5,0)],uv: [SIMD2(0,1),SIMD2(1,1),SIMD2(1,0),SIMD2(0,0)],texture: 0,color: SIMD4(repeating: 1))
        let materials = MaterialLibrary(textures: [.init(name: "white",rgba: [UInt8](repeating: 255,count: 1024))],layers: [:])
        let tile = try OrthographicRaster.tile(SurfaceMesh(faces: [face],limitations: []),materials: materials,projection: .north,side: 8)
        XCTAssertEqual(stride(from: 3,to: tile.pixels.count,by: 4).filter { tile.pixels[$0] == 255 }.count,32)
        XCTAssertEqual(tile.pixels[3],0); XCTAssertEqual(tile.pixels[(7*8)*4+3],255)
    }
    func testUnihexAndSpaceProvidersLoadFromNestedResourceArchive() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Fonts.zip")
        let archive = try ZipArchive(url: fixture)
        var atlas = ObjectAtlas(width: 2048,height: 1,pixels: [UInt8](repeating: 0,count: 8192),tiles: [:])
        let glyphs = try BitmapFont.load(archive,atlas: &atlas)
        XCTAssertEqual(glyphs[32]?.advance,6); XCTAssertEqual(glyphs[0x200b]?.advance,0)
        let glyph = try XCTUnwrap(glyphs[65])
        XCTAssertEqual(glyph.height,8); XCTAssertEqual(glyph.ascent,7)
        XCTAssertNotNil(atlas.tiles[glyph.texture]); XCTAssertTrue(atlas.pixels.contains(255))
    }

    func testHistoricalJavaAndBedrockSchemasTranslateWithStrictLossChecks() throws {
        let source = BlockClipboard(dataVersion: 2567,size: SIMD3(2,1,1),palette: [try BlockState(identifier: "minecraft:grass_path"),try BlockState(identifier: "minecraft:grass")],indices: [0,1],objects: [])
        let result = try JavaTranslation.upgrade(source)
        XCTAssertEqual(result.value.dataVersion,3955); XCTAssertTrue(result.warnings.isEmpty)
        XCTAssertEqual(result.value.state(zero)?.name,"minecraft:dirt_path")
        XCTAssertEqual(result.value.state(BlockPosition(x: 1,y: 0,z: 0))?.name,"minecraft:short_grass")
        let bedrock: NBT = .compound(["name":.string("minecraft:stone"),"version":.int(17563649),"states":.compound(["material":.string("granite")])])
        XCTAssertEqual(try BedrockStates.java(bedrock).name,"minecraft:granite")
        XCTAssertThrowsError(try BedrockStates.java(.compound(["name":.string("minecraft:stone"),"version":.int(Int32.max),"states":.compound([:])])))
        XCTAssertEqual(try BedrockTranslation.historical.get().count,18)
        XCTAssertEqual(try JavaTranslation.shared.get().versions.count,30)
    }

    func testBedrockContainerConversionKeepsOriginalTypedPayload() throws {
        let chest = try BlockCatalog.resolve("chest")
        let object = BlockEntity(position: zero,data: .compound(["id":.string("minecraft:chest"),"Custom":.long(123456789),"Items":.list(type: 10,[.compound(["Slot":.byte(2),"id":.string("minecraft:diamond"),"count":.int(7)])])])).moved(to: zero)
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(repeating: 1),palette: [chest],indices: [0],objects: [object])
        XCTAssertThrowsError(try BedrockDocument.root(value))
        let root = try BedrockDocument.root(value,allowLoss: true),document = try BedrockDocument(root)
        XCTAssertFalse(document.warnings.isEmpty)
        let restored = try document.clipboard(allowLoss: true)
        XCTAssertEqual(restored.objects.first?.data["Items"]?.items.first?["Slot"],.byte(2))
        XCTAssertEqual(restored.objects.first?.data["Items"]?.items.first?["count"],.int(7))
        XCTAssertEqual(restored.objects.first?.data["StructuraBedrockNBT"]?["StructuraJavaNBT"]?["Custom"],.long(123456789))
    }

    func testLightNibbleOrderAndBiomeBoundaryBlending() throws {
        var bytes = Data(repeating: 0,count: 2048); bytes[0] = 0xf3
        let light = try LightPage(.compound(["SkyLight":.bytes(bytes),"BlockLight":.bytes(Data(repeating: 0x72,count: 2048))]))
        XCTAssertEqual(light.sample(0,0,0),0x32); XCTAssertEqual(light.sample(1,0,0),0xf7)
        XCTAssertLessThan(VoxelLighting.factor(0),VoxelLighting.factor(7)); XCTAssertEqual(VoxelLighting.factor(0xf0),1)
        XCTAssertThrowsError(try LightPage(.compound(["SkyLight":.bytes(Data([1]))])))
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(32,1,1),palette: [stone],indices: [UInt32](repeating: 0,count: 32),objects: [])
        var columns = try value.columns()
        let a = ColumnAddress(x: 0,z: 0),b = ColumnAddress(x: 1,z: 0)
        columns[a]?.biomes = [0:BiomePage(palette: ["red"],indices: [UInt16](repeating: 0,count: 64))]
        columns[b]?.biomes = [0:BiomePage(palette: ["blue"],indices: [UInt16](repeating: 0,count: 64))]
        let colors = BiomeColors(entries: ["red":.init(grass: 0xff0000ff,foliage: 0xff0000ff,water: 0xff0000ff),"blue":.init(grass: 0xffff0000,foliage: 0xffff0000,water: 0xffff0000)])
        let blended = BiomeBlend.tint(try BlockCatalog.resolve("grass_block"),at: BlockPosition(x: 15,y: 0,z: 8),column: columns[a]!,neighbors: [b:columns[b]!],colors: colors,otherwise: 0xff0000ff)
        XCTAssertEqual(blended & 255,153); XCTAssertEqual(blended >> 16 & 255,102)
    }

    func testSixteenJavaFormatPairsSurviveThreeCycles() throws {
        let folder = try folder(); defer { try? FileManager.default.removeItem(at: folder) }
        let object = BlockEntity(position: zero,data: .compound(["id":.string("minecraft:chest"),"Test":.short(12)])).moved(to: zero)
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(2,1,1),palette: [try BlockCatalog.resolve("chest"),stone],indices: [0,1],objects: [object])
        for from in ["nbt","snbt","schem","litematic"] { for to in ["nbt","snbt","schem","litematic"] {
            var current = folder.appendingPathComponent("start-\(from)-\(to).\(from)")
            try StructureFormat.write(value,to: current)
            for cycle in 0..<3 {
                let target = folder.appendingPathComponent("\(from)-\(to)-\(cycle).\(to)")
                _ = try StructureConversion.convert(current,to: target,strict: false)
                let roundtrip = folder.appendingPathComponent("back-\(from)-\(to)-\(cycle).\(from)")
                _ = try StructureConversion.convert(target,to: roundtrip,strict: false)
                let restored = try StructureFormat.read(roundtrip)
                XCTAssertEqual(restored.state(zero),value.state(zero)); XCTAssertEqual(restored.state(BlockPosition(x: 1,y: 0,z: 0)),stone)
                XCTAssertEqual(restored.objects,value.objects)
                current = roundtrip
            }
        } }
    }

    func testNearlyNineHundredThousandBlocksApplyUndoAndRedoAsOneAction() async throws {
        let folder = try folder(); defer { try? FileManager.default.removeItem(at: folder) }
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(repeating: 96),palette: [BlockFill.air],indices: [UInt32](repeating: 0,count: 96*96*96),objects: [])
        let columns = try value.columns(),bounds = value.selection(at: zero)
        let document = WorldDocument(world: folder,draft: DocumentDraft(world: folder,directory: folder.appendingPathComponent("drafts")),bounds: bounds) { address in
            columns[address].map { DocumentSource(column: $0,digest: Data([1])) }
        }
        try await document.restore()
        let change = try await document.fill(bounds,with: stone,id: UUID())
        XCTAssertEqual(change.changedBlocks,884736)
        _ = try await document.undo(id: UUID())
        let undone = await document.snapshot(); XCTAssertEqual(undone.pageCount,0)
        _ = try await document.redo(id: UUID())
        let redone = await document.snapshot(); XCTAssertEqual(redone.pageCount,216)
        XCTAssertEqual(redone.column(columns[ColumnAddress(x: 5,z: 5)]!).sections[5]?.state(15,15,15),stone)
    }

    func testCancellationDuringSourceReadNeverCommitsLatePages() async throws {
        let folder = try folder(); defer { try? FileManager.default.removeItem(at: folder) }
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(repeating: 16),palette: [BlockFill.air],indices: [UInt32](repeating: 0,count: 4096),objects: [])
        let column = try XCTUnwrap(value.columns()[ColumnAddress(x: 0,z: 0)]),gate = HistoryReadGate()
        let draft = DocumentDraft(world: folder,directory: folder.appendingPathComponent("drafts"))
        let document = WorldDocument(world: folder,draft: draft) { _ in
            await gate.read(); return DocumentSource(column: column,digest: Data([1]))
        }
        try await document.restore()
        let id = UUID(),selection = value.selection(at: zero),block = stone
        let pending = Task { try await document.fill(selection,with: block,id: id) }
        await gate.started()
        let accepted = await document.cancel(id); XCTAssertTrue(accepted)
        await gate.release()
        do { _ = try await pending.value; XCTFail("Cancelled edit was committed") } catch is CancellationError {} catch { XCTFail("Unexpected cancellation error: \(error)") }
        let status = await document.status()
        XCTAssertFalse(status.canUndo); XCTAssertEqual(status.editedPages,0); XCTAssertFalse(FileManager.default.fileExists(atPath: draft.file.path))
    }

    func testEntityDeletionHasRedGhostAndCountsTheChange() throws {
        let face: [[Float]] = [[0,0,0,0,0],[1,0,0,1,0],[1,1,0,1,1],[0,1,0,0,1]]
        let atlas = ObjectAtlas(width: 1,height: 1,pixels: [255,255,255,255],tiles: ["pig":AtlasTile(origin: .zero,size: SIMD2(repeating: 1))])
        let objects = ObjectModels(glyphs: [:],atlas: atlas,fingerprint: Data(),version: "1.21.1",creatures: ["pig":CreatureModel(layer: "PIG",texture: "pig")],models: ["PIG":[face]],blocks: [:],bakedBlocks: [:],properties: [:])
        let materials = MaterialLibrary(textures: [TexturePixels(name: "white",rgba: [UInt8](repeating: 255,count: 1024))],layers: [:],objects: objects)
        let entity: NBT = .compound(["id":.string("minecraft:pig"),"Pos":.list(type: 6,[.double(0.5),.double(0),.double(0.5)])])
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(1,3,1),palette: [BlockFill.air],indices: [0,0,0],objects: [],entities: [entity])
        let preview = try PreviewGeometry.build([RegionEdit(selection: value.selection(at: zero),state: BlockFill.air,removeEntities: true)],columns: value.columns(),materials: materials)
        XCTAssertEqual(preview.changedCells,1); XCTAssertFalse(preview.vertices.isEmpty)
        XCTAssertTrue(preview.vertices.allSatisfy { $0.texture.w == 1 })
    }

    func testYoungModelHierarchiesMatchMinecraftRenderedGeometry() throws {
        struct Catalog: Decodable {
            let models: [String:[[[Float]]]]
            let parts: [String:ModelPart]
        }
        let file = try XCTUnwrap(Bundle.main.url(forResource: "ObjectModels",withExtension: "json"))
        let catalog = try JSONDecoder().decode(Catalog.self,from: Data(contentsOf: file))
        let names = catalog.parts.keys.filter { $0.hasSuffix("_BABY") }
        XCTAssertGreaterThan(names.count,30)
        func vertices(_ faces: [[[Float]]]) -> [SIMD3<Float>] {
            faces.flatMap { $0.map { SIMD3($0[0],$0[1],$0[2]) } }.sorted {
                if abs($0.x-$1.x) > 0.0001 { return $0.x < $1.x }
                if abs($0.y-$1.y) > 0.0001 { return $0.y < $1.y }
                return $0.z < $1.z
            }
        }
        for name in names {
            let actual = vertices(ArticulatedModel.faces(catalog.parts[name]!,data: .compound([:])))
            let expected = vertices(try XCTUnwrap(catalog.models[name]))
            XCTAssertEqual(actual.count,expected.count,name)
            for (a,b) in zip(actual,expected) {
                XCTAssertEqual(a.x,b.x,accuracy: 0.001,name)
                XCTAssertEqual(a.y,b.y,accuracy: 0.001,name)
                XCTAssertEqual(a.z,b.z,accuracy: 0.001,name)
            }
        }
        let zombie = try XCTUnwrap(catalog.parts["ZOMBIE_OUTER_ARMOR_BABY"])
        let head = ArticulatedModel.faces(zombie,data: .compound([:]),only: ["head","hat"])
        XCTAssertFalse(head.isEmpty)
        XCTAssertLessThan(head.count,ArticulatedModel.faces(zombie,data: .compound([:])).count)
    }
}

private actor HistoryReadGate {
    private var didStart = false
    private var entry: CheckedContinuation<Void,Never>?
    private var exit: CheckedContinuation<Void,Never>?
    func read() async {
        didStart = true; entry?.resume(); entry = nil
        await withCheckedContinuation { exit = $0 }
    }
    func started() async {
        if didStart { return }
        await withCheckedContinuation { entry = $0 }
    }
    func release() { exit?.resume(); exit = nil }
}
