import Document
import Foundation
import Meshing
import Voxel
import WorldModel

package enum ObjectSearchScope: String, CaseIterable, Sendable {
    case nearby = "Nearby"
    case wholeWorld = "Whole world"
}

package enum ObjectSearchKind: String, CaseIterable, Sendable {
    case all = "All objects"
    case creatures = "Entities"
    case items = "Dropped items"
    case blocks = "Blocks"
    case blockData = "Block data"
    case inventory = "Inventory items"
    case players = "Players"
    package static let selectable = allCases.filter { $0 != .all }
}

package struct ObjectSearchTarget: Equatable, Sendable {
    package enum Kind: String, Sendable { case block, entity, item }
    package let id: String
    package let kind: Kind
    package init(id: String, kind: Kind) {
        self.id = id
        self.kind = kind
    }
    func matches(_ state: BlockState) -> Bool { kind == .block && state.name == id }
    func matches(_ entity: WorldEntity) -> Bool {
        switch kind {
        case .entity: entity.id == id
        case .item: entity.id == "minecraft:item" && entity.referenceIdentifier == id
        case .block: false
        }
    }
}

package struct ObjectMatch: Identifiable, Equatable, Sendable {
    package let id: Int
    package let isCreature: Bool
    package let identity: String
    package let block: BlockPosition?
    package let position: SIMD3<Double>?
    package var label: String? = nil
    package var entity: WorldEntity? = nil
    package var item: InventoryMatch? = nil
    package var playerID: String? = nil
    package var dimension: String? = nil

    package var name: String { label ?? ObjectNames.display(identity) }
    package init(
        id: Int, isCreature: Bool, identity: String, block: BlockPosition?, position: SIMD3<Double>?, label: String? = nil, entity: WorldEntity? = nil,
        item: InventoryMatch? = nil, playerID: String? = nil, dimension: String? = nil
    ) {
        self.id = id
        self.isCreature = isCreature
        self.identity = identity
        self.block = block
        self.position = position
        self.label = label
        self.entity = entity
        self.item = item
        self.playerID = playerID
        self.dimension = dimension
    }
}

package struct ObjectSearchResult: Sendable {
    package var matches: [ObjectMatch] = [] { didSet { sortedCenter = nil } }
    private var sortedCenter: SIMD3<Double>?
    private var sortedDimension: String?
    package var total = 0
    package var searchedColumns = 0
    package var unavailableColumns = 0
    package var unfinishedColumns = 0
    package var isComplete: Bool { total == matches.count }
    package init(matches: [ObjectMatch] = [], total: Int = 0, searchedColumns: Int = 0, unavailableColumns: Int = 0) {
        self.matches = matches
        self.total = total
        self.searchedColumns = searchedColumns
        self.unavailableColumns = unavailableColumns
    }

    package mutating func append(_ other: ObjectSearchResult, center: SIMD3<Double>?, dimension: String? = nil, limit: Int = ObjectSearch.limit) {
        let offset = total
        let limit = max(0, min(ObjectSearch.limit, limit))
        total += other.total
        searchedColumns += other.searchedColumns
        unavailableColumns += other.unavailableColumns
        unfinishedColumns += other.unfinishedColumns
        guard limit > 0 else {
            matches.removeAll()
            return
        }
        func shifted(_ row: ObjectMatch) -> ObjectMatch {
            ObjectMatch(
                id: offset + row.id, isCreature: row.isCreature, identity: row.identity, block: row.block, position: row.position,
                label: row.label, entity: row.entity, item: row.item, playerID: row.playerID, dimension: row.dimension)
        }
        guard let center else {
            if matches.count > limit { matches = Array(matches.prefix(limit)) }
            if matches.count < limit { matches += other.matches.prefix(limit - matches.count).map(shifted) }
            return
        }
        let nearer: (ObjectMatch, ObjectMatch) -> Bool = { ObjectSearch.nearer($0, $1, center: center, dimension: dimension) }
        if sortedCenter != center || sortedDimension != dimension { matches.sort(by: nearer) }
        if matches.count > limit { matches = Array(matches.prefix(limit)) }
        guard !other.matches.isEmpty else {
            sortedCenter = center
            sortedDimension = dimension
            return
        }
        if matches.count >= limit, let closest = other.matches.min(by: nearer), !nearer(shifted(closest), matches[limit - 1]) {
            sortedCenter = center
            sortedDimension = dimension
            return
        }
        let incoming = other.matches.map(shifted).sorted(by: nearer)
        var merged: [ObjectMatch] = []
        var first = 0
        var second = 0
        merged.reserveCapacity(min(limit, matches.count + incoming.count))
        while merged.count < limit && (first < matches.count || second < incoming.count) {
            if first < matches.count && (second == incoming.count || nearer(matches[first], incoming[second])) {
                merged.append(matches[first])
                first += 1
            } else {
                merged.append(incoming[second])
                second += 1
            }
        }
        matches = merged
        sortedCenter = center
        sortedDimension = dimension
    }
}

package enum ObjectSearch {
    package static let limit = 10_000

    package static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "_", with: " ").split(whereSeparator: \.isWhitespace).map(String.init)
    }

    package static func matches(_ identity: String, words: [String]) -> Bool {
        let text = identity.lowercased().replacingOccurrences(of: "_", with: " ")
        return words.allSatisfy { text.contains($0) }
    }

    package static func nearer(_ a: ObjectMatch, _ b: ObjectMatch, center: SIMD3<Double>, dimension: String? = nil) -> Bool {
        func local(_ match: ObjectMatch) -> Bool { match.position != nil && (dimension == nil || match.dimension == nil || match.dimension == dimension) }
        let firstLocal = local(a)
        let secondLocal = local(b)
        if firstLocal != secondLocal { return firstLocal }
        guard firstLocal, let ap = a.position, let bp = b.position else {
            let first = (a.dimension ?? "", a.name, a.id)
            let second = (b.dimension ?? "", b.name, b.id)
            return first < second
        }
        let first = ap - center
        let second = bp - center
        let da = first.x * first.x + first.y * first.y + first.z * first.z
        let db = second.x * second.x + second.y * second.y + second.z * second.z
        return da == db ? a.id < b.id : da < db
    }

    package static func search(
        _ columns: [ChunkColumn], text: String, kind: ObjectSearchKind, region: BlockSelection? = nil,
        cells: Set<BlockPosition>? = nil, limit: Int = limit, center: SIMD3<Double>? = nil,
        target: ObjectSearchTarget? = nil, shape: SelectionShape = .box, thickness: Int = 1,
        check: () throws -> Void = { try Task.checkCancellation() }
    ) throws -> ObjectSearchResult {
        try search(
            columns, text: text, kinds: kind == .all ? Set(ObjectSearchKind.selectable) : [kind], region: region, cells: cells, limit: limit, center: center,
            target: target, shape: shape, thickness: thickness, check: check)
    }

    package static func search(
        _ columns: [ChunkColumn], text: String, kinds: Set<ObjectSearchKind>, region: BlockSelection? = nil,
        cells: Set<BlockPosition>? = nil, limit: Int = limit, center: SIMD3<Double>? = nil,
        target: ObjectSearchTarget? = nil, shape: SelectionShape = .box, thickness: Int = 1,
        check: () throws -> Void = { try Task.checkCancellation() }
    ) throws -> ObjectSearchResult {
        try check()
        guard text.count <= 256 else { throw WorldError.invalid("Search text must contain at most 256 characters") }
        let kinds = kinds.contains(.all) ? Set(ObjectSearchKind.selectable) : kinds
        let limit = max(0, min(Self.limit, limit))
        let words = words(text)
        let ordered = columns.sorted { ($0.address.z, $0.address.x) < ($1.address.z, $1.address.x) }
        var result = ObjectSearchResult(searchedColumns: columns.count)
        func nearer(_ a: ObjectMatch, _ b: ObjectMatch) -> Bool {
            guard let center else { return a.id < b.id }
            return Self.nearer(a, b, center: center)
        }
        func included(_ p: BlockPosition) -> Bool { (region.map { shape.contains(p, in: $0, thickness: thickness) } ?? true) && (cells?.contains(p) ?? true) }
        func record(creature: Bool, identity: String, block: BlockPosition?, position: SIMD3<Double>?, label: String? = nil, entity: WorldEntity? = nil) {
            if limit > 0 && (center != nil || result.matches.count < limit) {
                result.matches.append(
                    ObjectMatch(id: result.total, isCreature: creature, identity: identity, block: block, position: position, label: label, entity: entity))
                if center != nil, result.matches.count >= max(2, limit * 2) {
                    result.matches.sort(by: nearer)
                    result.matches = Array(result.matches.prefix(limit))
                }
            }
            result.total += 1
        }
        if kinds.contains(.creatures) || kinds.contains(.items) {
            for column in ordered {
                try check()
                for entity in column.entities {
                    try check()
                    guard kinds.contains(entity.id == "minecraft:item" ? .items : .creatures),
                        target?.matches(entity) ?? true,
                        matches(
                            entity.id + " " + ObjectNames.label(entity) + " " + entity.referenceIdentifier + " "
                                + (EntityIdentity(entity.data)?.uuid.uuidString ?? ""), words: words)
                    else { continue }
                    let block = BlockPosition(x: Int(floor(entity.position.x)), y: Int(floor(entity.position.y)), z: Int(floor(entity.position.z)))
                    if included(block) {
                        record(creature: true, identity: entity.id, block: block, position: entity.position, label: ObjectNames.label(entity), entity: entity)
                    }
                }
            }
        }
        if kinds.contains(.blockData) {
            for column in ordered {
                try check()
                for (index, object) in column.blockEntities.sorted(by: {
                    ($0.position.y, $0.position.z, $0.position.x) < ($1.position.y, $1.position.z, $1.position.x)
                }).enumerated() {
                    if index & 255 == 0 { try check() }
                    let p = object.position
                    guard included(p), let page = column.sections[p.section] else { continue }
                    let state = page.palette[Int(page.indices[p.index])]
                    let identity = state.identifier
                    guard !state.isAir, !state.isOmitted, target?.matches(state) ?? true,
                        matches(identity + " " + (object.data["id"]?.text ?? "") + " " + ObjectNames.storedName(object.data), words: words)
                    else { continue }
                    if kinds.contains(.blocks), matches(identity, words: words) { continue }
                    let custom = ObjectNames.storedName(object.data)
                    record(
                        creature: false, identity: identity, block: p, position: p.vector + 0.5,
                        label: custom.isEmpty ? nil : custom + " (" + ObjectNames.display(identity) + ")")
                }
            }
        }
        if kinds.contains(.blocks) {
            for column in ordered {
                try check()
                for y in column.sections.keys.sorted() {
                    try check()
                    let page = column.sections[y]!
                    let identities = page.palette.map(\.identifier)
                    let accepted = page.palette.indices.map { i in
                        !page.palette[i].isAir && !page.palette[i].isOmitted && (target?.matches(page.palette[i]) ?? true)
                            && matches(identities[i], words: words)
                    }
                    guard accepted.contains(true) else { continue }
                    let x = column.address.x * 16
                    let z = column.address.z * 16
                    for index in page.indices.indices where accepted[Int(page.indices[index])] {
                        if index & 255 == 0 { try check() }
                        let p = BlockPosition(x: x + (index & 15), y: y * 16 + (index >> 8), z: z + ((index >> 4) & 15))
                        if included(p) { record(creature: false, identity: identities[Int(page.indices[index])], block: p, position: p.vector + 0.5) }
                    }
                }
            }
        }
        if center != nil {
            result.matches.sort(by: nearer)
            result.matches = Array(result.matches.prefix(limit))
        }
        if kinds.contains(.inventory), target == nil || target?.kind == .item {
            let inventory = try InventorySearch.search(
                columns, text: text, region: region, cells: cells, limit: limit, center: center, exactID: target?.id, shape: shape, thickness: thickness,
                check: check)
            result.append(inventory, center: center, limit: limit)
            result.searchedColumns = columns.count
            if result.matches.count > limit { result.matches = Array(result.matches.prefix(limit)) }
        }
        return result
    }
}
