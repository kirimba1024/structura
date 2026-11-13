import Formats
import Foundation
import WorldModel

package enum StructureGenerator: String, CaseIterable, Sendable {
    case ground = "Generate ground"
    case dome = "Generate dome"
}

package struct GenerationProfile: Equatable, Sendable {
    package var depth = 18
    package var rim = 2
    package var bulge = 3
    package var soil = 3
    package var clearance = 3
    package var glassThickness = 1
    package var glassLayers = 1
    package var glassGap = 1

    package init() {}

    package var shellExtent: Int { glassThickness * glassLayers + (glassLayers - 1) * glassGap }
    package var margin: Int { clearance + shellExtent + rim + bulge + 5 }

    package func applicable(to generator: StructureGenerator) throws -> Self {
        var result = self
        let defaults = Self()
        if generator == .dome {
            result.bulge = defaults.bulge
            result.soil = defaults.soil
        }
        if glassLayers == 1 { result.glassGap = defaults.glassGap }
        try result.validate()
        return result
    }

    package func validate() throws {
        guard (4...96).contains(depth), (0...12).contains(rim), (0...12).contains(bulge), (1...8).contains(soil),
            (1...12).contains(clearance), (1...2).contains(glassThickness), (1...2).contains(glassLayers), (1...4).contains(glassGap)
        else { throw WorldError.invalid("Invalid ground or dome profile") }
    }
}

package enum GenerationEnvironment: Sendable {
    case air
    case sampled(BlockClipboard)
}

package struct GeneratedStructure: Sendable {
    package let patch: BlockClipboard
    package let offset: BlockPosition
    package let added: Int
    package let removed: Int
    package let waterRemoved: Int
    package let groundCells: Int
    package let glassCells: Int
    package let interiorCells: Int

    package var summary: String { "\(added.formatted()) added · \(removed.formatted()) removed · \(waterRemoved.formatted()) water cells cleared" }

    package func edit(at origin: BlockPosition) -> RegionEdit {
        var edit = RegionEdit(selection: patch.selection(at: origin + offset), pasting: patch, expandsStructure: true)
        edit.previewsRemovals = true
        return edit
    }

    package func overlay(on source: BlockClipboard, check: @Sendable () throws -> Void = {}) throws -> TrimmedClipboard {
        try source.validate()
        let extent = source.selection(at: .zero).union(patch.selection(at: offset))
        try extent.validateEdit()
        var palette = source.palette
        var lookup = Dictionary(uniqueKeysWithValues: palette.enumerated().map { ($0.element, UInt32($0.offset)) })
        let remap = patch.palette.map { state -> UInt32 in
            if let index = lookup[state] { return index }
            let index = UInt32(palette.count)
            palette.append(state)
            lookup[state] = index
            return index
        }
        let size = extent.dimensions
        var indices = [UInt32](repeating: BlockClipboard.omitted, count: extent.volume)
        for (value, origin, mapping) in [(source, BlockPosition.zero, Array(0..<UInt32(source.palette.count))), (patch, offset, remap)] {
            let start = origin - extent.lower
            for i in value.indices.indices {
                if i & 4095 == 0 { try check() }
                let state = value.indices[i]
                guard state != BlockClipboard.omitted else { continue }
                let p = StructureGeneration.position(i, size: value.size) + start
                indices[p.x + p.z * size.x + p.y * size.x * size.z] = mapping[Int(state)]
            }
        }
        let shift = BlockPosition.zero - extent.lower
        let objects = try source.objects.map { try $0.translated(by: shift, dataVersion: source.dataVersion) }
        let entities = try source.entities.map { try EntityTree.translated($0, by: shift.vector, dataVersion: source.dataVersion, scope: source.anchorScope) }
        let value = BlockClipboard(
            dataVersion: source.dataVersion, size: size, palette: palette, indices: indices, objects: objects, entities: entities,
            entityScope: source.anchorScope)
        return TrimmedClipboard(value: try value.compactingPalette(), offset: extent.lower)
    }
}
