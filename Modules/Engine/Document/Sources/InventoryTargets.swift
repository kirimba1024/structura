import Foundation
import Voxel
import WorldModel

package struct InventoryTarget: Identifiable, Equatable, Sendable {
    package let path: [NBTPath.Component]
    package let key: String
    package let owner: String
    package let equipment: Bool
    package var id: String { NBTOutline.row(.compound([:]), path: equipment ? path : path + [.key(key)]).pathText + (equipment ? " · Equipment" : "") }
    package var label: String { "\(owner) · \(id)" }
    package init(path: [NBTPath.Component], key: String, owner: String, equipment: Bool = false) {
        self.path = path
        self.key = key
        self.owner = owner
        self.equipment = equipment
    }
}

package enum InventoryTargets {
    package static func read(_ root: NBT, entities: Bool, includeEquipment: Bool = false, includingPassengers: Bool = true, check: () throws -> Void = {})
        throws -> [InventoryTarget]
    {
        var result: [InventoryTarget] = []
        func visit(_ node: NBT, path: [NBTPath.Component], owner: String) throws {
            try check()
            guard path.count <= 64, result.count < 4096 else { throw WorldError.invalid("Too many inventory owners; inspect typed NBT") }
            let keys = ["Items", "Inventory"].filter { node[$0] != nil }
            if entities, includeEquipment, EntityEquipmentEditing.supports(node) {
                result.append(InventoryTarget(path: path, key: "", owner: owner, equipment: true))
            }
            for key in keys { result.append(InventoryTarget(path: path, key: key, owner: owner)) }
            if keys.isEmpty, InventoryEditing.containsInventory(node) {
                result.append(InventoryTarget(path: path, key: "Items", owner: owner))
            }
            for (index, passenger) in (includingPassengers ? node["Passengers"]?.items ?? [] : []).enumerated() {
                try visit(passenger, path: path + [.key("Passengers"), .index(index)], owner: "\(passenger["id"]?.text ?? "Passenger") #\(index+1)")
            }
        }
        if entities {
            let nodes = root["Entities"]?.items ?? []
            for (index, node) in nodes.enumerated() {
                let name = node["id"]?.text ?? "Entity"
                try visit(node, path: [.key("Entities"), .index(index)], owner: nodes.count == 1 ? name : "\(name) #\(index+1)")
            }
        } else {
            try visit(root, path: [], owner: root["id"]?.text ?? "Block")
        }
        return result
    }
}
