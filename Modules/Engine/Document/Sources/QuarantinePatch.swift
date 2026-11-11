import Formats
import Foundation
import WorldModel

package struct QuarantinePatch: Codable, Sendable {
    package let records: [QuarantinedRecord]
    package let retained: [QuarantinedRecord]
    package let blockEntities: [BlockEntity]

    static func removing(_ record: QuarantinedRecord, from base: ChunkColumn, previous: Self?) throws -> Self {
        let retained = (previous?.retained ?? base.quarantined ?? []).filter { $0 != record }
        let originals = base.blockEntities
        var nodes = originals.map(\.data)
        var indices: [String: Int] = [:]
        for item in retained where item.folder == "region" && item.path.last != "Entities" {
            try Task.checkCancellation()
            if let node = try? QuarantinedNBT.read(item) {
                indices[item.id] = nodes.count
                nodes.append(node)
            }
        }
        let classified = try BlockEntity.classified(nodes, address: base.address, check: Task.checkCancellation)
        var records: [QuarantinedRecord] = []
        var recovered: [BlockEntity] = []
        for item in retained {
            if let index = indices[item.id], let entity = classified.values[index] { recovered.append(entity) } else { records.append(item) }
        }
        return Self(records: records, retained: retained, blockEntities: originals + recovered)
    }
}

package struct QuarantineChange: Codable, Sendable {
    package let column: ColumnAddress
    package let before: QuarantinePatch?
    package let after: QuarantinePatch
}
