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
}

package enum InventorySearch {
    package static func visit(_ root: NBT, text: String, exactID: String? = nil, check: () throws -> Void = {}, record: (InventoryMatch) throws -> Void) throws
    {
        let words = ObjectSearch.words(text)
        guard text.count <= 256 else { throw WorldError.invalid("Search text must contain at most 256 characters") }
        var visited = 0
        func walk(_ node: NBT, path: [NBTPath.Component]) throws {
            visited += 1
            if visited & 255 == 0 { try check() }
            guard path.count <= 64, visited <= 1_000_000 else { throw WorldError.invalid("Inventory data exceeds the search limit; inspect typed NBT") }
            switch node {
            case .compound(let fields):
                let key = ItemStackSchema.storedCountKey(in: node)
                if let key, let id = fields["id"]?.text, id.contains(":"), let value = fields[key], (1...4).contains(value.tag), let amount = value.integer,
                    amount > 0,
                    exactID == nil || id == exactID, ObjectSearch.matches(id, words: words)
                {
                    try record(InventoryMatch(identity: id, count: amount, path: path, countKey: key, slot: fields["Slot"]?.integer))
                }
                for key in fields.keys.sorted() { try walk(fields[key]!, path: path + [.key(key)]) }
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
        exactID: String? = nil,
        check: () throws -> Void = { try Task.checkCancellation() }
    ) throws -> ObjectSearchResult {
        try check()
        var result = ObjectSearchResult(searchedColumns: columns.count)
        let limit = max(0, min(ObjectSearch.limit, limit))
        func distance(_ match: ObjectMatch) -> Double {
            guard let center else { return Double(match.id) }
            let delta = match.position - center
            return delta.x * delta.x + delta.y * delta.y + delta.z * delta.z
        }
        func nearer(_ a: ObjectMatch, _ b: ObjectMatch) -> Bool {
            let first = distance(a)
            let second = distance(b)
            return first == second ? a.id < b.id : first < second
        }
        func included(_ point: BlockPosition) -> Bool { (region?.contains(point) ?? true) && (cells?.contains(point) ?? true) }
        func owner(_ root: NBT, identity: String, position: SIMD3<Double>, entity: WorldEntity? = nil, player: PlayerData? = nil) throws {
            let point = BlockPosition(x: Int(floor(position.x)), y: Int(floor(position.y)), z: Int(floor(position.z)))
            guard included(point) else { return }
            try visit(root, text: text, exactID: exactID, check: check) { item in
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
            for root in try EntityTree.roots(column.entities) {
                guard let entity = try WorldEntity.read(.list(type: 10, [root]), dataVersion: column.entityDataVersion).first else { continue }
                let versioned = entity.withVersion(column.entityVersion ?? entity.version)
                try owner(root, identity: versioned.id, position: versioned.position, entity: versioned)
            }
        }
        for player in players {
            try check()
            guard let position = player.position else { throw WorldError.invalid("This player has no valid saved position") }
            try owner(player.player, identity: "minecraft:player", position: position, player: player)
        }
        result.matches.sort(by: nearer)
        result.matches = Array(result.matches.prefix(limit))
        return result
    }
}
