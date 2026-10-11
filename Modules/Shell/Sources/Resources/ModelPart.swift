import Foundation

struct ModelPart: Decodable,Sendable {
    struct Cube: Decodable,Sendable { let quads: [[[Float]]] }
    let transform: [Float]
    let cubes: [Cube]
    let children: [String: ModelPart]
    var visible: Bool? = nil
    static func attachedHead(_ node: ModelPart) -> ModelPart {
        var children = node.children.mapValues(attachedHead)
        if let head = children["head"],head.transform.count == 9 {
            var attached = head.children
            for name in ["beak","wattle","red_thing"] {
                guard let part = children.removeValue(forKey: name),part.transform.count == 9 else { continue }
                var transform = part.transform
                for axis in 0..<3 { transform[axis] -= head.transform[axis] }
                attached[name] = ModelPart(transform: transform,cubes: part.cubes,children: part.children,visible: part.visible)
            }
            children["head"] = ModelPart(transform: head.transform,cubes: head.cubes,children: attached,visible: head.visible)
        }
        return ModelPart(transform: node.transform,cubes: node.cubes,children: children,visible: node.visible)
    }

}
