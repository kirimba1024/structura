import Assets
import Meshing
import Metal
import Rendering
import XCTest

@MainActor final class PreparedRenderModelTests: XCTestCase {
    func testIndependentHandlesKeepTheirModelAlphaAndDepthWhileLegacyModelChanges() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let red: [UInt8] = Array(repeating: [255,0,0,255],count: 256).flatMap { $0 }
        let blue: [UInt8] = Array(repeating: [0,0,255,255],count: 256).flatMap { $0 }
        let materials = MaterialLibrary(textures: [.init(name: "red",rgba: red),.init(name: "blue",rgba: blue)],layers: [:])
        let renderer = try MetalRenderer(device: device,materials: materials,openedAt: 0)
        func selection(_ texture: Int) throws -> SelectionModel {
            let face = SurfaceFace(points: [.init(1,0,0),.init(0,0,0),.init(0,1,0),.init(1,1,0)],uv: [.zero,.zero,.zero,.zero],texture: texture,
                color: .init(repeating: 1),material: .init(alpha: .opaque,singleSided: true))
            return try SelectionModel.build(.init(faces: [face],limitations: []),materials: materials)
        }
        let first = try selection(0),second = try selection(1)
        let redModel = try await renderer.prepareModel(first),blueModel = try await renderer.prepareModel(second)
        try await renderer.setModel(second,revision: 999)
        let narrow = try target(device,width: 64),wide = try target(device,width: 96)
        for index in 0..<6 {
            let isRed = index%2 == 0,target = isRed ? narrow : wide,model = isRed ? redModel : blueModel
            let frame = ModelFrame(texture: target,eye: .init(0.5,0.5,-2),center: .init(0.5,0.5,0),aspect: Float(target.width)/64,
                animatedTextures: false,transparentBackground: isRed)
            await withCheckedContinuation { (done: CheckedContinuation<Void,Never>) in
                Task {
                    let submitted = await renderer.drawModel(frame,model: model,onFailure: { XCTFail($0) }) { done.resume() }
                    XCTAssertTrue(submitted)
                }
            }
            let pixels = read(target),center = (target.width/2+32*target.width)*4
            XCTAssertEqual(pixels[3],isRed ? 0 : 255)
            if isRed { XCTAssertTrue(pixels.prefix(4).allSatisfy { $0 == 0 }) }
            XCTAssertEqual(pixels[center+3],255)
            XCTAssertGreaterThan(pixels[center+(isRed ? 2 : 0)],240)
            XCTAssertLessThan(pixels[center+(isRed ? 0 : 2)],10)
        }
        let allocations = await renderer.modelDepthAllocations
        XCTAssertEqual(allocations,2)
        XCTAssertEqual(redModel.byteCount,6*MemoryLayout<PreviewVertex>.stride)
        await renderer.finish()
        let stopped = await renderer.drawModel(.init(texture: narrow,eye: .init(0.5,0.5,-2),center: .init(0.5,0.5,0),aspect: 1),model: redModel)
        XCTAssertFalse(stopped)
    }

    private func target(_ device: any MTLDevice,width: Int) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,width: width,height: 64,mipmapped: false)
        descriptor.storageMode = .shared;descriptor.usage = [.renderTarget,.shaderRead]
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    private func read(_ texture: any MTLTexture) -> [UInt8] {
        var pixels = [UInt8](repeating: 0,count: texture.width*texture.height*4)
        texture.getBytes(&pixels,bytesPerRow: texture.width*4,from: MTLRegionMake2D(0,0,texture.width,texture.height),mipmapLevel: 0)
        return pixels
    }
}
