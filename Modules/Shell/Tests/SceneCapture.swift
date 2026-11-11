import MapsCore
import Meshing
import Metal
import Rendering
import XCTest

@testable import Shell

@MainActor enum SceneCapture {
    static func texture(in session: DocumentSession, width: Int = 256, height: Int = 160) throws -> any MTLTexture {
        let device = try XCTUnwrap(session.device)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    static func pixels(_ frame: DrawableFrame, in session: DocumentSession) async throws -> [UInt8] {
        let renderer = try XCTUnwrap(session.renderer)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task {
                await renderer.draw(frame) { _, error in
                    XCTAssertNil(error)
                    done.resume()
                }
            }
        }
        let texture = frame.texture
        var result = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&result, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return result
    }
}
