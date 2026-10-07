import Foundation

struct RegionEdit: Sendable {
    let selection: BlockSelection
    let state: BlockState
    var matching: BlockState? = nil
    var shape: SelectionShape = .box
    var clipboard: BlockClipboard? = nil
    var predicate: BlockPredicate = .any
    var pattern: BlockPattern? = nil
    var includeAir = true
    var cells: Set<BlockPosition>? = nil
    var removeEntities = false
    var removeCreatures = false
    var removeItems = false
    var preserveEntityIDs = false
    var changesBlocks = true
    var thickness = 1
    var recoveryExpected: BlockClipboard? = nil
    var entityPatch: EntityPatch? = nil
    var entityPatches: [ColumnAddress: EntityPatch] = [:]
}
