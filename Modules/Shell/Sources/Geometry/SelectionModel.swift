import WorldModel
import Foundation
import simd

struct SelectionModel: Sendable {
    static let cellLimit = 2_097_152
    static let faceLimit = PreviewGeometry.faceLimit
    let opaque: [PreviewVertex]
    let translucent: [PreviewVertex]
    let center: SIMD3<Float>
    let radius: Float
    let faces: Int
    var hasAnimatedTextures = false
    var overlays: [PreviewVertex] = []

    static func build(_ value: BlockClipboard,materials: MaterialLibrary,check: @Sendable () throws -> Void = {}) throws -> Self {
        let mesh = try SurfaceMesh.build(value,materials: materials,check: check)
        return try build(mesh,materials: materials,fallback: SIMD3(Float(value.size.x),Float(value.size.y),Float(value.size.z)),check: check)
    }

    static func build(_ mesh: SurfaceMesh,materials: MaterialLibrary,fallback: SIMD3<Float> = SIMD3(repeating: 1),check: @Sendable () throws -> Void = {}) throws -> Self {
        guard mesh.faces.count <= faceLimit else {
            throw WorldError.invalid("The 3D view shows up to \(faceLimit.formatted()) faces; this selection has \(mesh.faces.count.formatted())")
        }
        var opaque: [PreviewVertex] = [],translucent: [PreviewVertex] = [],overlays: [PreviewVertex] = []
        try check()
        for face in mesh.faces {
            for i in [0,1,2,0,2,3] {
                let vertex = PreviewVertex(position: SIMD4(face.points[i],face.singleSided ? 2 : 1),texture: SIMD4(face.uv[i].x,face.uv[i].y,Float(face.texture),0),color: face.color(at: i))
                if face.overlay { overlays.append(vertex) }
                else if face.color.w < 1 { translucent.append(vertex) } else { opaque.append(vertex) }
            }
        }
        let bounds = mesh.bounds ?? (lower: SIMD3<Float>.zero,upper: fallback)
        return Self(opaque: opaque,translucent: translucent,center: (bounds.lower+bounds.upper)/2,
            radius: max(0.25,simd_length(bounds.upper-bounds.lower)/2),faces: mesh.faces.count,
            hasAnimatedTextures: mesh.faces.contains { face in materials.animations.contains { $0.base == face.texture } },overlays: overlays)
    }
}
