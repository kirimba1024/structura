import XCTest
import Metal
@testable import Structura

final class ReviewRegressionTests: XCTestCase {
    func testRepeatedRegionSaveReusesSectorsAndRetainsOtherChunks() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let reader = AnvilReader(world: world),address = ColumnAddress(x: 0,z: 0)
        let column = try XCTUnwrap(reader.read(address))
        let other = ChunkColumn(address: address.offset(1,0),dataVersion: 3955,sections: column.sections,sourceBytes: 0,fingerprint: 0)
        let payload = try NBTWriter.encode(AnvilWriter.emptyRoot(other,dimension: "minecraft:overworld",height: .overworld))
        let regions = world.appendingPathComponent("region"),file = regions.appendingPathComponent("r.0.0.mca")
        try AnvilWriter.write([other.address:payload],to: regions)
        let size = try Data(contentsOf: file).count
        let original = try XCTUnwrap(reader.source(address))
        let expected = try XCTUnwrap(reader.source(other.address))
        let started = ProcessInfo.processInfo.systemUptime
        for _ in 0..<50 { try AnvilWriter.write([other.address:payload],to: regions) }
        print("SAVE_REGION 50 rewrites: \((ProcessInfo.processInfo.systemUptime-started)*1000) ms; \(size) bytes retained")
        XCTAssertEqual(try Data(contentsOf: file).count,size)
        XCTAssertEqual(try reader.source(address)?.digest,original.digest)
        XCTAssertEqual(try reader.source(other.address)?.digest,expected.digest)
        try AnvilWriter.write([:],to: regions,removing: [other.address])
        XCTAssertEqual(try Data(contentsOf: file).count,12288)
        XCTAssertNil(try reader.source(other.address))
        XCTAssertEqual(try reader.source(address)?.digest,original.digest)
    }

    func testRegionAllocationRejectsOverlappingChunksWithoutChangingTheFile() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let regions = world.appendingPathComponent("region"),file = regions.appendingPathComponent("r.0.0.mca")
        var data = try Data(contentsOf: file)
        data.replaceSubrange(4..<8,with: [0,0,2,1])
        try data.write(to: file)
        XCTAssertThrowsError(try AnvilWriter.write([:],to: regions,removing: [.init(x: 0,z: 0)]))
        XCTAssertEqual(try Data(contentsOf: file),data)
    }

    func testFailedSavePreparationRemovesOnlyItsTemporaryBackup() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let draft = DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))
        let file = world.appendingPathComponent("region/r.0.0.mca"),original = try Data(contentsOf: file)
        let lease = try SaveLease(document: world,isWorld: true)
        defer { lease.release() }
        let kept = draft.file.deletingLastPathComponent().appendingPathComponent("Backups/kept")
        try FileManager.default.createDirectory(at: kept,withIntermediateDirectories: true)
        let failure = WorldError.invalid("Injected failure before installation")
        XCTAssertThrowsError(try FileTransaction.prepare(document: world,isWorld: true,draft: draft,paths: ["region/r.0.0.mca"],lease: lease,writing: { staging in
            try Data([1,2,3]).write(to: staging.appendingPathComponent("region/r.0.0.mca"))
            throw failure
        },progress: { _ in }))
        XCTAssertEqual(try Data(contentsOf: file),original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: draft.file.appendingPathExtension("save.json").path))
        let folder = kept.deletingLastPathComponent().appendingPathComponent(draft.file.deletingPathExtension().lastPathComponent)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path),[])
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
    }

    func testNonFiniteNBTKeepsExactBitsInBinaryAndDraftAndLegacyJSONStillReads() throws {
        let value: NBT = .compound(["float":.float(Float(bitPattern: 0x7fc00043)),"double":.double(Double(bitPattern: 0x7ff8000000000042)),
            "infinity":.double(.infinity),"negativeZero":.float(-0.0),"list":.list(type: 5,[.float(.nan)])])
        var reader = NBTReader(try NBTWriter.encode(value))
        XCTAssertEqual(try reader.read(),value)
        XCTAssertEqual(try JSONDecoder().decode(NBT.self,from: JSONEncoder().encode(value)),value)
        XCTAssertNotEqual(value["double"],.double(Double(bitPattern: 0x7ff8000000000043)))
        let legacy = Data(#"{"compound":{"_0":{"a":{"list":{"type":3,"_1":[{"int":{"_0":42}}]}},"b":{"float":{"_0":0.125}}}}}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(NBT.self,from: legacy),.compound(["a":.list(type: 3,[.int(42)]),"b":.float(0.125)]))
    }

    func testSaveAndReopenPreserveUneditedBlockEntityNaN() async throws {
        let world = try makeTestWorld(block: "minecraft:chest")
        defer { try? FileManager.default.removeItem(at: world) }
        let address = ColumnAddress(x: 0,z: 0),reader = AnvilReader(world: world)
        var decoder = NBTReader(try AnvilReader.payload(XCTUnwrap(reader.source(address))))
        guard case .compound(var fields) = try decoder.read() else { return XCTFail("Expected a chunk") }
        let payload: NBT = .compound(["id":.string("minecraft:chest"),"x":.int(1),"y":.int(1),"z":.int(1),"custom":.double(Double(bitPattern: 0x7ff8000000000042))])
        fields["block_entities"] = .list(type: 10,[payload])
        try AnvilWriter.write([address:try NBTWriter.encode(.compound(fields))],to: world.appendingPathComponent("region"))
        let draft = DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: draft,persistence: DocumentPersistence.world(world),sourcesChanged: { await store.refresh($0,affected: $1) }) {
            try await store.documentSource($0)
        }
        try await document.restore()
        let p = BlockPosition(x: 2,y: 2,z: 2)
        _ = try await document.fill(BlockSelection(p,p),with: BlockState.air,id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try reader.read(address)?.blockEntities.first?.data,payload)
        let reopened = WorldDocument(world: world,draft: draft,persistence: DocumentPersistence.world(world)) { try await store.documentSource($0) }
        try await reopened.restore()
        let status = await reopened.status()
        XCTAssertFalse(status.isDirty)
        let saved = try XCTUnwrap(draft.read())
        XCTAssertEqual(saved.archive.cursor,1)
    }

    func testSNBTExportUsesOnlyBrigadierStringEscapes() throws {
        let value: NBT = .compound(["LootTable":.string("minecraft:chests/village/village_house"),"text":.string("line\nquote \" and \\ slash / 🐈")])
        let encoded = try SNBT.encode(value)
        XCTAssertTrue(encoded.contains("minecraft:chests/village/village_house"))
        XCTAssertFalse(encoded.contains("\\/"))
        XCTAssertFalse(encoded.contains("\\n"))
        XCTAssertFalse(encoded.contains("\\u"))
        XCTAssertEqual(try SNBT.decode(encoded),value)
    }

    func testGPUReplacementAtTheBudgetDoesNotCountTheOldColumnTwice() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: [UInt8](repeating: 255,count: 1024))],layers: ["stone":0])
        let address = ColumnAddress(x: 0,z: 0)
        let quad = TerrainQuad(position: 0,surface: 0,tint: UInt32.max,shape: 0)
        let packet = TerrainPacket(address: address,opaque: [quad],translucent: [],minimumY: 0,maximumY: 16,sourceFingerprint: 0,approximateStates: [])
        let renderer = try MetalRenderer(device: device,materials: materials,openedAt: 0,byteLimit: packet.byteCount)
        _ = await renderer.retain([address],revision: 1)
        let initial = try await renderer.install([packet],documentRevision: 0)
        XCTAssertEqual(initial,1)
        let replacement = try await renderer.install([packet],documentRevision: 1)
        XCTAssertEqual(replacement,1)
        let bytes = await renderer.bytes
        XCTAssertEqual(bytes,packet.byteCount)
        let larger = TerrainPacket(address: address,opaque: [quad,quad],translucent: [],minimumY: 0,maximumY: 16,sourceFingerprint: 0,approximateStates: [])
        do {
            _ = try await renderer.install([larger],documentRevision: 2)
            XCTFail("An actual budget excess must be rejected")
        } catch {
            let retained = await renderer.bytes
            XCTAssertEqual(retained,packet.byteCount)
        }
        await renderer.finish()
    }
}
