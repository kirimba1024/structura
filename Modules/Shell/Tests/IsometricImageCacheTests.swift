import XCTest
import Metal
import Maps
import MapsCore
import Meshing
import Voxel
import Assets
import Rendering
import WorldModel
@testable import Shell

@MainActor final class IsometricImageCacheTests: XCTestCase {
    func testNavigationReusesTheImageAndLateMeshUpdatesReuseTwoTextures() async throws {
        let fixture = try await scene()
        let view = IsometricMetalView()
        view.drawableSize = CGSize(width: 128,height: 96)
        var region = IsometricMapRegion(center: SIMD3(8,8,8),span: 40,aspect: 4/3)
        view.update(renderer: fixture.renderer,region: region,entityKeys: nil,grid: false,revision: 0,progress: 1)
        await view.waitUntilIdle()
        XCTAssertEqual(view.terrainDraws,1)
        XCTAssertEqual(view.textureAllocations,1)
        for step in 0..<240 {
            region = IsometricMapRegion(center: SIMD3(8+Double(step)/240,8,8),span: 40,aspect: 4/3)
            view.update(renderer: fixture.renderer,region: region,entityKeys: nil,grid: false,revision: 0,progress: 1)
            if step.isMultiple(of: 10) { try await Task.sleep(for: .milliseconds(10)) }
        }
        XCTAssertEqual(view.terrainDraws,1)
        let moving = try await pixels(view,device: fixture.device)
        XCTAssertEqual(view.terrainDraws,1)
        await view.waitUntilIdle()
        XCTAssertEqual(view.terrainDraws,2)
        XCTAssertEqual(view.textureAllocations,2)
        let before = try await pixels(view,device: fixture.device)
        XCTAssertNotEqual(moving,[])
        let air = ChunkColumn(address: fixture.column.address,dataVersion: 3955,sections: [:],sourceBytes: 0,fingerprint: 1)
        _ = try await fixture.renderer.install(TerrainMesher.build(air,neighbors: [:],materials: fixture.materials))
        view.update(renderer: fixture.renderer,region: region,entityKeys: nil,grid: false,revision: 0,progress: 1,contentRevision: 1)
        await view.waitUntilIdle()
        let empty = try await pixels(view,device: fixture.device)
        XCTAssertNotEqual(empty,before)
        XCTAssertEqual(view.terrainDraws,3)
        XCTAssertEqual(view.textureAllocations,2)
        _ = try await fixture.renderer.install(TerrainMesher.build(fixture.column,neighbors: [:],materials: fixture.materials))
        view.update(renderer: fixture.renderer,region: region,entityKeys: nil,grid: false,revision: 0,progress: 1,contentRevision: 2)
        await view.waitUntilIdle()
        let restored = try await pixels(view,device: fixture.device)
        XCTAssertEqual(restored,before)
        XCTAssertEqual(view.textureAllocations,2)
        await fixture.renderer.finish()
    }

    func testCachedTerrainMatchesTheDirectFrameAfterPanZoomAndTurn() async throws {
        let fixture = try await scene()
        let view = IsometricMetalView()
        view.drawableSize = CGSize(width: 128,height: 96)
        for turn in 0..<4 {
            let region = IsometricMapRegion(center: SIMD3(8.25,8,8.5),span: 36,turn: turn,aspect: 4/3)
            view.update(renderer: fixture.renderer,region: region,entityKeys: nil,grid: false,revision: 0,progress: 1)
            await view.waitUntilIdle()
            let cached = try await pixels(view,device: fixture.device)
            let target = try texture(fixture.device)
            let frame = try XCTUnwrap(view.sceneFrame(texture: target))
            await withCheckedContinuation { (done: CheckedContinuation<Void,Never>) in
                Task { await fixture.renderer.draw(frame) { _,error in XCTAssertNil(error); done.resume() } }
            }
            let direct = read(target)
            XCTAssertLessThanOrEqual(zip(cached,direct).map { abs(Int($0)-Int($1)) }.max() ?? 0,2)
        }
        await fixture.renderer.finish()
    }

    private func scene() async throws -> (device: any MTLDevice,renderer: MetalRenderer,column: ChunkColumn,materials: MaterialLibrary) {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: [UInt8](repeating: 255,count: 1024))],layers: ["stone":0])
        let renderer = try MetalRenderer(device: device,materials: materials,openedAt: 0)
        let stone = BlockState(name: "minecraft:stone",properties: [:])
        let column = ChunkColumn(address: ColumnAddress(x: 0,z: 0),dataVersion: 3955,
            sections: [0:SectionPage(y: 0,palette: [stone],indices: Array(repeating: 0,count: 4096))],sourceBytes: 0,fingerprint: 0)
        _ = await renderer.retain([column.address],revision: 1)
        _ = try await renderer.install(TerrainMesher.build(column,neighbors: [:],materials: materials))
        return (device,renderer,column,materials)
    }

    private func texture(_ device: any MTLDevice) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,width: 128,height: 96,mipmapped: false)
        descriptor.storageMode = .shared; descriptor.usage = .renderTarget
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    private func pixels(_ view: IsometricMetalView,device: any MTLDevice) async throws -> [UInt8] {
        let target = try texture(device),queue = try XCTUnwrap(device.makeCommandQueue()),command = try XCTUnwrap(queue.makeCommandBuffer())
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
        XCTAssertTrue(view.encodeImage(descriptor: pass,command: command))
        await withCheckedContinuation { (done: CheckedContinuation<Void,Never>) in
            command.addCompletedHandler { completed in XCTAssertNil(completed.error); done.resume() }
            command.commit()
        }
        return read(target)
    }

    private func read(_ texture: any MTLTexture) -> [UInt8] {
        var result = [UInt8](repeating: 0,count: texture.width*texture.height*4)
        texture.getBytes(&result,bytesPerRow: texture.width*4,from: MTLRegionMake2D(0,0,texture.width,texture.height),mipmapLevel: 0)
        return result
    }
}
