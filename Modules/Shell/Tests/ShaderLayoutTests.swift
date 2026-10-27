import Assets
import Meshing
import Rendering
import RenderStyle
import WorldModel
import XCTest

final class ShaderLayoutTests: XCTestCase {
    private func layout<S,C>(_ swift: S.Type,_ shared: C.Type,file: StaticString = #filePath,line: UInt = #line) {
        XCTAssertEqual(MemoryLayout<S>.size,MemoryLayout<C>.size,file: file,line: line)
        XCTAssertEqual(MemoryLayout<S>.stride,MemoryLayout<C>.stride,file: file,line: line)
        XCTAssertEqual(MemoryLayout<S>.alignment,MemoryLayout<C>.alignment,file: file,line: line)
    }

    private func offset<S,C,V,W>(_ swift: KeyPath<S,V>,_ shared: KeyPath<C,W>,file: StaticString = #filePath,line: UInt = #line) {
        XCTAssertEqual(MemoryLayout<S>.offset(of: swift),MemoryLayout<C>.offset(of: shared),file: file,line: line)
    }

    func testTerrainAndObjectMemoryMatchesTheSharedShaderContract() {
        layout(TerrainQuad.self,RenderTerrainQuad.self)
        offset(\TerrainQuad.position,\RenderTerrainQuad.position)
        offset(\TerrainQuad.surface,\RenderTerrainQuad.surface)
        offset(\TerrainQuad.tint,\RenderTerrainQuad.tint)
        offset(\TerrainQuad.shape,\RenderTerrainQuad.shape)
        offset(\TerrainQuad.light,\RenderTerrainQuad.light)
        layout(ModelQuad.self,RenderModelQuad.self)
        let positions = MemoryLayout<RenderModelQuad>.offset(of: \.positions)!
        let uvs = MemoryLayout<RenderModelQuad>.offset(of: \.uvs)!
        for (index,key) in [\ModelQuad.p0,\.p1,\.p2,\.p3].enumerated() {
            XCTAssertEqual(MemoryLayout<ModelQuad>.offset(of: key),positions+index*MemoryLayout<SIMD4<Float>>.stride)
        }
        for (index,key) in [\ModelQuad.uv0,\.uv1,\.uv2,\.uv3].enumerated() {
            XCTAssertEqual(MemoryLayout<ModelQuad>.offset(of: key),uvs+index*MemoryLayout<SIMD2<Float>>.stride)
        }
        layout(ObjectQuad.self,RenderObjectQuad.self)
        offset(\ObjectQuad.geometry,\RenderObjectQuad.geometry)
        offset(\ObjectQuad.material,\RenderObjectQuad.material)
    }

    func testPreviewWeatherAndMotionMemoryMatchesTheSharedShaderContract() {
        layout(PreviewVertex.self,RenderPreviewVertex.self)
        offset(\PreviewVertex.position,\RenderPreviewVertex.position)
        offset(\PreviewVertex.texture,\RenderPreviewVertex.texture)
        offset(\PreviewVertex.color,\RenderPreviewVertex.color)
        layout(WeatherColumn.self,RenderWeatherColumn.self)
        offset(\WeatherColumn.cell,\RenderWeatherColumn.cell)
        offset(\WeatherColumn.height,\RenderWeatherColumn.height)
        offset(\WeatherColumn.temperature,\RenderWeatherColumn.temperature)
        offset(\WeatherColumn.altitudeNoise,\RenderWeatherColumn.altitudeNoise)
        layout(EntityPartMotion.self,RenderPartMotion.self)
        offset(\EntityPartMotion.pivot,\RenderPartMotion.pivot)
        offset(\EntityPartMotion.axis,\RenderPartMotion.axis)
    }

    func testFrameFlagsDaylightAndAnimationHaveIndependentIntegerStorage() {
        var frame = CameraFrame(right: .zero,up: .zero,forward: .zero,projection: .zero,
                                flags: RenderEntityAnimation | (1 << 31),daylightLevel: 20,animationPhase: 65535)
        XCTAssertEqual(frame.flags,RenderEntityAnimation | (1 << 31))
        XCTAssertEqual(frame.animationPhase,65535)
        XCTAssertEqual(RenderDaylightScale(frame.flags,frame.daylightLevel),1)
        frame.flags |= RenderDaylightPreview
        XCTAssertEqual(RenderDaylightScale(frame.flags,frame.daylightLevel),20/Float(255))
        XCTAssertEqual(frame.animationPhase,65535)
        XCTAssertEqual(ViewOptions(dayTime: 6000).daylightLevel,255)
        XCTAssertEqual(ViewOptions(dayTime: 18000).daylightLevel,20)
    }
}
