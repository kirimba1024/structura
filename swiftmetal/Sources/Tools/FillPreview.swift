import Foundation

struct FillPreview: Sendable {
    var selection: BlockSelection
    var state: BlockState
    var matching: BlockState? = nil
    var shape: SelectionShape = .box
    var clipboard: BlockClipboard? = nil
    var placementOrigins: [BlockPosition]? = nil
    var moveSource: BlockSelection? = nil
    var cells: Set<BlockPosition>? = nil
    var sourceCells: Set<BlockPosition>? = nil
    var sourceEntity: WorldEntity? = nil
    var entityPatch: EntityPatch? = nil
    var predicate: BlockPredicate = .any
    var pattern: BlockPattern? = nil
    var includeAir = true
    var repeatCount = 1
    var step = SIMD3<Int>.zero
    var replaceEntities = false
    var createColumns = false
    var growStructure = false
    var recovered: RecoveryPlan? = nil
    var recoveredFile: URL? = nil
    var blocks = true
    var creatures = true
    var thickness = 1
    var isPlacement: Bool { clipboard != nil && actionLabel == nil && recovered == nil }
    var edits: [RegionEdit] {
        if createColumns || growStructure { return [] }
        if let recovered { return recovered.edits }
        if let entityPatch { return [RegionEdit(selection: selection,state: BlockFill.air,changesBlocks: false,entityPatch: entityPatch)] }
        var result: [RegionEdit] = []
        if let moveSource {
            let patch = creatures ? sourceEntity.map { EntityPatch(before: [$0.data],after: [],scoped: false,selected: true) } : nil
            result.append(RegionEdit(selection: moveSource,state: BlockFill.air,cells: sourceCells,
                removeEntities: creatures && sourceEntity == nil,changesBlocks: blocks,entityPatch: patch))
        }
        let placed = creatures ? clipboard : clipboard?.withoutEntities
        let origins = placementOrigins ?? (0..<repeatCount).map { i in
            let offset = step &* SIMD3(repeating: i),p = selection.lower
            return BlockPosition(x: p.x+offset.x,y: p.y+offset.y,z: p.z+offset.z)
        }
        for (i,origin) in origins.enumerated() {
            let target = clipboard?.selection(at: origin) ?? selection
            result.append(RegionEdit(selection: target,state: state,matching: matching,shape: shape,clipboard: placed,
                predicate: predicate,pattern: pattern,includeAir: includeAir,cells: cells,removeEntities: replaceEntities,preserveEntityIDs: replaceEntities || moveSource != nil && i == 0,
                changesBlocks: blocks,thickness: thickness))
        }
        return result
    }
    var extent: BlockSelection {
        if let origins = placementOrigins,let clipboard,!origins.isEmpty {
            return origins.reduce(selection) { bounds,origin in
                let next = clipboard.selection(at: origin)
                return BlockSelection(BlockPosition(x: min(bounds.lower.x,next.lower.x),y: min(bounds.lower.y,next.lower.y),z: min(bounds.lower.z,next.lower.z)),
                    BlockPosition(x: max(bounds.upper.x,next.upper.x),y: max(bounds.upper.y,next.upper.y),z: max(bounds.upper.z,next.upper.z)))
            }
        }
        let offset = step &* SIMD3(repeating: max(0,repeatCount-1)),a = selection.lower,b = selection.upper
        return BlockSelection(BlockPosition(x: min(a.x,a.x+offset.x),y: min(a.y,a.y+offset.y),z: min(a.z,a.z+offset.z)),
            BlockPosition(x: max(b.x,b.x+offset.x),y: max(b.y,b.y+offset.y),z: max(b.z,b.z+offset.z)))
    }
    var actionLabel: String? = nil
    var label: String { actionLabel ?? (placementOrigins != nil ? "Stamp copies" : moveSource != nil ? "Move" : repeatCount > 1 ? "Repeat" : clipboard != nil ? "Paste" : matching != nil ? "Replace" : state.isAir ? "Erase" : "Fill") }
}
