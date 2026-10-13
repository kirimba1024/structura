import WorldModel
import Foundation

enum EntityRegionOrder {
    static func regions(before: [ColumnAddress:[WorldEntity]],after: [ColumnAddress:[WorldEntity]]) -> [ColumnAddress]? {
        func region(_ column: ColumnAddress) -> ColumnAddress { ColumnAddress(x: floorDiv(column.x,32),z: floorDiv(column.z,32)) }
        func locations(_ columns: [ColumnAddress:[WorldEntity]]) -> [EntityIdentity:Set<ColumnAddress>] {
            var result: [EntityIdentity:Set<ColumnAddress>] = [:]
            for (column,entities) in columns {
                for entity in entities {
                    if let identity = EntityIdentity(entity.data) { result[identity,default: []].insert(region(column)) }
                }
            }
            return result
        }
        let original = locations(before),desired = locations(after)
        let regions = Set(before.keys.map(region)).union(after.keys.map(region))
        var prerequisites = Dictionary(uniqueKeysWithValues: regions.map { ($0,Set<ColumnAddress>()) })
        for (identity,sources) in original {
            guard let destinations = desired[identity],sources.isDisjoint(with: destinations),let destination = destinations.sorted().first else { continue }
            for source in sources { prerequisites[source,default: []].insert(destination) }
        }
        var result: [ColumnAddress] = []
        while let next = prerequisites.keys.filter({ prerequisites[$0]?.isEmpty == true }).sorted().first {
            result.append(next); prerequisites[next] = nil
            for region in prerequisites.keys { prerequisites[region]?.remove(next) }
        }
        return result.count == regions.count ? result : nil
    }
}
