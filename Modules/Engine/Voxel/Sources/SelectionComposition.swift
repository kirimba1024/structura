import Formats
import Foundation
import WorldModel

package struct SelectionComposition: Sendable {
    package struct Material: Identifiable, Sendable {
        package let id: String
        package let count: Int
    }
    package let blocks: Int
    package let air: Int
    package let excluded: Int
    package let entities: Int
    package let blockData: Int
    package let materials: [Material]
    package let dataVersion: Int

    package init(_ value: BlockClipboard, check: @Sendable () throws -> Void = {}) throws {
        var counts: [String: Int] = [:]
        var air = 0
        var excluded = 0
        var blocks = 0
        for (index, id) in value.indices.enumerated() {
            if index & 4095 == 0 { try check() }
            if id == BlockClipboard.omitted {
                excluded += 1
                continue
            }
            guard value.palette.indices.contains(Int(id)) else { throw WorldError.invalid("Invalid selection palette") }
            let state = value.palette[Int(id)]
            if state.isAir {
                air += 1
            } else {
                blocks += 1
                counts[state.name, default: 0] += 1
            }
        }
        self.blocks = blocks
        self.air = air
        self.excluded = excluded
        entities = try WorldEntity.read(.list(type: 10, value.entities ?? [])).count
        blockData = value.objects.count
        dataVersion = value.dataVersion
        materials = counts.map { Material(id: $0.key, count: $0.value) }.sorted { $0.count == $1.count ? $0.id < $1.id : $0.count > $1.count }
    }
}
