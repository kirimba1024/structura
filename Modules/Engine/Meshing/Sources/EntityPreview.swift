import RenderStyle
import Voxel
import Formats
import Assets
import WorldModel
import Foundation
import simd

package struct EntityPreview: Sendable {
    package let geometry: PreviewGeometry
    package let shape: EntityShape?

    package static func build(before: WorldEntity,after: WorldEntity,materials: MaterialLibrary,check: @Sendable () throws -> Void = {}) throws -> Self {
        try check()
        let origin = try EntityTree.block(after.data)
        let mesh = try SurfaceMesh.build(entity: after,materials: materials,check: check)
        guard mesh.faces.count <= PreviewGeometry.faceLimit else { throw WorldError.invalid("Entity preview supports up to \(PreviewGeometry.faceLimit.formatted()) faces") }
        var vertices: [PreviewVertex] = []
        vertices.reserveCapacity(mesh.faces.count*6)
        for face in mesh.faces {
            try check()
            for i in [0,1,2,0,2,3] {
                vertices.append(PreviewVertex(position: SIMD4(face.points[i],face.singleSided ? RenderPreviewSingleSided : RenderPreviewTwoSided),
                    texture: SIMD4(face.uv[i].x,face.uv[i].y,Float(face.texture),0),color: face.color(at: i)))
            }
        }
        let nodes = try EntityTree.renderNodes([before.data])+EntityTree.renderNodes([after.data])
        let keys = try Set(nodes.map(EntityTree.digest))
        let geometry = PreviewGeometry(vertices: vertices,origin: origin,changedCells: 2,replacedEntities: keys,effects: try EntityEffect.read(after).map { [$0] } ?? [])
        let shape = mesh.limitations.contains(MeshApproximation.entity(after.id)) ? nil : EntityShape.build(mesh,origin: origin.vector)
        return Self(geometry: geometry,shape: shape)
    }
    package init(geometry: PreviewGeometry, shape: EntityShape?) {
        self.geometry = geometry
        self.shape = shape
    }
}
