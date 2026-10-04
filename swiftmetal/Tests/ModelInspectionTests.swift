import XCTest
import Metal
import simd
@testable import Structura

final class ModelInspectionTests: XCTestCase {
    private static let resources = Result { try MaterialLibrary.load(from: LaunchOptions([]).assetURL()) }

    func testReferenceCoversEveryBlockAndLoadsItemAndEntityDescriptionsOffline() throws {
        let materials = try Self.resources.get(),guide = try XCTUnwrap(materials.guide)
        let catalog = try BlockCatalog.shared.get()
        for id in catalog.blocks.keys { XCTAssertNotNil(guide.entry(id),id) }
        XCTAssertGreaterThan(guide.entries.count,catalog.blocks.count)
        XCTAssertTrue(guide.entries.allSatisfy { !$0.description.isEmpty })
        XCTAssertTrue(guide.entry("minecraft:birch_leaves")?.tags.contains("minecraft:leaves") == true)
        XCTAssertTrue(guide.entry("minecraft:sculk_sensor")?.description.contains("vibration") == true)
        XCTAssertTrue(guide.entry("minecraft:diamond_sword")?.kinds.contains("item") == true)
        XCTAssertTrue(guide.entry("minecraft:salmon")?.kinds.contains("entity") == true)
        XCTAssertEqual(ResourceIdentifier("mod:some_minecraft:item").namespace,"mod")
        XCTAssertEqual("mod:minecraft:block".minecraftPath,"mod:minecraft:block")
    }

    func testEntityOutlineFollowsModelPartsAndRayHitsTheSameGeometry() throws {
        let materials = try Self.resources.get()
        for name in ["pig","salmon","squid","ender_dragon"] {
            let entity = try WorldEntity.read(.list(type: 10,[.compound(["id":.string("minecraft:"+name),"Pos":.list(type: 6,[.double(-180.5),.double(62),.double(235.5)])])]))[0]
            let shape = try XCTUnwrap(EntityShape.build(entity,materials: materials),name)
            XCTAssertGreaterThan(shape.lines.count,24,name)
            XCTAssertLessThan(shape.lines.count,16384,name)
            let face = try XCTUnwrap(shape.faces.first)
            let center = face.map { SIMD3<Double>($0) }.reduce(.zero,+)/Double(face.count)+shape.origin
            let normal = simd_normalize(simd_cross(SIMD3<Double>(face[1]-face[0]),SIMD3<Double>(face[2]-face[0])))
            XCTAssertNotNil(shape.intersection(origin: center+normal*10,direction: -normal),name)
            let span = shape.upper-shape.lower
            if name == "ender_dragon" { XCTAssertGreaterThan(max(span.x,span.z),5) }
        }
    }

    func testTouchingLeavesHaveOnlyOneFacePerSideOfTheirSharedPlane() throws {
        let materials = try Self.resources.get()
        let state = try BlockCatalog.resolve("minecraft:birch_leaves")
        let single = BlockClipboard(dataVersion: 3955,size: SIMD3(1,1,1),palette: [state],indices: [0],objects: [])
        XCTAssertEqual(try SurfaceMesh.build(single,materials: materials).faces.count,12)
        let pair = BlockClipboard(dataVersion: 3955,size: SIMD3(2,1,1),palette: [state],indices: [0,0],objects: [])
        let mesh = try SurfaceMesh.build(pair,materials: materials)
        let shared = mesh.faces.filter { $0.points.allSatisfy { abs($0.x-1) < 0.0001 } }
        guard shared.count == 2 else { return XCTFail("The shared leaf plane must contain two opposite faces, got \(shared.count)") }
        let normals = shared.map { simd_cross($0.points[1]-$0.points[0],$0.points[2]-$0.points[0]).x }
        XCTAssertLessThan(normals[0]*normals[1],0)
        let layer = try XCTUnwrap(materials.layers["birch_leaves"])
        let mipmaps = TextureMipmaps.build(materials.textures[Int(layer)].rgba)
        XCTAssertGreaterThanOrEqual(mipmaps.last![3],128)
    }

    func testAnimatedPreviewChangesPixelsWithoutRebuildingTheMeshAndCanBeDisabled() async throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is unavailable") }
        let red = TexturePixels(name: "first",rgba: Array(repeating: [UInt8(255),0,0,255],count: 256).flatMap { $0 })
        let blue = TexturePixels(name: "second",rgba: Array(repeating: [UInt8(0),0,255,255],count: 256).flatMap { $0 })
        let materials = MaterialLibrary(textures: [red,blue],layers: ["stone":0],animations: [TextureAnimation(base: 0,frames: [0,1],durations: [1,1],interpolate: false)])
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(1,1,1),palette: [BlockState(name: "minecraft:stone",properties: [:])],indices: [0],objects: [])
        let model = try SelectionModel.build(value,materials: materials)
        XCTAssertTrue(model.hasAnimatedTextures)
        let renderer = try MetalRenderer(device: device,materials: materials,openedAt: 0)
        await renderer.setModel(model,revision: 1)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,width: 64,height: 64,mipmapped: false)
        descriptor.storageMode = .shared; descriptor.usage = [.renderTarget,.shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        func render(_ time: Double,enabled: Bool) async -> [UInt8] {
            let frame = ModelFrame(texture: texture,eye: SIMD3(2,2,3),center: model.center,aspect: 1,animatedTextures: enabled,time: time)
            await withCheckedContinuation { (done: CheckedContinuation<Void,Never>) in Task { await renderer.drawModel(frame) { done.resume() } } }
            var pixels = [UInt8](repeating: 0,count: 64*64*4)
            texture.getBytes(&pixels,bytesPerRow: 64*4,from: MTLRegionMake2D(0,0,64,64),mipmapLevel: 0)
            return pixels
        }
        let first = await render(0,enabled: true),second = await render(0.05,enabled: true)
        XCTAssertNotEqual(first,second)
        let paused = await render(0.05,enabled: false)
        XCTAssertEqual(first,paused)
        await renderer.finish()
    }
}
