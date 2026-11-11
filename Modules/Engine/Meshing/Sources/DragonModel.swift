import Assets
import Foundation
import WorldModel
import simd

package enum DragonModel {
    package static func assembly(_ root: ModelPart, phase: Int?) -> ModelPart? {
        guard let neck = root.children["neck"], let head = root.children["head"],
            neck.transform.count == 9, head.transform.count == 9
        else { return nil }
        let wave = Float(sin(-1.0) + 1)
        let bob = (wave * wave + wave * 2) * 0.05
        let sitting = phase.map { (5...7).contains($0) } ?? false
        var children = root.children
        children.removeValue(forKey: "neck")
        var position = SIMD3<Float>(0, 20, -12)
        for index in 0..<5 {
            let pitch = cos(Float(index) * 0.45) * 0.15 + (sitting ? Float(index) * Float.pi / 180 * 7.5 : 0)
            children["neck_\(index)"] = pose(neck, position: position, rotation: SIMD3(pitch, 0, 0))
            position.y += sin(pitch) * 10
            position.z -= cos(pitch) * 10
        }
        var headChildren = head.children
        if let jaw = headChildren["jaw"] { headChildren["jaw"] = pose(jaw, rotation: SIMD3(0.2, 0, 0)) }
        children["head"] = pose(head, position: position, rotation: SIMD3(sitting ? Float.pi / 4 : 0, 0, 0), children: headChildren)
        if let body = children["body"] { children["body"] = pose(body, rotation: .zero) }
        for (side, sign) in [("left", Float(1)), ("right", Float(-1))] {
            if let wing = children[side + "_wing"] {
                var wingChildren = wing.children
                if let tip = wingChildren[side + "_wing_tip"] {
                    wingChildren[side + "_wing_tip"] = pose(tip, rotation: SIMD3(0, 0, Float(sin(2.0) + 0.5) * 0.75 * sign))
                }
                children[side + "_wing"] = pose(wing, rotation: SIMD3(-0.075, -0.25 * sign, -0.1 * sign), children: wingChildren)
            }
            leg(side + "_front_leg", rotations: [1.3 + bob * 0.1, -0.5 - bob * 0.1, 0.75 + bob * 0.1], children: &children)
            leg(side + "_hind_leg", rotations: [1 + bob * 0.1, 0.5 + bob * 0.1, 0.75 + bob * 0.1], children: &children)
        }
        position = SIMD3(0, 10, 60)
        var pitch: Float = 0
        for index in 0..<12 {
            pitch += sin(Float(index) * 0.45) * 0.05
            children["tail_\(index)"] = pose(neck, position: position, rotation: SIMD3(pitch, .pi, 0))
            position.y += sin(pitch) * 10
            position.z += cos(pitch) * 10
        }
        return ModelPart(
            transform: [0, (bob - 2) * 16, -32, bob * 2 * Float.pi / 180, 0, 0, 1, 1, 1], cubes: root.cubes, children: children, visible: root.visible)
    }

    package static func geometry(_ root: ModelPart, phase: Int?) -> [[[Float]]]? {
        assembly(root, phase: phase).map { ArticulatedModel.faces($0, data: .compound([:])) }
    }

    private static func leg(_ name: String, rotations: [Float], children: inout [String: ModelPart]) {
        guard let leg = children[name] else { return }
        var parts = leg.children
        if let tip = parts[name + "_tip"] {
            var tipParts = tip.children
            let footName = String(name.dropLast(4)) + "_foot"
            if let foot = tipParts[footName] { tipParts[footName] = pose(foot, rotation: SIMD3(rotations[2], 0, 0)) }
            parts[name + "_tip"] = pose(tip, rotation: SIMD3(rotations[1], 0, 0), children: tipParts)
        }
        children[name] = pose(leg, rotation: SIMD3(rotations[0], 0, 0), children: parts)
    }

    private static func pose(_ part: ModelPart, position: SIMD3<Float>? = nil, rotation: SIMD3<Float>, children: [String: ModelPart]? = nil) -> ModelPart {
        guard part.transform.count == 9 else { return part }
        var transform = part.transform
        if let position { for axis in 0..<3 { transform[axis] = position[axis] } }
        for axis in 0..<3 { transform[axis + 3] = rotation[axis] }
        return ModelPart(transform: transform, cubes: part.cubes, children: children ?? part.children, visible: part.visible)
    }
}
