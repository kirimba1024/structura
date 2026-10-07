import Foundation

struct StampPlacement: Sendable {
    var clipboard: BlockClipboard
    var anchor: BlockPosition
    let predicate: BlockPredicate
    let includeAir: Bool

    func edit(at origin: BlockPosition,blocks: Bool,creatures: Bool) throws -> RegionEdit {
        let edit = RegionEdit(selection: clipboard.selection(at: origin),state: BlockState.air,
            clipboard: creatures ? clipboard : clipboard.withoutEntities,predicate: predicate,includeAir: includeAir,changesBlocks: blocks)
        _ = try EditLimits.validate([edit])
        return edit
    }
}
