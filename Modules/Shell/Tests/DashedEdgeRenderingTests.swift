import Foundation
import Metal
import RenderStyle
import Rendering
import XCTest
import simd

final class DashedEdgeRenderingTests: XCTestCase {
    func testEdgePatternsSurviveSlopeAndTranslationAcrossEveryVertexPath() throws {
        let canvas = try Canvas()
        for path in ["outlineVertex", "selectionVertex", "guideVertex"] {
            for angle in [0, .pi / 4, -.pi / 4, .pi / 2] as [Float] {
                for shift in [0, 3, 7] as [Float] {
                    let right = SIMD3<Float>(cos(angle), -sin(angle), 0)
                    let up = SIMD3<Float>(sin(angle), cos(angle), 0)
                    let offset = right * shift / 100
                    let lower = SIMD3<Float>(-0.5, 0, 1) + offset
                    let upper = SIMD3<Float>(0.5, 0, 1) + offset
                    let camera = camera(right: right, up: up)
                    let image = try canvas.draw(path, camera: camera, lower: lower, upper: upper)
                    assertPattern(image, start: screen(lower, camera), end: screen(upper, camera), path: path, message: "\(angle), \(shift)")
                }
            }
        }
    }

    func testPerspectiveClippingAndFilledSelectionRemainValid() throws {
        let canvas = try Canvas()
        let forward = simd_normalize(SIMD3<Float>(0.5, 0, 1))
        let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
        var perspective = camera(right: right, up: .init(0, 1, 0))
        perspective.forward = .init(forward, 0)
        perspective.flags = 0
        perspective.projection = .init(0.5, 0.5, 0.1, 0)
        for path in ["outlineVertex", "selectionVertex", "guideVertex"] {
            let lower = SIMD3<Float>(-0.5, 0, 1)
            let upper = SIMD3<Float>(0.5, 0, 1)
            let image = try canvas.draw(path, camera: perspective, lower: lower, upper: upper)
            assertPattern(image, start: screen(lower, perspective), end: screen(upper, perspective), path: path, message: "perspective")
            let clipped = try canvas.draw(path, camera: perspective, lower: .init(-0.5, 0, 0.05), upper: .init(0.5, 0, 0.05))
            XCTAssertGreaterThan(stride(from: 3, to: clipped.count, by: 4).filter { clipped[$0] > 0 }.count, 3, path)
            let hidden = try canvas.draw(path, camera: perspective, lower: .init(-0.5, 0, -1), upper: .init(0.5, 0, -1))
            XCTAssertTrue(stride(from: 3, to: hidden.count, by: 4).allSatisfy { hidden[$0] == 0 }, path)
        }
        let filled = try canvas.draw("selectionVertex", camera: camera(), lower: .init(-0.5, -0.5, 1), upper: .init(0.5, 0.5, 1), filled: true)
        for y in 40..<88 {
            for x in 40..<88 { XCTAssertEqual(filled[(x + y * 128) * 4 + 3], 255) }
        }
    }

    private func camera(right: SIMD3<Float> = .init(1, 0, 0), up: SIMD3<Float> = .init(0, 1, 0)) -> RenderCameraFrame {
        var result = RenderCameraFrame()
        result.right = .init(right, 0)
        result.up = .init(up, 0)
        result.forward = .init(0, 0, 1, 0)
        result.projection = .init(1.5625, 1.5625, 0.01, 0)
        result.viewport = .init(128, 128, 0, 0)
        result.flags = RenderOrthographicProjection
        return result
    }

    private func screen(_ point: SIMD3<Float>, _ camera: RenderCameraFrame) -> SIMD2<Float> {
        let x = simd_dot(point, SIMD3(camera.right.x, camera.right.y, camera.right.z))
        let y = simd_dot(point, SIMD3(camera.up.x, camera.up.y, camera.up.z))
        let depth = camera.flags & RenderOrthographicProjection == 0 ? simd_dot(point, SIMD3(camera.forward.x, camera.forward.y, camera.forward.z)) : 1
        return .init(64 + x * camera.projection.x / depth * 64, 64 - y * camera.projection.y / depth * 64)
    }

    private func assertPattern(
        _ image: [UInt8], start: SIMD2<Float>, end: SIMD2<Float>, path: String, message: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let distance = simd_length(end - start)
        XCTAssertGreaterThan(distance, 14, message, file: file, line: line)
        let direction = (end - start) / distance
        for phase in [4, 11] as [Float] {
            var step = phase
            while step < distance - 2 {
                let point = start + direction * step
                let x = Int(floor(point.x))
                let y = Int(floor(point.y))
                let blue =
                    (-1...1).flatMap { dy in
                        (-1...1).compactMap { dx -> UInt8? in
                            guard (0..<128).contains(x + dx), (0..<128).contains(y + dy) else { return nil }
                            return image[(x + dx + (y + dy) * 128) * 4 + 2]
                        }
                    }.max() ?? 0
                let sample = "\(path), \(message), distance \(step)"
                if path == "outlineVertex" || phase == 4 {
                    XCTAssertGreaterThan(blue, 128, sample, file: file, line: line)
                } else if path == "guideVertex" {
                    XCTAssertTrue((1..<64).contains(blue), sample, file: file, line: line)
                } else {
                    XCTAssertEqual(blue, 0, sample, file: file, line: line)
                }
                step += 14
            }
        }
    }

    private struct Canvas {
        let queue: any MTLCommandQueue
        let target: any MTLTexture
        let pipelines: [String: any MTLRenderPipelineState]

        init() throws {
            let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
            queue = try XCTUnwrap(device.makeCommandQueue())
            let library = try device.makeDefaultLibrary(bundle: RenderingResources.bundle)
            var built: [String: any MTLRenderPipelineState] = [:]
            for path in ["outlineVertex", "selectionVertex", "guideVertex"] {
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = library.makeFunction(name: path)
                descriptor.fragmentFunction = library.makeFunction(name: "selectionFragment")
                descriptor.colorAttachments[0].pixelFormat = .rgba8Unorm
                built[path] = try device.makeRenderPipelineState(descriptor: descriptor)
            }
            pipelines = built
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 128, height: 128, mipmapped: false)
            descriptor.storageMode = .shared
            descriptor.usage = .renderTarget
            target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        }

        func draw(_ path: String, camera: RenderCameraFrame, lower: SIMD3<Float>, upper: SIMD3<Float>, filled: Bool = false) throws -> [UInt8] {
            let command = try XCTUnwrap(queue.makeCommandBuffer())
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
            let encoder = try XCTUnwrap(command.makeRenderCommandEncoder(descriptor: pass))
            encoder.setRenderPipelineState(try XCTUnwrap(pipelines[path]))
            var camera = camera
            encoder.setVertexBytes(&camera, length: MemoryLayout<RenderCameraFrame>.stride, index: 1)
            var box = RenderSelectionUniforms()
            box.lower = .init(lower, 0)
            box.upper = .init(upper, 0)
            box.color = .init(repeating: 1)
            box.dashed = 1
            box.filled = filled ? 1 : 0
            if path == "guideVertex" {
                let points = [SIMD4<Float>(lower, RenderGuideStructure), SIMD4<Float>(upper, RenderGuideStructure)]
                try points.withUnsafeBufferPointer { buffer in
                    encoder.setVertexBytes(try XCTUnwrap(buffer.baseAddress), length: buffer.count * MemoryLayout<SIMD4<Float>>.stride, index: 0)
                }
            } else {
                encoder.setVertexBytes(&box, length: MemoryLayout<RenderSelectionUniforms>.stride, index: 0)
            }
            var width: Float = 3
            encoder.setVertexBytes(&width, length: MemoryLayout<Float>.stride, index: 4)
            encoder.drawPrimitives(
                type: filled || path == "outlineVertex" ? .triangle : .line, vertexStart: 0, vertexCount: filled ? 36 : path == "outlineVertex" ? 6 : 2)
            encoder.endEncoding()
            command.commit()
            command.waitUntilCompleted()
            if let error = command.error { throw error }
            var pixels = [UInt8](repeating: 0, count: 128 * 128 * 4)
            target.getBytes(&pixels, bytesPerRow: 128 * 4, from: MTLRegionMake2D(0, 0, 128, 128), mipmapLevel: 0)
            return pixels
        }
    }
}
