import Assets
import Meshing
import RenderStyle
import Rendering
import WorldModel
import XCTest

final class ShaderLayoutTests: XCTestCase {
    private func layout<S, C>(_ swift: S.Type, _ shared: C.Type, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(MemoryLayout<S>.size, MemoryLayout<C>.size, file: file, line: line)
        XCTAssertEqual(MemoryLayout<S>.stride, MemoryLayout<C>.stride, file: file, line: line)
        XCTAssertEqual(MemoryLayout<S>.alignment, MemoryLayout<C>.alignment, file: file, line: line)
    }

    private func offset<S, C, V, W>(_ swift: KeyPath<S, V>, _ shared: KeyPath<C, W>, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(MemoryLayout<S>.offset(of: swift), MemoryLayout<C>.offset(of: shared), file: file, line: line)
    }

    func testTerrainAndObjectMemoryMatchesTheSharedShaderContract() {
        layout(TerrainQuad.self, RenderTerrainQuad.self)
        offset(\TerrainQuad.position, \RenderTerrainQuad.position)
        offset(\TerrainQuad.surface, \RenderTerrainQuad.surface)
        offset(\TerrainQuad.tint, \RenderTerrainQuad.tint)
        offset(\TerrainQuad.shape, \RenderTerrainQuad.shape)
        offset(\TerrainQuad.light, \RenderTerrainQuad.light)
        layout(ModelQuad.self, RenderModelQuad.self)
        let positions = MemoryLayout<RenderModelQuad>.offset(of: \.positions)!
        let uvs = MemoryLayout<RenderModelQuad>.offset(of: \.uvs)!
        for (index, key) in [\ModelQuad.p0, \.p1, \.p2, \.p3].enumerated() {
            XCTAssertEqual(MemoryLayout<ModelQuad>.offset(of: key), positions + index * MemoryLayout<SIMD4<Float>>.stride)
        }
        for (index, key) in [\ModelQuad.uv0, \.uv1, \.uv2, \.uv3].enumerated() {
            XCTAssertEqual(MemoryLayout<ModelQuad>.offset(of: key), uvs + index * MemoryLayout<SIMD2<Float>>.stride)
        }
        layout(ObjectQuad.self, RenderObjectQuad.self)
        offset(\ObjectQuad.geometry, \RenderObjectQuad.geometry)
        offset(\ObjectQuad.material, \RenderObjectQuad.material)
    }

    func testPreviewWeatherAndMotionMemoryMatchesTheSharedShaderContract() {
        layout(PreviewVertex.self, RenderPreviewVertex.self)
        offset(\PreviewVertex.pointShade, \RenderPreviewVertex.pointShade)
        offset(\PreviewVertex.uv, \RenderPreviewVertex.uv)
        offset(\PreviewVertex.style, \RenderPreviewVertex.style)
        offset(\PreviewVertex.reference, \RenderPreviewVertex.reference)
        offset(\PreviewVertex.color, \RenderPreviewVertex.color)
        XCTAssertEqual(MemoryLayout<RenderPreviewSpace>.stride, 32)
        XCTAssertEqual(MemoryLayout<RenderPreviewSpace>.alignment, 16)
        XCTAssertEqual(MemoryLayout<RenderPreviewSpace>.offset(of: \.origin), 0)
        XCTAssertEqual(MemoryLayout<RenderPreviewSpace>.offset(of: \.fraction), 16)
        layout(WeatherColumn.self, RenderWeatherColumn.self)
        offset(\WeatherColumn.cell, \RenderWeatherColumn.cell)
        offset(\WeatherColumn.height, \RenderWeatherColumn.height)
        offset(\WeatherColumn.temperature, \RenderWeatherColumn.temperature)
        offset(\WeatherColumn.altitudeNoise, \RenderWeatherColumn.altitudeNoise)
        layout(EntityPartTransform.self, RenderPartTransform.self)
        offset(\EntityPartTransform.x, \RenderPartTransform.x)
        offset(\EntityPartTransform.y, \RenderPartTransform.y)
        offset(\EntityPartTransform.z, \RenderPartTransform.z)
    }

    func testFrameFlagsDaylightAndAnimationHaveIndependentIntegerStorage() {
        var frame = CameraFrame(
            right: .zero, up: .zero, forward: .zero, projection: .zero,
            flags: RenderSavedLighting | (1 << 31), daylightLevel: 20, animationPhase: 65535)
        XCTAssertEqual(frame.flags, RenderSavedLighting | (1 << 31))
        XCTAssertEqual(frame.animationPhase, 65535)
        XCTAssertEqual(RenderDaylightScale(frame.flags, frame.daylightLevel), 1)
        frame.flags |= RenderDaylightPreview
        XCTAssertEqual(RenderDaylightScale(frame.flags, frame.daylightLevel), 20 / Float(255))
        XCTAssertEqual(frame.animationPhase, 65535)
        XCTAssertEqual(ViewOptions(dayTime: 6000).daylightLevel, 255)
        XCTAssertEqual(ViewOptions(dayTime: 18000).daylightLevel, 20)
    }

    func testPreviewCancelsDistantIntegerOriginsBeforeConvertingTheCameraFraction() {
        for sign: Int32 in [-1, 1] {
            let space = RenderPreviewSpace(origin: .init(sign * -59_999_966, -2, -4, 1), fraction: .init(-0.625, -0.75, -0.875, 0))
            let translation = RenderPreviewTranslation(space, .init(sign * 59_999_962, 0, 0, 0))
            XCTAssertEqual(translation.x, Float(sign * -4) - 0.625)
            XCTAssertEqual(translation.y, -2.75)
            XCTAssertEqual(translation.z, -4.875)
            XCTAssertEqual(MemoryLayout<PreviewVertex>.stride, 48)
        }
    }

    func testPreviewFaceLightKeepsFourSamplesMotionRGBAAndFinite48ByteVertices() throws {
        let light: UInt32 = 0x7ff0_8000
        let material = RenderSurfaceBlend | 255 << RenderPreviewLayerShift
        let flags = RenderPackPreviewFlags(material, 1, 1)
        XCTAssertEqual(UInt32(exactly: Float(flags)), flags)
        XCTAssertNotEqual(RenderPreviewHasLight(flags), 0)
        XCTAssertNotEqual(RenderPreviewInterpolatesLight(flags), 0)
        XCTAssertEqual(RenderPreviewSurfaceFlags(flags), material)
        XCTAssertEqual(RenderPreviewHasLight(RenderPackPreviewFlags(material, 0, 0)), 0)
        let color = SIMD4<Float>(0.2, 0.3, 0.4, 0.37)
        for billboard: UInt32 in [0, 1, RenderBillboardLimit] {
            for metadata: UInt32 in 0...RenderPreviewMetadataMask {
                let references = (0..<RenderPreviewVertexCount).map { index in
                    RenderPackPreviewReference(metadata, billboard, RenderPreviewVertexLight(light, 0, index, 1))
                }
                for reference in references {
                    XCTAssertLessThanOrEqual(reference, RenderPreviewIntegerLimit)
                    XCTAssertTrue(Float(reference).isFinite)
                    XCTAssertEqual(UInt32(exactly: Float(reference)), reference)
                    XCTAssertEqual(RenderPreviewBillboard(reference), billboard)
                    XCTAssertEqual(RenderPreviewMetadata(reference), metadata)
                }
                XCTAssertEqual(RenderPreviewCornerLights(references[0], references[1], references[2], references[3]), light)
                let vertex = PreviewVertex(position: SIMD4(0, 0, 0, Float(flags)), texture: SIMD4(0, 0, 0, Float(references[0])), color: color)
                XCTAssertEqual(vertex.color, color)
            }
        }
        XCTAssertNotEqual(RenderPreviewHasLight(RenderPackPreviewFlags(material, 1, 0)), 0)
        XCTAssertEqual(RenderPreviewLightSample(RenderPackPreviewReference(0, 0, 0)), 0)
        for face in 0..<12 {
            for vertex in 0..<RenderPreviewVertexCount {
                let source = UInt32(face) * RenderPreviewVertexCount + vertex
                XCTAssertEqual(RenderPreviewFaceBase(source), UInt32(face) * RenderPreviewVertexCount)
                XCTAssertLessThan(RenderPreviewFaceBase(source) + 3, UInt32(face + 1) * RenderPreviewVertexCount)
            }
        }
        XCTAssertEqual(MemoryLayout<PreviewVertex>.stride, 48)
        layout(PreviewVertex.self, RenderPreviewVertex.self)
    }
}
