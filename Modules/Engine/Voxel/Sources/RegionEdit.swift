import Foundation
import WorldModel

package struct RegionEntityReplacement: Sendable {
    package let dataVersion: Int
    package let roots: [NBT]

    package init(dataVersion: Int, roots: [NBT]) {
        self.dataVersion = dataVersion
        self.roots = roots
    }
}

package struct RegionEdit: Sendable {
    package private(set) var selection: BlockSelection
    package let state: BlockState
    package private(set) var matching: BlockState? = nil
    package private(set) var materialReplacement: BlockState? = nil
    package private(set) var pairedPlacement: [BlockPosition: BlockPosition] = [:]
    package private(set) var shape: SelectionShape = .box
    package private(set) var clearInside = false
    package var affectedShape: SelectionShape { clearInside ? .box : shape }
    package let clipboard: BlockClipboard?
    package private(set) var predicate: BlockPredicate = .any
    package private(set) var pattern: BlockPattern? = nil
    package private(set) var includeAir = true
    package private(set) var cells: Set<BlockPosition>? = nil
    package private(set) var removeEntities = false
    package private(set) var removeCreatures = false
    package private(set) var removeItems = false
    package private(set) var preserveEntityIDs = false
    package var entityScope: ObjectAnchors.Scope { clipboard?.anchorScope ?? .structure }
    package private(set) var updatesConnections = false
    package let changesBlocks: Bool
    package private(set) var expandsStructure = false
    package var previewsRemovals = false
    package private(set) var thickness = 1
    package private(set) var sourceRequirement: DocumentSourceRequirement?
    package internal(set) var clipboardWriteColumns: Set<ColumnAddress>?
    package let entityPatch: EntityPatch?
    package let entityPatches: [ColumnAddress: EntityPatch]
    package let entityReplacement: RegionEntityReplacement?
    package var affectedSelection: BlockSelection? {
        clipboard != nil && !changesBlocks && !removeEntities && entityPatches.isEmpty ? nil : selection
    }

    package static func matchesEraseCategory(_ id: String?, creatures: Bool, items: Bool) -> Bool {
        id != "minecraft:player" && (id == "minecraft:item" ? items : creatures)
    }

    package init(
        selection: BlockSelection, state: BlockState, matching: BlockState? = nil, shape: SelectionShape = .box,
        predicate: BlockPredicate = .any, pattern: BlockPattern? = nil, includeAir: Bool = true, cells: Set<BlockPosition>? = nil, removeEntities: Bool = false,
        removeCreatures: Bool = false, removeItems: Bool = false, preserveEntityIDs: Bool = false, expandsStructure: Bool = false,
        thickness: Int = 1, updatesConnections: Bool = false, clearInside: Bool = false
    ) {
        self.selection = selection
        self.state = state
        self.matching = matching
        self.shape = shape
        self.clearInside = clearInside
        self.clipboard = nil
        self.predicate = predicate
        self.pattern = pattern
        self.includeAir = includeAir
        self.cells = cells
        self.removeEntities = removeEntities
        self.removeCreatures = removeCreatures
        self.removeItems = removeItems
        self.preserveEntityIDs = preserveEntityIDs
        self.changesBlocks = true
        self.expandsStructure = expandsStructure
        self.thickness = thickness
        self.updatesConnections = updatesConnections
        self.entityPatch = nil
        self.entityPatches = [:]
        self.entityReplacement = nil
    }

    package init(
        selection: BlockSelection, removingEntities: Bool, shape: SelectionShape = .box, cells: Set<BlockPosition>? = nil,
        removeCreatures: Bool = false, removeItems: Bool = false, thickness: Int = 1
    ) {
        self.selection = selection
        self.state = .air
        self.shape = shape
        self.cells = cells
        self.removeEntities = removingEntities
        self.removeCreatures = removeCreatures
        self.removeItems = removeItems
        self.thickness = thickness
        self.clipboard = nil
        self.changesBlocks = false
        self.entityPatch = nil
        self.entityPatches = [:]
        self.entityReplacement = nil
    }

    package init(
        selection: BlockSelection, pasting clipboard: BlockClipboard, shape: SelectionShape = .box,
        predicate: BlockPredicate = .any, includeAir: Bool = true, cells: Set<BlockPosition>? = nil,
        removeEntities: Bool = false, preserveEntityIDs: Bool = false, blocks: Bool = true, expandsStructure: Bool = false,
        thickness: Int = 1, patchingEntities patches: [ColumnAddress: EntityPatch] = [:]
    ) {
        self.selection = selection
        self.state = .air
        self.shape = shape
        self.clipboard = clipboard
        self.predicate = predicate
        self.includeAir = includeAir
        self.cells = cells
        self.removeEntities = removeEntities
        self.preserveEntityIDs = preserveEntityIDs
        self.changesBlocks = blocks && !clipboard.isEntityOnly
        self.expandsStructure = expandsStructure
        self.thickness = thickness
        self.entityPatch = nil
        self.entityPatches = patches
        self.entityReplacement = nil
    }

    package init(selection: BlockSelection, patchingEntities patch: EntityPatch, in column: ColumnAddress? = nil) {
        self.selection = selection
        self.state = .air
        self.clipboard = nil
        self.changesBlocks = false
        self.entityPatch = column == nil ? patch : nil
        self.entityPatches = column.map { [$0: patch] } ?? [:]
        self.entityReplacement = nil
    }

    package init(selection: BlockSelection, patchingEntities patches: [ColumnAddress: EntityPatch]) {
        self.selection = selection
        self.state = .air
        self.clipboard = nil
        self.changesBlocks = false
        self.entityPatch = nil
        self.entityPatches = patches
        self.entityReplacement = nil
    }

    package init(
        selection: BlockSelection, clearingBlocks: Bool, cells: Set<BlockPosition>? = nil,
        removingEntities: Bool
    ) {
        self.selection = selection
        self.state = .air
        self.clipboard = nil
        self.cells = cells
        self.changesBlocks = clearingBlocks
        self.removeEntities = removingEntities
        self.entityPatch = nil
        self.entityPatches = [:]
        self.entityReplacement = nil
    }

    package init(
        selection: BlockSelection, replacingEntities replacement: RegionEntityReplacement, shape: SelectionShape = .box,
        cells: Set<BlockPosition>? = nil, thickness: Int = 1
    ) {
        self.selection = selection
        self.shape = shape
        self.cells = cells
        self.thickness = thickness
        self.state = .air
        self.clipboard = nil
        self.changesBlocks = false
        self.entityPatch = nil
        self.entityPatches = [:]
        self.entityReplacement = replacement
    }

    package func requiringSource(_ requirement: DocumentSourceRequirement) -> Self {
        var result = self
        result.sourceRequirement = requirement
        return result
    }

    package func replacingMaterial(with target: BlockState) throws -> Self {
        var result = self
        result.materialReplacement = target
        try result.validateInput()
        return result
    }

    package func filtered(matching: BlockState?, predicate: BlockPredicate) throws -> Self {
        var result = self
        result.matching = matching
        result.predicate = predicate
        try result.validateInput()
        return result
    }

    package func filtered(predicate: BlockPredicate) throws -> Self {
        try filtered(matching: matching, predicate: predicate)
    }

    package func settingPattern(_ pattern: BlockPattern?) throws -> Self {
        var result = self
        result.pattern = pattern
        try result.validateInput()
        return result
    }

    package func placingPairs(_ pairs: [BlockPosition: BlockPosition], pattern: BlockPattern) throws -> Self {
        var result = self
        result.pairedPlacement = pairs
        result.pattern = pattern
        try result.validateInput()
        return result
    }

    package func updatingConnections(_ value: Bool) throws -> Self {
        var result = self
        result.updatesConnections = value
        try result.validateInput()
        return result
    }

    package func selecting(_ selection: BlockSelection, shape: SelectionShape, cells: Set<BlockPosition>?, thickness: Int) throws -> Self {
        var result = self
        result.selection = selection
        result.shape = shape
        result.cells = cells
        result.thickness = thickness
        try result.validateInput()
        return result
    }

    package func clearingInside(_ value: Bool) throws -> Self {
        var result = self
        result.clearInside = value
        try result.validateInput()
        return result
    }

    package func expandingStructure(_ value: Bool = true) throws -> Self {
        var result = self
        result.expandsStructure = value
        try result.validateInput()
        return result
    }

    func validateInput() throws {
        if clearInside {
            guard shape == .shell, clipboard == nil, changesBlocks, pairedPlacement.isEmpty, !updatesConnections else {
                throw WorldError.invalid("Clear inside requires a plain Shell fill")
            }
        }
        if entityReplacement != nil {
            guard case .any = predicate, matching == nil, pattern == nil,
                pairedPlacement.isEmpty, !updatesConnections, !removeEntities, !removeCreatures, !removeItems
            else { throw WorldError.invalid("Entity replacement cannot use block filters, placement or removals") }
        }
        if !changesBlocks, pattern != nil || !pairedPlacement.isEmpty || updatesConnections {
            throw WorldError.invalid("Entity-only edits cannot request block placement or automatic connections")
        }
        if !changesBlocks, clipboard == nil {
            guard matching == nil, case .any = predicate else {
                throw WorldError.invalid("Entity-only edits cannot use block-state filters")
            }
        }
        if updatesConnections, clipboard != nil || materialReplacement != nil {
            throw WorldError.invalid("Automatic block connections need one plain Paint or Erase stroke")
        }
        if !entityPatches.isEmpty {
            let lower = selection.lower.column
            let upper = selection.upper.column
            guard entityPatches.count <= EditLimits.selectionColumns,
                entityPatches.keys.allSatisfy({ lower.x <= $0.x && $0.x <= upper.x && lower.z <= $0.z && $0.z <= upper.z })
            else {
                throw WorldError.invalid("Entity patch columns must fit the selected area and its column limit")
            }
        }
        if clipboard != nil, pattern != nil {
            throw WorldError.invalid("Clipboard placement cannot use per-cell block states")
        }
        if !pairedPlacement.isEmpty {
            guard changesBlocks, materialReplacement == nil, clipboard == nil, shape == .box else {
                throw WorldError.invalid("Paired placement needs a plain Paint stroke")
            }
            guard let cells,
                pairedPlacement.allSatisfy({ anchor, other in
                    anchor != other && selection.contains(anchor) && selection.contains(other) && cells.contains(anchor) && cells.contains(other)
                })
            else { throw WorldError.invalid("Both halves must be included in the Paint preview") }
        }
        if let target = materialReplacement {
            guard target.name == state.name, clipboard == nil, pattern == nil, !clearInside, changesBlocks else {
                throw WorldError.invalid("Material replacement uses one target block without per-cell placement, clipboard or Clear inside")
            }
        }
        try affectedSelection?.validateEdit()
        if let clipboard, selection.dimensions != clipboard.size {
            throw WorldError.invalid("Clipboard dimensions do not match the destination")
        }
    }
}
