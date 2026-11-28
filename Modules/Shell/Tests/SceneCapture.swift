import MapsCore
import Meshing
import Metal
import Rendering
import WorldModel
import XCTest

@testable import Shell

@MainActor enum SceneCapture {
    static func texture(in session: DocumentSession, width: Int = 256, height: Int = 160) throws -> any MTLTexture {
        try texture(device: XCTUnwrap(session.device), width: width, height: height)
    }

    static func texture(device: any MTLDevice, width: Int, height: Int) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    static func pixels(_ frame: DrawableFrame, in session: DocumentSession) async throws -> [UInt8] {
        try await draw(frame, using: XCTUnwrap(session.renderer))
        return pixels(frame.texture)
    }

    static func draw(_ frame: DrawableFrame, using renderer: MetalRenderer) async throws {
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
    }

    static func pixels(_ texture: any MTLTexture) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&result, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return result
    }
}
