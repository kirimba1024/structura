import Foundation

enum ObjectSearchKind: String, CaseIterable, Sendable {
    case all = "All objects"
    case creatures = "Creatures"
    case blocks = "Blocks"
    case blockData = "Block data"
}

struct ObjectMatch: Identifiable, Hashable, Sendable {
    let id: Int
    let isCreature: Bool
    let identity: String
    let block: BlockPosition
    let position: SIMD3<Double>

    var name: String { ObjectSearch.displayName(identity) }
}

struct ObjectSearchResult: Sendable {
    var matches: [ObjectMatch] = []
    var total = 0
    var searchedColumns = 0
    var unavailableColumns = 0
    var isComplete: Bool { total == matches.count }
}

enum ObjectSearch {
    static let limit = 10_000

    static func displayName(_ identity: String) -> String {
        let base = identity.split(separator: "[",maxSplits: 1).first.map(String.init) ?? identity
        let path = base.split(separator: ":").last.map(String.init) ?? base
        return path.replacingOccurrences(of: "_",with: " ").capitalized
    }

    static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "_",with: " ").split(whereSeparator: \.isWhitespace).map(String.init)
    }

    static func matches(_ identity: String,words: [String]) -> Bool {
        let text = identity.lowercased().replacingOccurrences(of: "_",with: " ")
        return words.allSatisfy { text.contains($0) }
    }

    static func search(_ columns: [ChunkColumn],text: String,kind: ObjectSearchKind,region: BlockSelection? = nil,
                       cells: Set<BlockPosition>? = nil,limit: Int = limit) throws -> ObjectSearchResult {
        guard text.count <= 256 else { throw WorldError.invalid("Search text must contain at most 256 characters") }
        let words = words(text), ordered = columns.sorted { ($0.address.z,$0.address.x) < ($1.address.z,$1.address.x) }
        var result = ObjectSearchResult(searchedColumns: columns.count)
        func included(_ p: BlockPosition) -> Bool { (region?.contains(p) ?? true) && (cells?.contains(p) ?? true) }
        func record(creature: Bool,identity: String,block: BlockPosition,position: SIMD3<Double>) {
            if result.matches.count < limit {
                result.matches.append(ObjectMatch(id: result.total,isCreature: creature,identity: identity,block: block,position: position))
            }
            result.total += 1
        }
        if kind == .all || kind == .creatures {
            for column in ordered {
                try Task.checkCancellation()
                for entity in column.entities where matches(entity.id,words: words) {
                    let block = BlockPosition(x: Int(floor(entity.position.x)),y: Int(floor(entity.position.y)),z: Int(floor(entity.position.z)))
                    if included(block) { record(creature: true,identity: entity.id,block: block,position: entity.position) }
                }
            }
        }
        if kind == .blockData {
            for column in ordered {
                try Task.checkCancellation()
                for object in column.blockEntities.sorted(by: { ($0.position.y,$0.position.z,$0.position.x) < ($1.position.y,$1.position.z,$1.position.x) }) {
                    let p = object.position
                    guard included(p),let page = column.sections[p.section] else { continue }
                    let state = page.palette[Int(page.indices[p.index])]
                    let identity = state.identifier
                    guard !state.isAir,!state.isOmitted,matches(identity+" "+(object.data["id"]?.text ?? ""),words: words) else { continue }
                    record(creature: false,identity: identity,block: p,position: p.vector+0.5)
                }
            }
        }
        if kind == .all || kind == .blocks {
            for column in ordered {
                try Task.checkCancellation()
                for y in column.sections.keys.sorted() {
                    let page = column.sections[y]!
                    let identities = page.palette.map(\.identifier)
                    let accepted = page.palette.indices.map { i in
                        !page.palette[i].isAir && !page.palette[i].isOmitted && matches(identities[i],words: words)
                    }
                    guard accepted.contains(true) else { continue }
                    let x = column.address.x*16, z = column.address.z*16
                    for index in page.indices.indices where accepted[Int(page.indices[index])] {
                        let p = BlockPosition(x: x+(index & 15),y: y*16+(index >> 8),z: z+((index >> 4) & 15))
                        if included(p) { record(creature: false,identity: identities[Int(page.indices[index])],block: p,position: p.vector+0.5) }
                    }
                }
            }
        }
        return result
    }
}
