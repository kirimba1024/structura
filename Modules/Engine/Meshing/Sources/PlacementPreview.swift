import Assets
import Formats
import Foundation
import Voxel
import WorldModel

package struct PlacementPreview: Sendable {
    package let geometry: PreviewGeometry
    package let size: SIMD3<Int>

    package static func build(
        _ value: BlockClipboard, includeAir: Bool, creatures: Bool, source: BlockSelection? = nil,
        sourceCells: Set<BlockPosition>? = nil, sourceShape: SelectionShape = .box, sourceThickness: Int = 1,
        sourceEntities: [NBT] = [], materials: MaterialLibrary,
        origin: BlockPosition = .zero, context: [ColumnAddress: ChunkColumn]? = nil,
        check: @Sendable () throws -> Void = {}
    ) throws -> Self {
        let displayed = creatures ? value : value.withoutEntities
        var geometry = try PreviewGeometry.placement(displayed, at: origin, materials: materials, context: context, check: check)
        var blocks: [BlockPosition] = []
        for (index, palette) in value.indices.enumerated() {
            if index & 4095 == 0 { try check() }
            guard palette != BlockClipboard.omitted, includeAir || !value.palette[Int(palette)].isAir else { continue }
            blocks.append(
                BlockPosition(x: index % value.size.x, y: index / (value.size.x * value.size.z), z: index / value.size.x % value.size.z)
                    + SIMD3(origin.x, origin.y, origin.z))
        }
        geometry.replacedBlocks = blocks
        if let source {
            try source.validateEdit()
            guard (sourceCells?.count ?? source.volume) <= PreviewGeometry.faceLimit else {
                throw WorldError.invalid("Large placement source: bounds preview")
            }
            var cells: [BlockPosition] = []
            if let sourceCells {
                cells.reserveCapacity(sourceCells.count)
                for (index, point) in sourceCells.enumerated() {
                    if index & 4095 == 0 { try check() }
                    guard source.contains(point) else { throw WorldError.invalid("The source mask is outside the placement") }
                    if sourceShape.contains(point, in: source, thickness: sourceThickness) { cells.append(point) }
                }
            } else {
                var index = 0
                for y in source.lower.y...source.upper.y {
                    for z in source.lower.z...source.upper.z {
                        for x in source.lower.x...source.upper.x {
                            if index & 4095 == 0 { try check() }
                            index += 1
                            let point = BlockPosition(x: x, y: y, z: z)
                            if sourceShape.contains(point, in: source, thickness: sourceThickness) { cells.append(point) }
                        }
                    }
                }
            }
            geometry.sourceMask = PreviewGeometry.SourceMask(origin: source.lower, blocks: cells)
            if creatures {
                let roots = try EntityTree.translated(sourceEntities, by: source.lower.vector, dataVersion: value.dataVersion, scope: value.anchorScope)
                    .filter { node in
                        try check()
                        let point = try EntityTree.block(node)
                        return sourceShape.contains(point, in: source, thickness: sourceThickness) && sourceCells?.contains(point) != false
                    }
                let entities = try EntityTree.renderEntities(roots)
                geometry.replacedEntities = Set(try entities.map(EntityTree.renderKey))
            }
        }
        return Self(geometry: geometry, size: value.size)
    }
}
