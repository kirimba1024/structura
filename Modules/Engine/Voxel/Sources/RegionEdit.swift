import WorldModel
import Foundation

package struct RegionEdit: Sendable {
    package var selection: BlockSelection
    package let state: BlockState
    package var matching: BlockState? = nil
    package var materialReplacement: BlockState? = nil
    package var pairedPlacement: [BlockPosition: BlockPosition] = [:]
    package var shape: SelectionShape = .box
    package var clipboard: BlockClipboard? = nil
    package var predicate: BlockPredicate = .any
    package var pattern: BlockPattern? = nil
    package var includeAir = true
    package var cells: Set<BlockPosition>? = nil
    package var removeEntities = false
    package var removeCreatures = false
    package var removeItems = false
    package var preserveEntityIDs = false
    package var entityScope: ObjectAnchors.Scope { clipboard?.anchorScope ?? .structure }
    package var updatesConnections = false
    package var changesBlocks = true
    package var expandsStructure = false
    package var thickness = 1
    package var entityPatch: EntityPatch? = nil
    package var entityPatches: [ColumnAddress: EntityPatch] = [:]
    package init(selection: BlockSelection, state: BlockState, matching: BlockState? = nil, shape: SelectionShape = .box, clipboard: BlockClipboard? = nil, predicate: BlockPredicate = .any, pattern: BlockPattern? = nil, includeAir: Bool = true, cells: Set<BlockPosition>? = nil, removeEntities: Bool = false, removeCreatures: Bool = false, removeItems: Bool = false, preserveEntityIDs: Bool = false, changesBlocks: Bool = true, expandsStructure: Bool = false, thickness: Int = 1, entityPatch: EntityPatch? = nil, entityPatches: [ColumnAddress: EntityPatch] = [:]) {
        self.selection = selection
        self.state = state
        self.matching = matching
        self.shape = shape
        self.clipboard = clipboard
        self.predicate = predicate
        self.pattern = pattern
        self.includeAir = includeAir
        self.cells = cells
        self.removeEntities = removeEntities
        self.removeCreatures = removeCreatures
        self.removeItems = removeItems
        self.preserveEntityIDs = preserveEntityIDs
        self.changesBlocks = changesBlocks
        self.expandsStructure = expandsStructure
        self.thickness = thickness
        self.entityPatch = entityPatch
        self.entityPatches = entityPatches
    }
}
