import Foundation

package struct ModelPart: Decodable, Sendable {
    package struct Cube: Decodable, Sendable {
        package let quads: [[[Float]]]
        package init(quads: [[[Float]]]) {
            self.quads = quads
        }
    }
    package let transform: [Float]
    package let cubes: [Cube]
    package let children: [String: ModelPart]
    package var visible: Bool? = nil
    package static func attachedHead(_ node: ModelPart) -> ModelPart {
        var children = node.children.mapValues(attachedHead)
        if let head = children["head"], head.transform.count == 9 {
            var attached = head.children
            for name in ["beak", "wattle", "red_thing"] {
                guard let part = children.removeValue(forKey: name), part.transform.count == 9 else { continue }
                var transform = part.transform
                for axis in 0..<3 { transform[axis] -= head.transform[axis] }
                attached[name] = ModelPart(transform: transform, cubes: part.cubes, children: part.children, visible: part.visible)
            }
            children["head"] = ModelPart(transform: head.transform, cubes: head.cubes, children: attached, visible: head.visible)
        }
        return ModelPart(transform: node.transform, cubes: node.cubes, children: children, visible: node.visible)
    }
    package init(transform: [Float], cubes: [Cube], children: [String: ModelPart], visible: Bool? = nil) {
        self.transform = transform
        self.cubes = cubes
        self.children = children
        self.visible = visible
    }

}
