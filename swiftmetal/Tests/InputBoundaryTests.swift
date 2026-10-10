import XCTest
@testable import Structura

final class InputBoundaryTests: XCTestCase {
    private func clipboard(_ size: SIMD3<Int> = SIMD3(repeating: 1)) -> BlockClipboard {
        BlockClipboard(dataVersion: 3955,size: size,palette: [.air],indices: Array(repeating: 0,count: size.x*size.y*size.z),objects: [])
    }

    func testPreviewRejectsMismatchedDimensionsAndDuplicateObjects() throws {
        let value = clipboard(),materials = MaterialLibrary(textures: [],layers: [:])
        XCTAssertThrowsError(try PreviewGeometry.build(before: value,after: clipboard(SIMD3(2,1,1)),origin: .zero,materials: materials))
        let object = BlockEntity(position: .zero,data: .compound(["id":.string("minecraft:chest")]))
        let duplicate = BlockClipboard(dataVersion: 3955,size: value.size,palette: value.palette,indices: value.indices,objects: [object,object])
        XCTAssertThrowsError(try PreviewGeometry.build(before: duplicate,after: value,origin: .zero,materials: materials))
        XCTAssertEqual(try PreviewGeometry.build(before: value,after: value,origin: .zero,materials: materials).changedCells,0)
    }

    func testReplacementRejectsWrongCellCountAndDuplicatePalette() throws {
        let value = clipboard()
        for states: [BlockState?] in [[],[.air,.air]] { XCTAssertThrowsError(try PlacementAnalysis.replacing(value,states: states)) }
        let duplicate = BlockClipboard(dataVersion: 3955,size: value.size,palette: [.air,.air],indices: [0],objects: [])
        XCTAssertThrowsError(try PlacementAnalysis.replacing(duplicate,states: [.air]))
        XCTAssertEqual(try PlacementAnalysis.replacing(value,states: [.air]).indices,[0])
    }

    func testLitematicCoverageRejectsInvalidRegionBounds() throws {
        for (low,span) in [(SIMD3(-1,0,0),SIMD3(repeating: 1)),(SIMD3.zero,SIMD3(2,1,1)),
                           (SIMD3(Int.max,0,0),SIMD3(repeating: 1)),(SIMD3.zero,SIMD3(0,1,1))] {
            XCTAssertThrowsError(try LitematicCoverage.additions(clipboard(),occupied: [(low,span)]))
        }
        XCTAssertTrue(try LitematicCoverage.additions(clipboard(),occupied: [(.zero,SIMD3(repeating: 1))]).isEmpty)
    }

    func testLitematicGrowthRejectsExtremeTickCoordinatesAndOffsets() throws {
        let value = clipboard(),grown = clipboard(SIMD3(2,1,1)),path = NBTPath(components: [.key("Regions"),.key("Selection"),.key("PendingBlockTicks")])
        let root = try LitematicFormat.root(value)
        func withTicks(_ ticks: NBT) throws -> NBT {
            let region = NBTPath(components: [.key("Regions"),.key("Selection")])
            guard case .compound(var fields)? = region.value(in: root) else { throw WorldError.invalid("Missing test region") }
            fields["PendingBlockTicks"] = ticks
            return try region.replacing(in: root,with: .compound(fields))
        }
        for coordinate in [Int64.max,Int64(Int32.max)] {
            let ticks: NBT = .list(type: 10,[.compound(["x":.long(coordinate),"y":.int(0),"z":.int(0)])])
            let malformed = try withTicks(ticks)
            XCTAssertThrowsError(try LitematicFormat.updating(malformed,with: grown,offset: SIMD3(-1,0,0)))
            XCTAssertEqual(path.value(in: malformed),ticks)
        }
        for offset in [Int.min,Int.max] { XCTAssertThrowsError(try LitematicFormat.updating(root,with: grown,offset: SIMD3(offset,0,0))) }
        let ticks: NBT = .list(type: 10,[.compound(["x":.int(0),"y":.int(0),"z":.int(0),"custom":.string("keep")])])
        let valid = try withTicks(ticks)
        let updated = try LitematicFormat.updating(valid,with: grown,offset: SIMD3(-1,0,0))
        XCTAssertEqual(path.value(in: updated)?.items.first?["x"],.int(1))
        XCTAssertEqual(path.value(in: updated)?.items.first?["custom"],.string("keep"))
    }

    func testBedrockConversionRejectsUnrepresentableCountsAndCoordinates() throws {
        let state = BlockState(name: "minecraft:chest",properties: [:])
        let invalid: NBT = .compound(["id":.string("Chest"),"Items":.list(type: 10,[.compound(["Name":.string("minecraft:stone"),"Count":.long(Int64.max)])])])
        XCTAssertThrowsError(try BedrockObjectNBT.java(invalid,at: .zero,state: state))
        XCTAssertThrowsError(try BedrockObjectNBT.bedrock(BlockEntity(position: .init(x: Int.max,y: 0,z: 0),data: .compound(["id":.string("minecraft:chest")]))))
        let valid = try NBTPath(components: [.key("Items"),.index(0),.key("Count")]).replacing(in: invalid,with: .long(64))
        let converted = try BedrockObjectNBT.java(valid,at: .zero,state: state)
        XCTAssertEqual(converted.data["Items"]?.items.first?["count"],.int(64))
        XCTAssertEqual(converted.data["StructuraBedrockNBT"],valid)
    }

    func testBedrockImportRejectsExtremeCoordinatesBeforeWritingNBT() throws {
        let state = BlockState(name: "minecraft:chest",properties: [:])
        let node: NBT = .compound(["id":.string("Chest"),"custom":.string("keep")])
        for axis in 0..<3 { for extreme in [Int.min,Int.max] {
            var coordinates = SIMD3<Int>.zero; coordinates[axis] = extreme
            let point = BlockPosition(x: coordinates.x,y: coordinates.y,z: coordinates.z)
            XCTAssertThrowsError(try BedrockObjectNBT.java(node,at: point,state: state))
        } }
        let point = BlockPosition(x: Int(Int32.max),y: 0,z: Int(Int32.min))
        let valid = try BedrockObjectNBT.java(node,at: point,state: state)
        XCTAssertEqual(valid.data["x"],.int(Int32.max)); XCTAssertEqual(valid.data["z"],.int(Int32.min))
        XCTAssertEqual(valid.data["custom"],.string("keep"))
    }

    func testExtremeSlimeSizesKeepBoundsFiniteWithoutChangingNBT() throws {
        for kind in ["slime","magma_cube"] {
            for (size,count): (Int64,Double) in [(Int64.min,1),(Int64.max,127),(1,2)] {
                let node: NBT = .compound(["id":.string("minecraft:"+kind),"Size":.long(size),
                    "Pos":.list(type: 6,[.double(0.5),.double(1),.double(0.5)])])
                let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10,[node])).first)
                let box = try XCTUnwrap(EntityBounds.box(entity))
                XCTAssertEqual(box.upper.x-box.lower.x,0.52*count,accuracy: 1e-10)
                XCTAssertEqual(box.upper.y-box.lower.y,0.52*count,accuracy: 1e-10)
                XCTAssertEqual(entity.data,node)
            }
        }
    }

    func testRayRejectsOverflowingDirectionBeforeReadingColumns() async throws {
        for value in [Double.greatestFiniteMagnitude,1e200] {
            let ray = BlockRay(origin: SIMD3(repeating: 0.5),direction: SIMD3(value,0,0))
            let hit = try await ray.pick { _ in XCTFail("Invalid ray must not read a column"); return nil }
            XCTAssertNil(hit)
        }
        let page = SectionPage(y: 0,palette: [BlockState(name: "minecraft:stone",properties: [:])],indices: Array(repeating: 0,count: 4096))
        let column = ChunkColumn(address: .init(x: 0,z: 0),dataVersion: 3955,sections: [0:page],sourceBytes: 0,fingerprint: 0)
        let hit = try await BlockRay(origin: SIMD3(repeating: 0.5),direction: SIMD3(1,0,0)).pick { _ in column }
        XCTAssertEqual(hit,.zero)
    }

    func testSpongeExportRejectsCollidingSerializedPaletteNames() throws {
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(2,1,1),palette: [
            BlockState(name: "minecraft:stone[a=b]",properties: [:]),BlockState(name: "minecraft:stone",properties: ["a":"b"])
        ],indices: [0,1],objects: [])
        try value.validate()
        XCTAssertThrowsError(try StructureFormat.root(value,spongeVersion: 3))
    }

    func testBlockConditionRejectsExcessiveNestingAndLength() throws {
        XCTAssertThrowsError(try BlockExpression.predicate(String(repeating: "!",count: 128)+"air"))
        XCTAssertThrowsError(try BlockExpression.predicate(String(repeating: "a",count: 65537)))
        let predicate = try BlockExpression.predicate("!!air|minecraft:stone")
        XCTAssertTrue(predicate.matches(.air,at: .zero,object: nil))
        XCTAssertFalse(predicate.matches(BlockState(name: "minecraft:dirt",properties: [:]),at: .zero,object: nil))
    }

    func testCachedColumnRequestsCanContainRepeatedAddresses() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world),address = ColumnAddress(x: 0,z: 0)
        let loaded = try await store.read(address)
        let column = try XCTUnwrap(loaded)
        let cached = await store.cachedColumns([address,address])
        XCTAssertEqual(cached,[address:column])
    }

    func testObjectTransformsRejectExtremeAnchorsBeforeIntegerArithmetic() throws {
        let transform = BlockTransform(axis: .y,mirror: false)
        func entity(_ x: Int64) -> NBT {
            .compound(["id":.string("minecraft:pig"),"Pos":.list(type: 6,[.double(0.5),.double(0),.double(0.5)]),
                       "TileX":.long(x),"TileY":.long(0),"TileZ":.long(0),"custom":.string("keep")])
        }
        for extreme in [Int64.min,Int64.max] {
            XCTAssertThrowsError(try transform.entity(entity(extreme),size: SIMD3(repeating: 1)))
        }
        let moved = try transform.entity(entity(0),size: SIMD3(repeating: 1))
        XCTAssertEqual(moved["TileX"],.long(0)); XCTAssertEqual(moved["TileZ"],.long(0))
        XCTAssertEqual(moved["custom"],.string("keep"))
    }

    func testRasterRejectsInvalidDataAndClipsFarAwayGeometryBeforeIntegerConversion() throws {
        let materials = MaterialLibrary(textures: [TexturePixels(name: "test",rgba: Array(repeating: 255,count: 1024))],layers: [:])
        let uv: [SIMD2<Float>] = [.zero,SIMD2(1,0),SIMD2(1,1),SIMD2(0,1)]
        let points: [SIMD3<Float>] = [.zero,SIMD3(1,0,0),SIMD3(1,0,1),SIMD3(0,0,1)]
        func mesh(_ points: [SIMD3<Float>],uv: [SIMD2<Float>]) -> SurfaceMesh {
            SurfaceMesh(faces: [SurfaceFace(points: points,uv: uv,texture: 0,color: SIMD4(repeating: 1))],limitations: [])
        }
        var invalid = points; invalid[0].x = .infinity
        XCTAssertThrowsError(try OrthographicRaster.tile(mesh(invalid,uv: uv),materials: materials,projection: .top,side: 16))
        var invalidUV = uv; invalidUV[0].x = .nan
        XCTAssertThrowsError(try OrthographicRaster.tile(mesh(points,uv: invalidUV),materials: materials,projection: .top,side: 16))
        let narrow: [SIMD3<Float>] = [.zero,SIMD3(0.04800979,0,0),SIMD3(0.04800979,0,0.07737474),SIMD3(0,0,0.07737474)]
        let overflowingUV = Array(repeating: SIMD2<Float>(repeating: .greatestFiniteMagnitude),count: 4)
        XCTAssertThrowsError(try OrthographicRaster.tile(mesh(narrow,uv: overflowingUV),materials: materials,projection: .top,side: 16))
        let malformed = MaterialLibrary(textures: [TexturePixels(name: "test",rgba: [])],layers: [:])
        XCTAssertThrowsError(try OrthographicRaster.tile(mesh(points,uv: uv),materials: malformed,projection: .top,side: 16))
        let far: [SIMD3<Float>] = [SIMD3(1e20,0,0),SIMD3(1.0001e20,0,0),SIMD3(1.0001e20,0,1),SIMD3(1e20,0,1)]
        XCTAssertTrue(try OrthographicRaster.tile(mesh(far,uv: uv),materials: materials,projection: .top,side: 16).pixels.allSatisfy { $0 == 0 })
        let geometry = MapGeometry(bounds: BlockSelection(.zero,.init(x: 1,y: 0,z: 1)),projection: .top,mode: .slice,plane: 0)
        XCTAssertThrowsError(try OrthographicRaster.selection(mesh(points,uv: uv),materials: materials,geometry: geometry,origin: .zero,pixelsPerBlock: Int.max))
    }

    func testBatchSelectionRejectsExtraMissingAndInvalidCoordinateFields() throws {
        for selection in ["0,invalid,1,2:1,1,2","0,,1,2:1,1,2","0,0,0,0:1,1,1","0,0:1,1,1","0,0,0:1,1,nan"] {
            XCTAssertThrowsError(try BatchRequest(["fill","--input","source","--output","target","--selection",selection]),selection)
        }
        let valid = try BatchRequest(["fill","--input","source","--output","target","--selection","-1,0,2:1,1,3"])
        XCTAssertEqual(valid.selection?.lower,BlockPosition(x: -1,y: 0,z: 2))
    }

    func testImageDimensionsRejectOverflowBeforeAllocatingAnImage() {
        for (width,height) in [(Int.max,1),(1,Int.max),(Int.max,Int.max),(0,1),(-1,1)] {
            XCTAssertNil(PixelImage.rgba(Data(),width: width,height: height))
            XCTAssertThrowsError(try ExportImages.png([],width: width,height: height))
        }
        XCTAssertNotNil(PixelImage.rgba(Data([255,0,0,255]),width: 1,height: 1))
    }

    func testDraftRejectsInvalidBoundsAddressesAndBiomeIndicesBeforeRendering() throws {
        let world = "/tmp/structura-invalid-draft",address = ColumnAddress(x: 0,z: 0)
        var bounds = DocumentArchive(world: world,initialBounds: BlockSelection(BlockPosition(x: Int.min,y: 0,z: 0),BlockPosition.zero))
        XCTAssertThrowsError(try WorldDocument.rebuild(&bounds,world: world,initialBounds: nil))
        var addresses = DocumentArchive(world: world,sources: [ColumnAddress(x: Int.max,z: 0):Data()])
        XCTAssertThrowsError(try WorldDocument.rebuild(&addresses,world: world,initialBounds: nil))
        let column = ChunkColumn(address: address,dataVersion: 3955,sections: [:],sourceBytes: 0,fingerprint: 0,biomes: [0:BiomePage(palette: ["minecraft:plains"],indices: [1])])
        var biome = DocumentArchive(world: world,sources: [address:Data()],baselines: [address:column])
        XCTAssertThrowsError(try WorldDocument.rebuild(&biome,world: world,initialBounds: nil))
    }

    func testLegacyAddressesAndOffsetsRejectIntegerExtremes() throws {
        for extreme in [Int.min,Int.max] {
            XCTAssertThrowsError(try LegacySection.point(0,address: [extreme,0,0]))
            XCTAssertThrowsError(try LegacySection.translated([1,0,0],by: [extreme,0,0]))
        }
        XCTAssertThrowsError(try LegacySection.point(4096,address: [0,0,0]))
        XCTAssertThrowsError(try LegacySection.translated([30_000_000,0,0],by: [1,0,0]))
        XCTAssertEqual(try LegacySection.translated([-1,2,3],by: [2,-3,4]),[1,-1,7])
    }

    func testLegacyDraftRejectsAnUnrepresentableSourceOrigin() throws {
        let clipboard = BlockClipboard(dataVersion: 3955,size: SIMD3(repeating: 1),palette: [BlockState.air],indices: [0],objects: [])
        let root = try StructureFormat.root(clipboard,spongeVersion: nil)
        XCTAssertThrowsError(try LegacyDraftImport.recovered(root,record: ["origin":[Int.min,0,0]],patch: ["cells":[],"entities":[:]]))
    }

    func testInvalidRegionFileCoordinatesCannotCrashCatalog() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let reader = AnvilReader(world: world),before = try reader.mapCatalog()
        for name in ["r.\(Int.min).0.mca","r.0.\(Int.min).mca","r.\(Int.max).0.mca"] {
            try Data(count: 8192).write(to: world.appendingPathComponent("region/"+name))
        }
        XCTAssertEqual(try reader.mapCatalog(),before)
    }

    func testLitematicRejectsIntegerExtremesBeforeAbsoluteValue() {
        func vector(_ x: Int64) -> NBT { .compound(["x":.long(x),"y":.int(1),"z":.int(1)]) }
        for field in ["Size","Position"] {
            for extreme in [Int64.min,Int64.max] {
                var region: [String: NBT] = ["Size":vector(1),"Position":vector(0)]
                region[field] = vector(extreme)
                let root: NBT = .compound(["Version":.int(6),"MinecraftDataVersion":.int(3955),"Regions":.compound(["Bad":.compound(region)])])
                XCTAssertThrowsError(try LitematicFormat.regions(root))
            }
        }
    }

    @MainActor func testExtremeSelectionInputIsRejectedWithoutChangingSelection() throws {
        let world = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world)) { _ in nil }
        let editing = EditingSession(document: document) { _ in }
        editing.setCorner(BlockPosition(x: Int.min,y: 0,z: 0),second: false)
        XCTAssertNil(editing.selection)
        XCTAssertTrue(editing.statusModel.message.contains("supported world range"))
    }

    func testWorldSizedSelectionCanBeDescribedAndRejectedWithoutOverflow() throws {
        let area = BlockSelection(BlockPosition(x: -30_000_000,y: -2048,z: -30_000_000),BlockPosition(x: 30_000_000,y: 2047,z: 30_000_000))
        try area.validateRange()
        XCTAssertEqual(area.volume,Int.max)
        XCTAssertTrue(area.description.contains("more than"))
        XCTAssertThrowsError(try area.validateEdit())
        XCTAssertThrowsError(try area.validateDocument())
    }
}
