import Voxel
import Meshing
import WorldModel
import Foundation

package struct InventoryTarget: Identifiable, Equatable, Sendable {
    package let path: [NBTPath.Component]
    package let key: String
    package let owner: String
    package var id: String { NBTOutline.row(.compound([:]),path: path+[.key(key)]).pathText }
    package var label: String { "\(owner) · \(id)" }
    package init(path: [NBTPath.Component], key: String, owner: String) {
        self.path = path
        self.key = key
        self.owner = owner
    }
}

package enum InventoryTargets {
    package static func read(_ root: NBT,entities: Bool,check: () throws -> Void = {}) throws -> [InventoryTarget] {
        var result: [InventoryTarget] = []
        func visit(_ node: NBT,path: [NBTPath.Component],owner: String) throws {
            try check()
            guard path.count <= 64,result.count < 4096 else { throw WorldError.invalid("Too many inventory owners; inspect typed NBT") }
            let keys = ["Items","Inventory"].filter { node[$0] != nil }
            for key in keys { result.append(InventoryTarget(path: path,key: key,owner: owner)) }
            if keys.isEmpty,InventoryEditing.containsInventory(node) {
                result.append(InventoryTarget(path: path,key: "Items",owner: owner))
            }
            for (index,passenger) in (node["Passengers"]?.items ?? []).enumerated() {
                try visit(passenger,path: path+[.key("Passengers"),.index(index)],owner: "\(passenger["id"]?.text ?? "Passenger") #\(index+1)")
            }
        }
        if entities {
            for (index,node) in (root["Entities"]?.items ?? []).enumerated() {
                try visit(node,path: [.key("Entities"),.index(index)],owner: "\(node["id"]?.text ?? "Entity") #\(index+1)")
            }
        } else { try visit(root,path: [],owner: root["id"]?.text ?? "Block") }
        return result
    }
}
