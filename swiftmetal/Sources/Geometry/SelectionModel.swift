import Foundation
import simd

struct SelectionModel: Sendable {
    static let cellLimit = 2_097_152
    static let faceLimit = 131_072
    let opaque: [PreviewVertex]
    let translucent: [PreviewVertex]
    let center: SIMD3<Float>
    let radius: Float
    let faces: Int

    static func build(_ value: BlockClipboard,materials: MaterialLibrary) throws -> Self {
        let mesh = try SurfaceMesh.build(value,materials: materials)
        guard mesh.faces.count <= faceLimit else {
            throw WorldError.invalid("The 3D view shows up to \(faceLimit.formatted()) faces; this selection has \(mesh.faces.count.formatted())")
        }
        var opaque: [PreviewVertex] = [],translucent: [PreviewVertex] = []
        for face in mesh.faces {
            for i in [0,1,2,0,2,3] {
                let vertex = PreviewVertex(position: SIMD4(face.points[i],1),texture: SIMD4(face.uv[i].x,face.uv[i].y,Float(face.texture),0),color: face.color(at: i))
                if face.color.w < 1 { translucent.append(vertex) } else { opaque.append(vertex) }
            }
        }
        let size = SIMD3<Float>(Float(value.size.x),Float(value.size.y),Float(value.size.z))
        return Self(opaque: opaque,translucent: translucent,center: size/2,radius: max(1,simd_length(size)/2),faces: mesh.faces.count)
    }
}
