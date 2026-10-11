import WorldModel
import Foundation

package enum StructureConversionLoss {
    package static func recordWarnings(_ root: NBT,blocks: StructureBlocks?) -> [String] {
        guard root["Regions"] == nil,root["Materials"] == nil,root["Version"] == nil,root["Schematic"] == nil else { return [] }
        let knownBlocks: Set<String> = ["pos","state","nbt"]
        var extras = Set<String>()
        if let blocks {
            for fields in blocks.extras.values { extras.formUnion(Set(fields.keys).subtracting(knownBlocks)) }
        } else {
            for block in root["blocks"]?.items ?? [] {
                if case .compound(let fields) = block { extras.formUnion(Set(fields.keys).subtracting(knownBlocks)) }
            }
        }
        var result: [String] = []
        if !extras.isEmpty { result.append("Block record fields are omitted: "+extras.sorted().joined(separator: ", ")) }
        if (root["entities"]?.items ?? []).contains(where: JavaEntityRecords.hasExtraFields) {
            result.append("Additional entity record fields are omitted")
        }
        return result
    }
}
