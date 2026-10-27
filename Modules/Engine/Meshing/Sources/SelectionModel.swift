import RenderStyle
import Voxel
import Assets
import WorldModel
import Foundation
import simd

package struct SelectionModel: Sendable {
    package static let cellLimit = 2_097_152
    package static let faceLimit = PreviewGeometry.faceLimit
    package let opaque: [PreviewVertex]
    package let translucent: [PreviewVertex]
    package let center: SIMD3<Float>
    package let radius: Float
    package let faces: Int
    package var hasAnimatedTextures = false
    package var overlays: [PreviewVertex] = []
    package var motions: [EntityPartMotion] = []

    package static func build(_ value: BlockClipboard,materials: MaterialLibrary,check: @Sendable () throws -> Void = {}) throws -> Self {
        let mesh = try SurfaceMesh.build(value,materials: materials,check: check)
        return try build(mesh,materials: materials,fallback: SIMD3(Float(value.size.x),Float(value.size.y),Float(value.size.z)),check: check)
    }

    package static func build(_ mesh: SurfaceMesh,materials: MaterialLibrary,fallback: SIMD3<Float> = SIMD3(repeating: 1),check: @Sendable () throws -> Void = {}) throws -> Self {
        guard mesh.faces.count <= faceLimit else {
            throw WorldError.invalid("The 3D view shows up to \(faceLimit.formatted()) faces; this selection has \(mesh.faces.count.formatted())")
        }
        var opaque: [PreviewVertex] = [],translucent: [PreviewVertex] = [],overlays: [PreviewVertex] = []
        var motions: [EntityPartMotion] = [],motionIndices: [EntityPartMotion: Int] = [:]
        try check()
        for face in mesh.faces {
            var motionIndex = 0
            if let motion = face.motion,motion.valid {
                if let index = motionIndices[motion] { motionIndex = index }
                else if motions.count < Int(RenderMotionLimit) { motions.append(motion); motionIndex = motions.count; motionIndices[motion] = motionIndex }
            }
            for i in [0,1,2,0,2,3] {
                let vertex = PreviewVertex(position: SIMD4(face.points[i],face.singleSided ? RenderPreviewSingleSided : RenderPreviewTwoSided),texture: SIMD4(face.uv[i].x,face.uv[i].y,Float(face.texture),Float(motionIndex<<RenderPreviewMotionShift)),color: face.color(at: i))
                if face.overlay { overlays.append(vertex) }
                else if face.color.w < 1 { translucent.append(vertex) } else { opaque.append(vertex) }
            }
        }
        let bounds = mesh.bounds ?? (lower: SIMD3<Float>.zero,upper: fallback)
        return Self(opaque: opaque,translucent: translucent,center: (bounds.lower+bounds.upper)/2,
            radius: max(0.25,simd_length(bounds.upper-bounds.lower)/2),faces: mesh.faces.count,
            hasAnimatedTextures: mesh.faces.contains { face in materials.animations.contains { $0.base == face.texture } },overlays: overlays,motions: motions)
    }
    package init(opaque: [PreviewVertex], translucent: [PreviewVertex], center: SIMD3<Float>, radius: Float, faces: Int, hasAnimatedTextures: Bool = false, overlays: [PreviewVertex] = [],motions: [EntityPartMotion] = []) {
        self.opaque = opaque
        self.translucent = translucent
        self.center = center
        self.radius = radius
        self.faces = faces
        self.hasAnimatedTextures = hasAnimatedTextures
        self.overlays = overlays
        self.motions = motions
    }
}
