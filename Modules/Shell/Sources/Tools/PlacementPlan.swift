import Voxel
import Meshing
import MapsCore
import Formats
import Document
import WorldModel
import Foundation

struct PlacementPlan: Sendable {
    var clipboard: BlockClipboard
    var origin: BlockPosition
    var source: SelectionRequest? = nil
    var predicate: BlockPredicate = .any
    var includeAir = true
    var repeatCount = 1
    var step = SIMD3<Int>.zero
    var blocks = true
    var creatures = true

    var selection: BlockSelection { clipboard.selection(at: origin) }
    var position: SIMD3<Double> {
        guard clipboard.isEntityOnly,let first = clipboard.entities?.first,let offset = try? EntityTree.position(first) else { return origin.vector }
        return origin.vector+offset
    }

    func movingEntity(to point: SIMD3<Double>) throws -> Self {
        var placed = self
        let origin = try BlockPosition.containing(point)
        placed.clipboard.entities = try EntityTree.translated(clipboard.entities ?? [],by: point-origin.vector-(position-self.origin.vector))
        placed.origin = origin
        return placed
    }

    var label: String { source != nil ? "Move" : repeatCount > 1 ? "Repeat" : "Paste" }
    var extent: BlockSelection {
        let offset = step &* SIMD3(repeating: max(0,repeatCount-1)),a = selection.lower,b = selection.upper
        return BlockSelection(BlockPosition(x: min(a.x,a.x+offset.x),y: min(a.y,a.y+offset.y),z: min(a.z,a.z+offset.z)),
            BlockPosition(x: max(b.x,b.x+offset.x),y: max(b.y,b.y+offset.y),z: max(b.z,b.z+offset.z)))
    }

    func edits() throws -> [RegionEdit] {
        guard (1...EditLimits.copies).contains(repeatCount) else {
            throw WorldError.invalid("One placement supports 1–\(EditLimits.copies) copies")
        }
        var result: [RegionEdit] = []
        if let source {
            let patch = creatures ? source.entity.map { EntityPatch(before: [$0.data],after: [],scoped: false,selected: true) } : nil
            result.append(RegionEdit(selection: source.selection,state: BlockState.air,cells: source.cells,
                removeEntities: creatures && source.entity == nil,changesBlocks: blocks,entityPatch: patch))
        }
        let placed = creatures ? clipboard : clipboard.withoutEntities
        for i in 0..<repeatCount {
            let offset = step &* SIMD3(repeating: i)
            let point = BlockPosition(x: origin.x+offset.x,y: origin.y+offset.y,z: origin.z+offset.z)
            result.append(RegionEdit(selection: clipboard.selection(at: point),state: BlockState.air,clipboard: placed,
                predicate: predicate,includeAir: includeAir,preserveEntityIDs: source != nil && i == 0,changesBlocks: blocks))
        }
        return result
    }
}
