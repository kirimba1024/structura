import Foundation
import RenderStyle
import simd

package struct ObjectQuad: Equatable, Sendable {
    package let geometry: ModelQuad
    package let material: SIMD4<UInt32>

    package static func == (lhs: Self, rhs: Self) -> Bool {
        let a = lhs.geometry
        let b = rhs.geometry
        return lhs.material == rhs.material && a.p0 == b.p0 && a.p1 == b.p1 && a.p2 == b.p2 && a.p3 == b.p3
            && a.uv0 == b.uv0 && a.uv1 == b.uv1 && a.uv2 == b.uv2 && a.uv3 == b.uv3
    }

    package init(
        points: [SIMD3<Float>], uv: [SIMD2<Float>], tint: UInt32 = 0xffff_ffff, singleSided: Bool = false, lowAlphaCutoff: Bool = false,
        surface: SurfaceMaterial? = nil
    ) {
        let cross = simd_cross(points[1] - points[0], points[2] - points[0])
        let normal = simd_length_squared(cross) > 1e-12 ? simd_normalize(cross) : SIMD3<Float>(0, 1, 0)
        let shade = RenderNormalShade(normal.x, normal.y, normal.z)
        geometry = ModelQuad(
            p0: SIMD4(points[0], shade), p1: SIMD4(points[1], shade), p2: SIMD4(points[2], shade), p3: SIMD4(points[3], shade),
            uv0: uv[0], uv1: uv[1], uv2: uv[2], uv3: uv[3])
        let surface = surface ?? SurfaceMaterial(alpha: .cutout, cutoff: lowAlphaCutoff ? 0.1 : 0.5, singleSided: singleSided)
        material = SIMD4(
            tint, (surface.singleSided ? RenderObjectSingleSided : 0) | (surface.flags & RenderObjectSurfaceExtraMask) << RenderObjectSurfaceExtraShift,
            surface.flags & RenderObjectSurfaceMask & ~(RenderSurfaceSingleSided | RenderSurfaceTwoSided), 0)
    }

    private init(geometry: ModelQuad, material: SIMD4<UInt32>) {
        self.geometry = geometry
        self.material = material
    }
    package var singleSided: Bool { material.y & RenderObjectSingleSided != 0 }
    package var lowAlphaCutoff: Bool { material.z & RenderObjectLowAlphaCutoff != 0 }
    package var surface: SurfaceMaterial {
        SurfaceMaterial(flags: RenderObjectSurfaceFlags(material.y, material.z))
    }
    package var isCreature: Bool { material.z & RenderObjectCreature != 0 }
    package var opacity: Float { RenderObjectOpacity(material.z, material.w) }
    package var surfaceLayer: UInt8 { UInt8(material.z >> RenderObjectLayerShift & 255) }
    package var texture: Int? { material.z >> 16 == 0 ? nil : Int(material.z >> 16) - 1 }
    package func textured(_ texture: UInt16) -> Self {
        precondition(texture < UInt16.max)
        var values = material
        values.z = values.z & 65535 | (UInt32(texture) + 1) << 16
        return Self(geometry: geometry, material: values)
    }
    package func layered(_ layer: UInt8) -> Self {
        var values = material
        values.z = values.z & ~(255 << RenderObjectLayerShift) | UInt32(layer) << RenderObjectLayerShift
        return Self(geometry: geometry, material: values)
    }
    package func reshaped(_ points: [SIMD3<Float>]) -> Self {
        let shape = Self(points: points, uv: [geometry.uv0, geometry.uv1, geometry.uv2, geometry.uv3])
        return Self(geometry: shape.geometry, material: material)
    }
    package func lit(_ light: UInt8?) -> Self {
        guard let light else { return self }
        var values = material
        values.x = values.x & 0x00ff_ffff | UInt32(light) << 24
        values.z |= RenderObjectSavedLight
        return Self(geometry: geometry, material: values)
    }
    package var billboardIndex: UInt32 { RenderObjectBillboardIndex(material.y) }
    package func billboard(_ index: UInt32) -> Self {
        var values = material
        values.y =
            (material.y & (RenderObjectSingleSided | RenderObjectSurfaceExtraMask << RenderObjectSurfaceExtraShift)) | min(index, RenderObjectBillboardMask)
            << RenderObjectBillboardShift
        return Self(geometry: geometry, material: values)
    }
    package func block(at point: SIMD3<Int>) -> Self {
        var values = material
        values.w = RenderPackPosition(UInt32(point.x), Int32(point.y), UInt32(point.z))
        return Self(geometry: geometry, material: values)
    }
    package func creature(_ enabled: Bool = true) -> Self {
        var values = material
        if enabled, !isCreature, material.x >> 24 != 255 { values.w = RenderObjectOpacityFlag | material.x >> 24 }
        values.z = enabled ? values.z | RenderObjectCreature : values.z & ~RenderObjectCreature
        return Self(geometry: geometry, material: values)
    }
    package func translated(_ offset: SIMD3<Float>) -> Self {
        let p = SIMD4(offset, Float(0))
        let g = geometry
        return Self(
            geometry: ModelQuad(
                p0: g.p0 + p, p1: g.p1 + p, p2: g.p2 + p, p3: g.p3 + p,
                uv0: g.uv0, uv1: g.uv1, uv2: g.uv2, uv3: g.uv3), material: material)
    }
    package func rotated(degrees: Float) -> Self {
        if degrees == 0 { return self }
        let angle = degrees * Float.pi / 180
        let c = cos(angle)
        let s = sin(angle)
        let moved = points.map { p -> SIMD3<Float> in
            let x = p.x - 0.5
            let z = p.z - 0.5
            return SIMD3(c * x - s * z + 0.5, p.y, s * x + c * z + 0.5)
        }
        let turned = Self(points: moved, uv: [geometry.uv0, geometry.uv1, geometry.uv2, geometry.uv3], tint: material.x)
        return Self(geometry: turned.geometry, material: material)
    }
    package var points: [SIMD4<Float>] { [geometry.p0, geometry.p1, geometry.p2, geometry.p3] }
    package var valid: Bool {
        guard points.allSatisfy({ p in (0..<4).allSatisfy { p[$0].isFinite && abs(p[$0]) <= 65536 } }) else { return false }
        let tiled = texture != nil
        return [geometry.uv0, geometry.uv1, geometry.uv2, geometry.uv3].allSatisfy { uv in
            guard uv.x.isFinite, uv.y.isFinite else { return false }
            if tiled { return abs(uv.x) <= 65536 && abs(uv.y) <= 65536 }
            return uv.x >= 0 && uv.y >= 0 && uv.x <= 1 && uv.y <= 1
        }
    }
}
