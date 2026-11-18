import Assets
import Formats
import Foundation
import RenderStyle
import Voxel
import WorldModel
import simd

package struct EntityPreview: Sendable {
    package let geometry: PreviewGeometry
    package let shape: EntityShape?

    package static func build(
        before: WorldEntity, after: WorldEntity, materials: MaterialLibrary, bed: BlockState? = nil, check: @Sendable () throws -> Void = {}
    ) throws -> Self {
        try check()
        let origin = try EntityTree.block(after.data)
        let mesh = try SurfaceMesh.build(entity: after, materials: materials, bed: bed, check: check)
        guard mesh.faces.count <= PreviewGeometry.faceLimit else {
            throw WorldError.invalid("Entity preview supports up to \(PreviewGeometry.faceLimit.formatted()) faces")
        }
        var vertices: [PreviewVertex] = []
        var motions: [EntityPartMotion] = []
        vertices.reserveCapacity(mesh.faces.count * 6)
        for face in mesh.faces {
            try check()
            let motionIndex = try PreviewGeometry.displayMotion(face.motion, into: &motions)
            for i in [0, 1, 2, 0, 2, 3] {
                vertices.append(
                    PreviewVertex(
                        position: SIMD4(face.points[i], face.previewFlags),
                        texture: SIMD4(face.uv[i].x, face.uv[i].y, Float(face.texture), Float(RenderPackPreviewReference(0, motionIndex, 0))),
                        color: face.color(at: i)))
            }
        }
        let nodes = try EntityTree.renderNodes([before.data]) + EntityTree.renderNodes([after.data])
        let keys = try Set(nodes.map(EntityTree.digest))
        let geometry = PreviewGeometry(
            vertices: vertices, origin: origin, changedCells: 2, replacedEntities: keys, effects: try EntityEffect.read(after).map { [$0] } ?? [],
            motions: motions)
        let shape =
            mesh.limitations.contains(MeshApproximation.entity(after.id))
            ? nil
            : EntityShape.build(mesh, origin: origin.vector, labelAnchor: EntityLabelAnchor(after, models: materials.objects, origin: origin.vector, bed: bed))
        return Self(geometry: geometry, shape: shape)
    }
    package init(geometry: PreviewGeometry, shape: EntityShape?) {
        self.geometry = geometry
        self.shape = shape
    }

    package static func group(
        before: [WorldEntity], after: [WorldEntity], materials: MaterialLibrary,
        check: @Sendable () throws -> Void = {}
    ) throws -> PreviewGeometry {
        guard let first = before.first, after.isEmpty || after.count == before.count else { throw WorldError.invalid("Invalid entity group preview") }
        var builder = PreviewGeometry.Builder(origin: try EntityTree.block((after.first ?? first).data))
        for (index, entity) in before.enumerated() {
            try check()
            var geometry = try build(before: entity, after: after.isEmpty ? entity : after[index], materials: materials, check: check).geometry
            if after.isEmpty {
                geometry = PreviewGeometry(
                    vertices: try geometry.vertices.enumerated().map { index, vertex in
                        if index & 4095 == 0 { try check() }
                        var texture = vertex.texture
                        texture.w = Float(UInt32(texture.w) & ~RenderPreviewModeMask | RenderPreviewRemoved)
                        return PreviewVertex(position: vertex.position, texture: texture, color: vertex.color)
                    }, origin: geometry.origin, changedCells: 1, replacedEntities: geometry.replacedEntities, motions: geometry.motions)
            }
            try builder.append(geometry, check: check)
        }
        return try builder.geometry(check: check)
    }
}
