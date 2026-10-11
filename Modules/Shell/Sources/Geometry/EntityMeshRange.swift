import Foundation

struct EntityMeshRange: Codable, Equatable, Sendable {
    let key: Data
    let quads: Range<Int>

    static func visible(_ entities: [Self],count: Int,excluding keys: Set<Data>) -> [Range<Int>]? {
        guard !keys.isEmpty else { return nil }
        var result: [Range<Int>] = [],start = 0
        for entity in entities where keys.contains(entity.key) {
            if start < entity.quads.lowerBound { result.append(start..<entity.quads.lowerBound) }
            start = entity.quads.upperBound
        }
        guard start > 0 else { return nil }
        if start < count { result.append(start..<count) }
        return result
    }
}
