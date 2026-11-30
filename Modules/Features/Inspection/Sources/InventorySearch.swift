import Document
import Formats
import Foundation
import Meshing
import Voxel
import WorldModel

package struct InventoryMatch: Equatable, Sendable {
    package let identity: String
    package let count: Int
    package let path: [NBTPath.Component]
    package let countKey: String
    package let slot: Int?
    package var pathText: String { NBTOutline.row(.compound([:]), path: path).pathText }
    package init(identity: String, count: Int, path: [NBTPath.Component], countKey: String, slot: Int?) {
        self.identity = identity
        self.count = count
        self.path = path
        self.countKey = countKey
        self.slot = slot
    }

    fileprivate init?(stack: NBT, path: [NBTPath.Component]) {
        guard let key = ItemStackSchema.storedCountKey(in: stack), let id = stack["id"]?.text, id.contains(":"),
            let count = stack[key], (1...4).contains(count.tag), let amount = count.integer, amount > 0
        else { return nil }
        self.init(identity: id, count: amount, path: path, countKey: key, slot: stack["Slot"]?.integer)
    }

    package func matches(in root: NBT) -> Bool {
        guard let stack = NBTPath(components: path).value(in: root) else { return false }
        return Self(stack: stack, path: path) == self
    }
}

package enum InventorySearch {
    package static func visit(
        _ root: NBT, text: String, exactID: String? = nil, includingPassengers: Bool = true, check: () throws -> Void = {},
        record: (InventoryMatch) throws -> Void
    ) throws {
        let words = ObjectSearch.words(text)
        guard text.count <= 256 else { throw WorldError.invalid("Search text must contain at most 256 characters") }
        var visited = 0
        func walk(_ node: NBT, path: [NBTPath.Component]) throws {
            visited += 1
            if visited & 255 == 0 { try check() }
            guard path.count <= 64, visited <= 1_000_000 else { throw WorldError.invalid("Inventory data exceeds the search limit; inspect typed NBT") }
            switch node {
            case .compound(let fields):
                if let item = InventoryMatch(stack: node, path: path), exactID == nil || item.identity == exactID,
                    ObjectSearch.matches(item.identity + " " + ObjectNames.itemName(node), words: words)
                {
                    try record(item)
                }
                for key in fields.keys.sorted() where includingPassengers || key != "Passengers" { try walk(fields[key]!, path: path + [.key(key)]) }
            case .list(_, let values):
                for (index, value) in values.enumerated() { try walk(value, path: path + [.index(index)]) }
            default: break
            }
        }
        try check()
        try walk(root, path: [])
    }

    package static func search(
        _ columns: [ChunkColumn], text: String, region: BlockSelection? = nil, cells: Set<BlockPosition>? = nil,
        players: [PlayerData] = [], limit: Int = ObjectSearch.limit, center: SIMD3<Double>? = nil,
        exactID: String? = nil, shape: SelectionShape = .box, thickness: Int = 1, dimension: String? = nil,
        check: () throws -> Void = { try Task.checkCancellation() }
    ) throws -> ObjectSearchResult {
        try check()
        var result = ObjectSearchResult(searchedColumns: columns.count)
        let limit = max(0, min(ObjectSearch.limit, limit))
        func nearer(_ a: ObjectMatch, _ b: ObjectMatch) -> Bool {
            guard let center else { return a.id < b.id }
            return ObjectSearch.nearer(a, b, center: center, dimension: dimension)
        }
        func included(_ point: BlockPosition) -> Bool {
            (region.map { shape.contains(point, in: $0, thickness: thickness) } ?? true) && (cells?.contains(point) ?? true)
        }
        func owner(_ root: NBT, identity: String, position: SIMD3<Double>?, entity: WorldEntity? = nil, player: PlayerData? = nil) throws {
            let point = position.map { BlockPosition(x: Int(floor($0.x)), y: Int(floor($0.y)), z: Int(floor($0.z))) }
            guard point.map(included) ?? (region == nil && cells == nil) else { return }
            try visit(root, text: text, exactID: exactID, includingPassengers: entity == nil, check: check) { item in
                if limit > 0 {
                    let label = "\(ObjectNames.display(item.identity)) ×\(item.count) · \(player?.name ?? ObjectNames.display(identity))"
                    result.matches.append(
                        ObjectMatch(
                            id: result.total, isCreature: entity != nil, identity: identity, block: point,
                            position: position, label: label, entity: entity, item: item, playerID: player?.id, dimension: player?.dimension))
                    if result.matches.count >= max(2, limit * 2) {
                        result.matches.sort(by: nearer)
                        result.matches = Array(result.matches.prefix(limit))
                    }
                }
                result.total += 1
            }
        }
        for column in columns.sorted(by: { $0.address < $1.address }) {
            try check()
            for object in column.blockEntities.sorted(by: { ($0.position.y, $0.position.z, $0.position.x) < ($1.position.y, $1.position.z, $1.position.x) }) {
                try owner(object.data, identity: object.data["id"]?.text ?? "Block data", position: object.position.vector + 0.5)
            }
            for entity in column.entities {
                let versioned = entity.withVersion(column.entityVersion ?? entity.version)
                try owner(entity.data, identity: versioned.id, position: versioned.position, entity: versioned)
            }
        }
        for player in players {
            try check()
            try owner(player.player, identity: "minecraft:player", position: player.position, player: player)
        }
        result.matches.sort(by: nearer)
        result.matches = Array(result.matches.prefix(limit))
        return result
    }
}
