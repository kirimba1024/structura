import Assets
import Foundation
import WorldModel
import simd

package enum DragonModel {
    package static func period(phase: Int?) -> Double { phase.map { (5...7).contains($0) } == true ? 0.5 : 0.25 }

    package static func assembly(_ root: ModelPart, phase: Int?, flap: Float = 0) -> ModelPart? {
        guard let neck = root.children["neck"], let head = root.children["head"],
            neck.transform.count == 9, head.transform.count == 9, flap.isFinite
        else { return nil }
        var children = root.children
        children.removeValue(forKey: "neck")
        for index in 0..<5 { children["neck_\(index)"] = neck }
        for index in 0..<12 { children["tail_\(index)"] = neck }
        let pose = DragonPose(flap: flap, sitting: phase.map { (5...7).contains($0) } == true)
        func apply(_ part: ModelPart, name: String, depth: Int) -> ModelPart {
            guard depth <= 32, part.transform.count == 9 else { return part }
            let values = DragonPose.component(name).map { pose.parameters(part.transform, part: $0) } ?? part.transform
            return ModelPart(
                transform: values, cubes: part.cubes,
                children: Dictionary(uniqueKeysWithValues: part.children.map { ($0.key, apply($0.value, name: $0.key, depth: depth + 1)) }),
                visible: part.visible)
        }
        return apply(ModelPart(transform: root.transform, cubes: root.cubes, children: children, visible: root.visible), name: "", depth: 0)
    }

    package static func geometry(_ root: ModelPart, phase: Int?, flap: Float = 0, animate: Bool = false) -> [ArticulatedModel.Face]? {
        guard let posed = assembly(root, phase: phase, flap: flap) else { return nil }
        let sitting = phase.map { (5...7).contains($0) } == true
        var faces: [ArticulatedModel.Face] = []
        func visit(_ part: ModelPart, name: String, parent: simd_float4x4, inherited: EntityPartMotion?, depth: Int) {
            guard depth <= 32, part.visible != false, part.transform.count == 9 else { return }
            let matrix = parent * EntityPartTransform.local(part.transform)
            var motion = inherited
            if animate, let component = DragonPose.component(name) {
                let joint = EntityPartMotion.Joint(parent: parent, rest: part.transform, channels: [], program: .dragon(component, sitting: sitting))
                motion = motion?.appending(joint) ?? EntityPartMotion(joints: [joint])
            }
            for cube in part.cubes {
                for quad in cube.quads where quad.count == 4 && quad.allSatisfy({ $0.count == 5 }) {
                    let vertices = quad.map { vertex in
                        let point = matrix * SIMD4(vertex[0], vertex[1], vertex[2], 1)
                        return [point.x, point.y, point.z, vertex[3], vertex[4]]
                    }
                    faces.append(.init(vertices: vertices, motion: motion))
                }
            }
            for (key, child) in part.children.sorted(by: { $0.key < $1.key }) {
                visit(child, name: key, parent: matrix, inherited: motion, depth: depth + 1)
            }
        }
        visit(posed, name: "", parent: matrix_identity_float4x4, inherited: nil, depth: 0)
        return faces
    }
}
