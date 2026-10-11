import Meshing
import WorldModel
import Assets
import Rendering
@testable import WorldModel
import XCTest
import Metal
import QuartzCore
import simd
@testable import Shell

final class RenderingTests: XCTestCase {
    func testFinishRejectsAnUnsubmittedCaptureAndLateTerrain() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: [UInt8](repeating: 255,count: 1024))],layers: ["stone":0])
        let renderer = try MetalRenderer(device: device,materials: materials,openedAt: CACurrentMediaTime())
        let address = ColumnAddress(x: 0,z: 0)
        _ = await renderer.retain([address],revision: 1)
        await renderer.capture(to: FileManager.default.temporaryDirectory.appendingPathComponent("unsubmitted.png"))
        await renderer.finish()
        let packet = TerrainPacket(address: address,opaque: [],translucent: [],minimumY: 0,maximumY: 16,sourceFingerprint: 0,approximateStates: [])
        let accepted = try await renderer.install(packet)
        XCTAssertNil(accepted)
        let data = await renderer.report()
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String:Any])
        XCTAssertEqual(report["gpu_in_flight"] as? Int,0)
        XCTAssertEqual(report["capture_pending"] as? Bool,false)
        XCTAssertEqual(report["capture_or_gpu_error"] as? String,"Requested frame capture was not submitted")
    }
}

extension RenderingTests {
    func testAtomicReplacementRejectsStaleNeighborWithoutDiscardingCoverage() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: [UInt8](repeating: 255,count: 1024))],layers: ["stone":0])
        let renderer = try MetalRenderer(device: device,materials: materials,openedAt: CACurrentMediaTime())
        let a = ColumnAddress(x: 0,z: 0), b = a.offset(1,0)
        func packet(_ address: ColumnAddress,height: Int) -> TerrainPacket {
            var indices = [UInt16](repeating: 0,count: 4096)
            indices[2+2*16+height*256] = 1
            let page = SectionPage(y: 0,palette: [.air,BlockState(name: "minecraft:stone",properties: [:])],indices: indices)
            let column = ChunkColumn(address: address,dataVersion: 3955,sections: [0:page],sourceBytes: 0,fingerprint: 0)
            return TerrainMesher.build(column,neighbors: [:],materials: materials)
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,width: 128,height: 128,mipmapped: false)
        descriptor.storageMode = .shared; descriptor.usage = [.renderTarget,.shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let camera = CameraSnapshot(position: SIMD3(10,15,-24),forward: simd_normalize(SIMD3<Float>(0,-12,26)),aspect: 1,inputAt: nil)
        let frame = DrawableFrame(texture: texture,camera: camera)
        _ = await renderer.retain([a,b],revision: 1)
        let old = [packet(a,height: 2),packet(b,height: 2)],updated = [packet(a,height: 6),packet(b,height: 6)]
        XCTAssertTrue(old.allSatisfy { !$0.opaque.isEmpty })
        XCTAssertTrue(updated.allSatisfy { !$0.opaque.isEmpty })
        let initial = try await renderer.install(old,documentRevision: 0)
        XCTAssertEqual(initial,1)
        let before = try await image(renderer,frame: frame)
        await renderer.invalidate([a,b],documentRevision: 2)
        let stale = try await renderer.install(old,documentRevision: 1)
        XCTAssertNil(stale)
        let retainedImage = try await image(renderer,frame: frame)
        XCTAssertEqual(retainedImage,before)
        let reportData = await renderer.report()
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: reportData) as? [String:Any])
        XCTAssertEqual(report["resident_columns"] as? Int,2)
        let accepted = try await renderer.install(updated,documentRevision: 2)
        XCTAssertEqual(accepted,1)
        let current = try await image(renderer,frame: frame)
        XCTAssertNotEqual(current,before)
        let late = try await renderer.install(old,documentRevision: 0)
        XCTAssertNil(late)
        let afterLate = try await image(renderer,frame: frame)
        XCTAssertEqual(afterLate,current)
        let resident = await renderer.retain([a,b],revision: 2)
        XCTAssertEqual(resident,[a,b])
        await renderer.finish()
    }

    private func image(_ renderer: MetalRenderer,frame: DrawableFrame) async throws -> [UInt8] {
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?,Never>) in
            Task { await renderer.draw(frame) { _,error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
        let texture = frame.texture
        var bytes = [UInt8](repeating: 0,count: texture.width*texture.height*4)
        texture.getBytes(&bytes,bytesPerRow: texture.width*4,from: MTLRegionMake2D(0,0,texture.width,texture.height),mipmapLevel: 0)
        return bytes
    }
}
