import WorldModel

package struct InventoryOwner: Equatable, Sendable {
    private enum Anchor: Equatable, Sendable {
        case entity(EntityIdentity)
        case list(NBT)
    }

    private let anchors: [Anchor]

    package init(root: NBT, path: [NBTPath.Component]) throws {
        var node = root
        var anchors: [Anchor] = []
        if let identity = EntityIdentity(root) { anchors.append(.entity(identity)) }
        for component in path {
            switch component {
            case .key(let key):
                guard let value = node[key] else { throw WorldError.invalid("This inventory no longer exists") }
                node = value
            case .index(let index):
                guard case .list(_, let values) = node, values.indices.contains(index) else { throw WorldError.invalid("This inventory no longer exists") }
                let value = values[index]
                if let identity = EntityIdentity(value),
                    !values.indices.contains(where: { sibling in sibling != index && EntityIdentity(values[sibling]) == identity })
                {
                    anchors.append(.entity(identity))
                } else {
                    anchors.append(.list(node))
                }
                node = value
            }
        }
        self.anchors = anchors
    }

    package static func check(_ expected: Self?, root: NBT, path: NBTPath) throws {
        if let expected {
            guard expected == (try Self(root: root, path: path.components)) else {
                throw WorldError.invalid("The inventory owner changed in Raw NBT. Your input was kept; review the original owner before accepting it.")
            }
        } else if path.components.contains(where: {
            if case .index = $0 { return true }
            return false
        }) {
            throw WorldError.invalid("Reload this inventory before accepting input; its owner has not been verified. Your input was kept.")
        }
    }
}
