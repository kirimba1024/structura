import XCTest
import CryptoKit
@testable import Structura

final class MigrationTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone",properties: [:])
    private let glass = BlockState(name: "minecraft:glass",properties: [:])

    private func units(_ quads: [TerrainQuad],boundary: Bool = false) -> Set<String> {
        var result = Set<String>()
        for q in quads {
            let face = Int(q.surface>>16 & 7), x = Int(q.position & 255), y = Int(q.position>>8 & 65535)-2048, z = Int(q.position>>24)
            if boundary && !((face == 0 && x == 0) || (face == 1 && x == 15) || (face == 4 && z == 0) || (face == 5 && z == 15)) { continue }
            let merged = q.shape & 0x80000000 != 0, w = merged ? Int(q.shape & 15)+1 : 1, h = merged ? Int(q.shape>>4 & 15)+1 : 1
            for v in 0..<h { for u in 0..<w {
                let px = x+(face < 2 ? 0 : u),py = y+(face < 2 || face > 3 ? v : 0),pz = z+(face < 2 ? u : face < 4 ? v : 0)
                result.insert("\(px),\(py),\(pz):\(q.surface):\(q.tint):\(merged ? q.shape>>8 & 1 : q.shape)")
            } }
        }
        return result
    }

    func testGreedyQuadsPreserveEverySurface() {
        var quads: [TerrainQuad] = []
        for face in 0..<6 { for y in 0..<16 { for z in 0..<16 { for x in 0..<16 {
            if (x*3+y*7+z)%5 == 0 { continue }
            quads.append(TerrainQuad(position: UInt32(x)|UInt32(y+2048)<<8|UInt32(z)<<24,surface: UInt32(face)<<16,tint: 0xffffffff,shape: 0))
        } } } }
        let merged = QuadMerge.merge(quads)
        XCTAssertEqual(units(merged),units(quads)); XCTAssertLessThan(merged.count,quads.count)
    }

    func testExactTerrainCachePreservesNegativeCoordinatesAndWater() throws {
        let address = ColumnAddress(x: -1,z: -1), materials = MaterialLibrary(textures: [],layers: ["stone":1,"water_still":2])
        let water = BlockState(name: "minecraft:water",properties: ["level":"0"])
        let page = SectionPage(y: -1,palette: [BlockState.air,stone,water],indices: (0..<4096).map { i in
            let x = i & 15,z = i>>4 & 15,y = i>>8
            return y < (x*3+z*5)%12 ? 1 : y < 9 ? 2 : 0
        })
        let column = ChunkColumn(address: address,dataVersion: 3955,sections: [-1:page],sourceBytes: 0,fingerprint: 0)
        let exact = TerrainMesher.build(column,neighbors: [:],materials: materials)
        let record = try XCTUnwrap(TerrainPacketCodec.encode(exact))
        let restored = try TerrainPacketCodec.decode(record,address: address,layerCount: 3)
        XCTAssertEqual(units(restored.opaque),units(exact.opaque))
        XCTAssertEqual(units(restored.translucent),units(exact.translucent))
    }

    func testMipmapsDoNotDarkenTransparentEdgesOrLoseDenseFoliage() {
        var pixels = [UInt8](repeating: 0,count: 1024)
        for i in 0..<256 where i%4 != 0 { pixels[i*4+1] = 200; pixels[i*4+3] = 255 }
        let levels = TextureMipmaps.build(pixels)
        XCTAssertEqual(levels.map(\.count),[1024,256,64,16,4])
        XCTAssertEqual(levels.last![1],200); XCTAssertGreaterThanOrEqual(levels.last![3],128)
    }

    func testNBTWriterPreservesTypesAndModifiedUTF8() throws {
        let root = NBT.compound(["text":.string("\0🌍ё"),"long":.long(.min),"byte":.byte(-128),"short":.short(-32768),
            "floats":.list(type: 5,[.float(1.25)]),"double":.double(-2.25),"bytes":.bytes(Data([0,255])),"ints":.ints([.min,.max]),"longs":.longs([0,.max])])
        for gzip in [false,true] {
            let encoded = try NBTWriter.encode(root),compressed = try Deflater.encode(encoded,gzip: gzip)
            var reader = NBTReader(try Inflater.decode(compressed))
            XCTAssertEqual(try reader.read(),root)
        }
    }

    func testStructureRoundTripIncludesAirPropertiesAndBlockEntityData() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder,withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let p = BlockPosition(x: 1,y: 0,z: 0)
        let data = NBT.compound(["id":.string("minecraft:chest"),"x":.int(1),"y":.int(0),"z":.int(0),"Items":.list(type: 10,[]),"CustomName":.string("Keep")])
        let clip = BlockClipboard(dataVersion: 3955,size: SIMD3(2,1,2),palette: [BlockState.air,BlockState(name: "minecraft:chest",properties: ["facing":"west","type":"single","waterlogged":"false"])],indices: [0,1,0,0],objects: [BlockEntity(position: p,data: data)])
        for ext in ["schem","nbt"] {
            let file = folder.appendingPathComponent("copy."+ext)
            try StructureFormat.write(clip,to: file)
            let restored = try StructureFormat.read(file)
            XCTAssertEqual(restored.size,clip.size); XCTAssertEqual(restored.palette,clip.palette); XCTAssertEqual(restored.indices,clip.indices); XCTAssertEqual(restored.objects,clip.objects)
        }
    }

    func testOverlappingMoveAndUndoAreOneTransaction() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world),address = ColumnAddress(x: 0,z: 0)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        try await document.restore()
        try await moveOverlappingBlocks(in: document,at: address)
        _ = try await document.undo(id: UUID())
        let undone = try await document.column(address)
        XCTAssertEqual(undone?.sections[0]?.state(1,1,1),glass)
        XCTAssertEqual(undone?.sections[0]?.state(4,1,1),stone)
    }

    private func moveOverlappingBlocks(in document: WorldDocument,at address: ColumnAddress) async throws {
        let from = BlockSelection(BlockPosition(x: 1,y: 1,z: 1),BlockPosition(x: 3,y: 1,z: 1))
        _ = try await document.fill(from,with: glass,id: UUID())
        let copied = try await document.readSelection(SelectionRequest(selection: from)),to = copied.value.selection(at: BlockPosition(x: 2,y: 1,z: 1))
        let moved = try await document.edit([RegionEdit(selection: from,state: BlockState.air),RegionEdit(selection: to,state: BlockState.air,clipboard: copied.value)],label: "Move",id: UUID())
        XCTAssertEqual(moved.changedBlocks,2)
        let column = try await document.column(address)
        XCTAssertEqual(column?.sections[0]?.state(1,1,1),BlockState.air)
        for x in 2...4 { XCTAssertEqual(column?.sections[0]?.state(x,1,1),glass) }
    }

    func testWorldCopyPreservesOriginalAndCanBeOpenedWithoutDraft() async throws {
        let world = try makeTestWorld(),target = world.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: world); try? FileManager.default.removeItem(at: target) }
        let source = world.appendingPathComponent("region/r.0.0.mca"), original = try Data(contentsOf: source),store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        try await document.restore()
        _ = try await document.fill(BlockSelection(BlockPosition(x: 1,y: 15,z: 1),BlockPosition(x: 3,y: 18,z: 3)),with: glass,id: UUID())
        let state = try await document.exportState()
        try WorldExport.saveCopy(world: world,to: target,view: state.view,sources: state.sources)
        let copied = try XCTUnwrap(AnvilReader(world: target).read(ColumnAddress(x: 0,z: 0)))
        XCTAssertEqual(copied.sections[0]?.state(1,15,1),glass); XCTAssertEqual(copied.sections[1]?.state(3,2,3),glass)
        XCTAssertEqual(try Data(contentsOf: source),original)
        XCTAssertThrowsError(try WorldExport.saveCopy(world: world,to: target,view: state.view,sources: state.sources))
    }

    func testUnpaddedRegionTailIsValidButMissingPayloadIsNot() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let file = world.appendingPathComponent("region/r.0.0.mca"), address = ColumnAddress(x: 0,z: 0)
        let raw = try Data(contentsOf: file)
        let size = raw[8192..<8196].reduce(0) { $0*256+Int($1) }
        let unpadded = Data(raw.prefix(8196+size))
        try unpadded.write(to: file)
        XCTAssertEqual(try AnvilReader(world: world).read(address)?.sections[0]?.palette,[stone])
        try unpadded.dropLast().write(to: file)
        XCTAssertThrowsError(try AnvilReader(world: world).read(address))
    }

    func testMapSliceUsesExactDocumentHeight() throws {
        let stoneColor: [UInt8] = [180,90,60,255],glassColor: [UInt8] = [40,120,200,255]
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: stoneColor),TexturePixels(name: "glass",rgba: glassColor)],layers: ["stone":0,"glass":1])
        let page = SectionPage(y: 0,palette: [stone,glass],indices: (0..<4096).map { $0/256 < 8 ? 0 : 1 })
        let column = ChunkColumn(address: ColumnAddress(x: -1,z: 0),dataVersion: 3955,sections: [0:page],sourceBytes: 0,fingerprint: 0)
        func pixels(_ plane: Int?) throws -> Data {
            let geometry = MapGeometry(bounds: BlockSelection(BlockPosition(x: -16,y: 0,z: 0),BlockPosition(x: -1,y: 15,z: 15)),
                                       projection: .top,mode: plane == nil ? .surface : .slice,plane: plane ?? 0)
            return try MapProjectionRaster.build(geometry,columns: [column.address: column],materials: materials).pixels
        }
        let top = try pixels(nil),slice = try pixels(7)
        XCTAssertEqual(top,Data(Array(repeating: glassColor,count: 256).flatMap { $0 }))
        XCTAssertEqual(slice,Data(Array(repeating: stoneColor,count: 256).flatMap { $0 }))
        XCTAssertEqual(try pixels(8),top)
        XCTAssertEqual(try pixels(-1),Data(count: 1024))
    }
    func testSparseClipboardKeepsOmittedBlocksButPastesAuthoredAir() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world), address = ColumnAddress(x: 0,z: 0)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        try await document.restore()
        let clip = BlockClipboard(dataVersion: 3955,size: SIMD3(3,1,1),palette: [BlockState.air,glass],indices: [0,BlockClipboard.omitted,1],objects: [])
        let file = world.appendingPathComponent("sparse.nbt")
        try StructureFormat.write(clip,to: file)
        let restored = try StructureFormat.read(file)
        XCTAssertEqual(restored.indices,clip.indices)
        XCTAssertThrowsError(try StructureFormat.write(restored,to: world.appendingPathComponent("sparse.schem")))
        _ = try await document.edit([RegionEdit(selection: restored.selection(at: BlockPosition(x: 1,y: 1,z: 1)),state: BlockState.air,clipboard: restored)],label: "Paste",id: UUID())
        let column = try await document.column(address)
        XCTAssertEqual(column?.sections[0]?.state(1,1,1),BlockState.air)
        XCTAssertEqual(column?.sections[0]?.state(2,1,1),stone)
        XCTAssertEqual(column?.sections[0]?.state(3,1,1),glass)
    }

    func testPastedBlockEntitySurvivesUndoRedoAndExport() async throws {
        let world = try makeTestWorld(), target = world.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: world); try? FileManager.default.removeItem(at: target) }
        let store = WorldStore(world: world), address = ColumnAddress(x: 0,z: 0)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        try await document.restore()
        let chest = BlockState(name: "minecraft:chest",properties: ["facing":"west","type":"single","waterlogged":"false"])
        let object = BlockEntity(position: BlockPosition.zero,data: .compound(["id":.string("minecraft:chest"),"CustomName":.string("Keep me"),"Items":.list(type: 10,[])]))
        let clipboard = BlockClipboard(dataVersion: 3955,size: SIMD3(1,1,1),palette: [chest],indices: [0],objects: [object])
        let point = BlockPosition(x: 3,y: 4,z: 5)
        _ = try await document.edit([RegionEdit(selection: clipboard.selection(at: point),state: BlockState.air,clipboard: clipboard)],label: "Paste",id: UUID())
        let pasted = try await document.column(address)
        XCTAssertEqual(pasted?.blockEntities,[object.moved(to: point)])
        _ = try await document.undo(id: UUID())
        let undone = try await document.column(address)
        XCTAssertEqual(undone?.blockEntities,[])
        _ = try await document.redo(id: UUID())
        let state = try await document.exportState()
        try WorldExport.saveCopy(world: world,to: target,view: state.view,sources: state.sources)
        XCTAssertEqual(try AnvilReader(world: target).read(address)?.blockEntities,[object.moved(to: point)])
    }

    func testSavedSnapshotDoesNotIncludeLaterEditsAndRejectsExternalChanges() async throws {
        let world = try makeTestWorld(), target = world.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: world); try? FileManager.default.removeItem(at: target) }
        let store = WorldStore(world: world), address = ColumnAddress(x: 0,z: 0)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        try await document.restore()
        let one = BlockPosition(x: 1,y: 1,z: 1), two = BlockPosition(x: 2,y: 1,z: 1)
        _ = try await document.fill(BlockSelection(one,one),with: glass,id: UUID())
        let state = try await document.exportState()
        _ = try await document.fill(BlockSelection(two,two),with: glass,id: UUID())
        try WorldExport.saveCopy(world: world,to: target,view: state.view,sources: state.sources)
        let exported = try XCTUnwrap(AnvilReader(world: target).read(address))
        XCTAssertEqual(exported.sections[0]?.state(1,1,1),glass)
        XCTAssertEqual(exported.sections[0]?.state(2,1,1),stone)
        let source = try XCTUnwrap(AnvilReader(world: world).source(address))
        var reader = NBTReader(try AnvilReader.payload(source))
        guard case .compound(var fields) = try reader.read() else { return XCTFail() }
        fields["Outside"] = .string("Changed")
        try AnvilWriter.write([address: NBTWriter.encode(.compound(fields))],to: world.appendingPathComponent("region"))
        let rejected = world.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        XCTAssertThrowsError(try WorldExport.saveCopy(world: world,to: rejected,view: state.view,sources: state.sources))
        XCTAssertFalse(FileManager.default.fileExists(atPath: rejected.path))
    }

    func testExportPreservesUnknownFieldsAndUnchangedScheduledTicks() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let address = ColumnAddress(x: 0,z: 0), source = try XCTUnwrap(AnvilReader(world: world).source(address))
        var reader = NBTReader(try AnvilReader.payload(source))
        guard case .compound(var fields) = try reader.read() else { return XCTFail() }
        let tick: (Int32) -> NBT = { x in .compound(["x":.int(x),"y":.int(1),"z":.int(1),"i":.string("minecraft:stone"),"t":.int(20)]) }
        fields["block_ticks"] = .list(type: 10,[tick(1),tick(2)])
        fields["Unfamiliar"] = .long(123456789)
        let root = NBT.compound(fields), column = try AnvilReader.column(root,address: address,sourceBytes: 0,fingerprint: 0)
        let point = BlockPosition(x: 1,y: 1,z: 1)
        let changed = try EditPreparation.column(column,view: DocumentView(),
            edits: [RegionEdit(selection: BlockSelection(point,point),state: glass)],placements: [[]])
        var view = DocumentView(); try view.apply(changed.pages,forward: true)
        let written = try AnvilWriter.patch(root,column: view.column(column),patches: view.pages[address]!)
        XCTAssertEqual(written["Unfamiliar"],fields["Unfamiliar"])
        XCTAssertEqual(written["block_ticks"]?.items,[tick(2)])
    }

    func testShapesAndReplaceTouchOnlyMatchingBlocks() throws {
        let page = SectionPage(y: 0,palette: [stone,glass],indices: (0..<4096).map { $0 & 15 == 2 ? 1 : 0 })
        let column = ChunkColumn(address: ColumnAddress(x: 0,z: 0),dataVersion: 3955,sections: [0:page],sourceBytes: 0,fingerprint: 0)
        let selection = BlockSelection(BlockPosition(x: 1,y: 1,z: 1),BlockPosition(x: 3,y: 3,z: 3))
        let shell = try EditPreparation.column(column,view: DocumentView(),
            edits: [RegionEdit(selection: selection,state: BlockState.air,matching: glass,shape: .shell)],placements: [[]])
        XCTAssertEqual(shell.count,8)
        var view = DocumentView(); try view.apply(shell.pages,forward: true)
        XCTAssertEqual(view.column(column).sections[0]?.state(2,2,2),glass)
        XCTAssertEqual(view.column(column).sections[0]?.state(1,1,1),stone)
    }

    func testDuplicateBlockEntitiesAndOutOfBoundsMergedQuadsAreRejected() throws {
        let address = ColumnAddress(x: 0,z: 0)
        let object = NBT.compound(["id":.string("minecraft:chest"),"x":.int(1),"y":.int(1),"z":.int(1)])
        XCTAssertThrowsError(try BlockEntity.read(.list(type: 10,[object,object]),address: address))
        let quad = TerrainQuad(position: 15|UInt32(2048)<<8,surface: 3<<16,tint: 0xffffffff,shape: 0x80000001)
        let packet = TerrainPacket(address: address,opaque: [quad],translucent: [],minimumY: 0,maximumY: 16,sourceFingerprint: 0,approximateStates: [])
        let record = try XCTUnwrap(TerrainPacketCodec.encode(packet))
        XCTAssertThrowsError(try TerrainPacketCodec.decode(record,address: address,layerCount: 1))
    }

}
