import XCTest
import Metal
import simd
@testable import Structura

@MainActor final class EntityPreviewTests: XCTestCase {
    private static let materials = Result { () throws -> MaterialLibrary in
        let jar = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
        return try MaterialLibrary.load(from: jar)
    }

    private func entity(_ id: String,_ uuid: Int32,at x: Double,passengers: [NBT] = []) throws -> WorldEntity {
        var fields: [String:NBT] = ["id":.string("minecraft:"+id),"UUID":.ints([0,0,0,uuid]),
            "Pos":.list(type: 6,[.double(x),.double(2),.double(4.5)])]
        if !passengers.isEmpty { fields["Passengers"] = .list(type: 10,passengers) }
        return try XCTUnwrap(WorldEntity.read(.list(type: 10,[.compound(fields)])).first)
    }

    func testMovePreviewReplacesOnlySourceMeshAndCancelRestoresIt() async throws {
        let materials = try Self.materials.get(),device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let sheep = try entity("sheep",1,at: 4.5),neighbor = try entity("sheep",2,at: 6.5)
        let address = ColumnAddress(x: 0,z: 0)
        let column = ChunkColumn(address: address,dataVersion: 3955,sections: [:],sourceBytes: 0,fingerprint: 0,entities: [sheep,neighbor])
        let moved = try EntityTree.translated([sheep.data],by: SIMD3(4,0,0))
        let patch = EntityPatch(before: [sheep.data],after: moved,scoped: false,selected: true)
        let bounds = BlockSelection(BlockPosition(x: 4,y: 2,z: 4),BlockPosition(x: 8,y: 2,z: 4))
        let edit = RegionEdit(selection: bounds,state: .air,changesBlocks: false,entityPatch: patch)
        let preview = try EditPreview.build([edit],columns: [address: column],materials: materials)
        let sourceKey = try EntityTree.digest(EntityTree.renderNode(sheep.data))
        XCTAssertEqual(preview.replacedEntities,[sourceKey])
        XCTAssertEqual(column.entities,[sheep,neighbor])
        let empty = TerrainPacket(address: address,opaque: [],translucent: [],minimumY: 0,maximumY: 16,sourceFingerprint: 0,approximateStates: [])
        let packet = try ObjectMesher(library: XCTUnwrap(materials.objects),materials: materials).attach(to: empty,column: column)
        XCTAssertEqual(packet.entityRanges.count,2)
        let cached = try TerrainPacketCodec.decode(XCTUnwrap(TerrainPacketCodec.encode(packet)),address: address,layerCount: materials.textures.count,modelCount: materials.models?.quads.count ?? 0)
        XCTAssertEqual(cached.entityRanges,packet.entityRanges)
        let renderer = try MetalRenderer(device: device,materials: materials,openedAt: 0)
        let reference = try MetalRenderer(device: device,materials: materials,openedAt: 0)
        _ = await renderer.retain([address],revision: 1)
        _ = await reference.retain([address],revision: 1)
        _ = try await renderer.install([cached],documentRevision: 0)
        var expected = packet
        expected.objects = Array(packet.objects[packet.entityRanges[1].quads]); expected.entityRanges = []
        _ = try await reference.install([expected],documentRevision: 0)
        let baseline = try await pixels(renderer,device: device,bounds: bounds)
        await renderer.setPreview(preview,revision: 2)
        await reference.setPreview(preview,revision: 2)
        let replaced = try await pixels(renderer,device: device,bounds: bounds)
        let expectedPixels = try await pixels(reference,device: device,bounds: bounds)
        XCTAssertEqual(replaced,expectedPixels)
        XCTAssertNotEqual(replaced,baseline)
        _ = try await renderer.install([cached],documentRevision: 1)
        let installed = try await pixels(renderer,device: device,bounds: bounds)
        XCTAssertEqual(replaced,installed)
        await renderer.setPreview(nil,revision: 1)
        let stale = try await pixels(renderer,device: device,bounds: bounds)
        XCTAssertEqual(replaced,stale)
        await renderer.setPreview(nil,revision: 3)
        let cancelled = try await pixels(renderer,device: device,bounds: bounds)
        XCTAssertEqual(baseline,cancelled)
        await renderer.finish(); await reference.finish()
    }

    func testPassengerRemovalKeepsVehicleAndOtherPassengerMeshes() throws {
        let materials = try Self.materials.get()
        let first = try entity("sheep",1,at: 4.5),second = try entity("cow",2,at: 4.5)
        let boat = try entity("boat",3,at: 4.5,passengers: [first.data,second.data])
        let column = ChunkColumn(address: .init(x: 0,z: 0),dataVersion: 3955,sections: [:],sourceBytes: 0,fingerprint: 0,
            entities: try WorldEntity.read(.list(type: 10,[boat.data])))
        let bounds = BlockSelection(BlockPosition(x: 4,y: 2,z: 4),BlockPosition(x: 4,y: 2,z: 4))
        let edit = RegionEdit(selection: bounds,state: .air,changesBlocks: false,
            entityPatch: EntityPatch(before: [first.data],after: [],scoped: false,selected: true))
        let preview = try EditPreview.build([edit],columns: [column.address: column],materials: materials)
        XCTAssertEqual(preview.replacedEntities,[try EntityTree.digest(first.data)])
        XCTAssertEqual(preview.changedCells,1)
        XCTAssertTrue(preview.vertices.allSatisfy { $0.texture.w == 1 })
        let invalid = EntityMeshRange(key: Data(repeating: 0,count: 32),quads: 4..<8)
        var packet = TerrainPacket(address: column.address,opaque: [],translucent: [],minimumY: 0,maximumY: 16,sourceFingerprint: 0,approximateStates: [])
        packet.entityRanges = [invalid]
        XCTAssertThrowsError(try TerrainPacketCodec.decode(XCTUnwrap(TerrainPacketCodec.encode(packet)),address: column.address,layerCount: materials.textures.count))
    }

    private func pixels(_ renderer: MetalRenderer,device: any MTLDevice,bounds: BlockSelection) async throws -> [UInt8] {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,width: 256,height: 160,mipmapped: false)
        descriptor.usage = [.renderTarget,.shaderRead]; descriptor.storageMode = .shared
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let eye = SIMD3<Double>(6,5,-3),forward = simd_normalize(SIMD3<Float>(6,2.7,4.5)-SIMD3<Float>(eye))
        let camera = CameraSnapshot(position: eye,forward: forward,aspect: 1.6,inputAt: nil)
        let frame = DrawableFrame(texture: texture,camera: camera,selection: SelectionOverlay(selection: bounds,preview: true,erase: false))
        await withCheckedContinuation { (done: CheckedContinuation<Void,Never>) in
            Task { await renderer.draw(frame) { _,error in XCTAssertNil(error); done.resume() } }
        }
        var result = [UInt8](repeating: 0,count: 256*160*4)
        texture.getBytes(&result,bytesPerRow: 256*4,from: MTLRegionMake2D(0,0,256,160),mipmapLevel: 0)
        return result
    }
}
