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
        before: WorldEntity, after: WorldEntity, materials: MaterialLibrary, bed: BlockState? = nil,
        columns: [ColumnAddress: ChunkColumn] = [:], check: @Sendable () throws -> Void = {}
    ) throws -> Self {
        try check()
        let origin = try EntityTree.block(after.data)
        let mesh = try SurfaceMesh.build(entity: after, materials: materials, bed: bed, columns: columns, check: check)
        guard mesh.faces.count <= PreviewGeometry.faceLimit else {
            throw WorldError.invalid("Entity preview supports up to \(PreviewGeometry.faceLimit.formatted()) faces")
        }
        var vertices: [PreviewVertex] = []
        var motions: [EntityPartMotion] = []
        vertices.reserveCapacity(mesh.faces.count * 6)
        for face in mesh.faces {
            try check()
            let motionIndex = try PreviewGeometry.displayMotion(face.motion, into: &motions)
            let flags = Float(RenderPackPreviewFlags(UInt32(face.previewFlags), face.savedLight == nil ? 0 : 1, 0))
            for i in [0, 1, 2, 0, 2, 3] {
                vertices.append(
                    PreviewVertex(
                        position: SIMD4(face.points[i], flags),
                        texture: SIMD4(
                            face.uv[i].x, face.uv[i].y, Float(face.texture),
                            Float(RenderPackPreviewReference(0, motionIndex, UInt32(face.savedLight ?? 0)))),
                        color: face.baseColor, shade: face.shade, ambient: face.previewAmbient(at: i)))
            }
        }
        let nodes = try EntityTree.renderEntities([before.data], vehicle: before.vehicle) + EntityTree.renderEntities([after.data], vehicle: after.vehicle)
        let keys = try Set(nodes.map(EntityTree.renderKey))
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
        before: [WorldEntity], after: [WorldEntity], materials: MaterialLibrary, columns: [ColumnAddress: ChunkColumn] = [:],
        check: @Sendable () throws -> Void = {}
    ) throws -> PreviewGeometry {
        guard let first = before.first, after.isEmpty || after.count == before.count else { throw WorldError.invalid("Invalid entity group preview") }
        var builder = PreviewGeometry.Builder(origin: try EntityTree.block((after.first ?? first).data))
        for (index, entity) in before.enumerated() {
            try check()
            var geometry = try build(
                before: entity, after: after.isEmpty ? entity : after[index], materials: materials, columns: columns, check: check
            ).geometry
            if after.isEmpty {
                geometry = PreviewGeometry(
                    vertices: try geometry.vertices.enumerated().map { index, vertex in
                        if index & 4095 == 0 { try check() }
                        var texture = vertex.texture
                        texture.w = Float(UInt32(texture.w) & ~RenderPreviewModeMask | RenderPreviewRemoved)
                        return PreviewVertex(position: vertex.position, texture: texture, color: vertex.color, shade: vertex.shade, ambient: vertex.ambient)
                    }, origin: geometry.origin, changedCells: 1, replacedEntities: geometry.replacedEntities, motions: geometry.motions)
            }
            try builder.append(geometry, check: check)
        }
        return try builder.geometry(check: check)
    }

    package static func lightColumns(for entities: [WorldEntity]) throws -> Set<ColumnAddress> {
        var columns = Set<ColumnAddress>()
        for entity in entities {
            let owner = try EntityTree.block(entity.data).column
            let coverage = Set([owner] + owner.neighbors)
            let nodes = try WorldEntity.read(.list(type: 10, [entity.data]))
            for node in nodes {
                let column = try BlockPosition.containing(node.position).column
                if coverage.contains(column) { columns.insert(column) }
            }
        }
        return columns
    }
}
