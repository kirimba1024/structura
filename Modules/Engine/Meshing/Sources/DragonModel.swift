import Assets
import Foundation
import WorldModel
import simd

package enum DragonModel {

    package static func assembly(_ root: ModelPart, phase: Int?) -> ModelPart? {
        guard let neck = root.children["neck"], let head = root.children["head"],
            neck.transform.count == 9, head.transform.count == 9
        else { return nil }
        var children = root.children
        children.removeValue(forKey: "neck")
        for index in 0..<5 { children["neck_\(index)"] = neck }
        for index in 0..<12 { children["tail_\(index)"] = neck }
        let pose = DragonPose(sitting: phase.map { (5...7).contains($0) } == true)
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

    package static func geometry(_ root: ModelPart, phase: Int?) -> [[[Float]]]? {
        assembly(root, phase: phase).map { ArticulatedModel.faces($0, data: .compound([:])) }
    }
}
