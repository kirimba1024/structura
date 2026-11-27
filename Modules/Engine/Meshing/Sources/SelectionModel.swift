import Assets
import Foundation
import RenderStyle
import Voxel
import WorldModel
import simd

package struct SelectionModel: Sendable {
    package static let cellLimit = 2_097_152
    package static let faceLimit = PreviewGeometry.faceLimit
    package let opaque: [PreviewVertex]
    package let translucent: [PreviewVertex]
    package let center: SIMD3<Float>
    package let radius: Float
    package let halfExtent: SIMD3<Float>
    package let faces: Int
    package var hasAnimatedTextures = false
    package var overlays: [PreviewVertex] = []
    package var motions: [EntityPartMotion] = []
    package var hasIdleAnimation: Bool { motions.contains(where: \.hasIdleAnimation) }

    package static func build(_ value: BlockClipboard, materials: MaterialLibrary, check: @Sendable () throws -> Void = {}) throws -> Self {
        let mesh = try SurfaceMesh.build(value, materials: materials, check: check)
        return try build(mesh, materials: materials, fallback: SIMD3(Float(value.size.x), Float(value.size.y), Float(value.size.z)), check: check)
    }

    package static func build(
        _ mesh: SurfaceMesh, materials: MaterialLibrary, fallback: SIMD3<Float> = SIMD3(repeating: 1), check: @Sendable () throws -> Void = {}
    ) throws -> Self {
        guard mesh.faces.count + mesh.animationFaces.count <= faceLimit else {
            throw WorldError.invalid("The 3D view shows up to \(faceLimit.formatted()) faces; this selection has \(mesh.faces.count.formatted())")
        }
        var opaque: [PreviewVertex] = []
        var translucent: [PreviewVertex] = []
        var overlays: [PreviewVertex] = []
        var motions: [EntityPartMotion] = []
        var motionIndices: [EntityPartMotion: Int] = [:]
        try check()
        for face in [mesh.faces, mesh.animationFaces].joined() {
            var motionIndex = 0
            if let motion = face.motion, motion.valid {
                if let index = motionIndices[motion] {
                    motionIndex = index
                } else if motions.count < Int(RenderMotionLimit) {
                    motions.append(motion)
                    motionIndex = motions.count
                    motionIndices[motion] = motionIndex
                }
            }
            for i in [0, 1, 2, 0, 2, 3] {
                let vertex = PreviewVertex(
                    position: SIMD4(face.points[i], face.previewFlags),
                    texture: SIMD4(face.uv[i].x, face.uv[i].y, Float(face.texture), Float(RenderPackPreviewReference(0, UInt32(motionIndex), 0))),
                    color: face.baseColor, shade: face.shade, ambient: face.previewAmbient(at: i))
                if face.overlay || face.layer > 0 && face.material.alpha != .blend {
                    overlays.append(vertex)
                } else if face.material.alpha == .blend {
                    translucent.append(vertex)
                } else {
                    opaque.append(vertex)
                }
            }
        }
        let bounds = mesh.bounds ?? (lower: SIMD3<Float>.zero, upper: fallback)
        return Self(
            opaque: opaque, translucent: translucent, center: (bounds.lower + bounds.upper) / 2,
            radius: max(0.25, simd_length(bounds.upper - bounds.lower) / 2), faces: mesh.faces.count,
            hasAnimatedTextures: mesh.faces.contains { materials.isAnimatedTexture($0.texture) }, overlays: overlays, motions: motions,
            halfExtent: max(SIMD3(repeating: 0.001), (bounds.upper - bounds.lower) / 2))
    }
    package init(
        opaque: [PreviewVertex], translucent: [PreviewVertex], center: SIMD3<Float>, radius: Float, faces: Int, hasAnimatedTextures: Bool = false,
        overlays: [PreviewVertex] = [], motions: [EntityPartMotion] = [], halfExtent: SIMD3<Float>? = nil
    ) {
        self.opaque = opaque
        self.translucent = translucent
        self.center = center
        self.radius = radius
        self.halfExtent = halfExtent ?? SIMD3(repeating: radius / sqrt(3))
        self.faces = faces
        self.hasAnimatedTextures = hasAnimatedTextures
        self.overlays = overlays
        self.motions = motions
    }
}
