import Formats
import Foundation
import Voxel
import WorldModel

package struct EntityTransformPlan: Sendable {
    package let before: WorldEntity
    package let after: WorldEntity
    package let label: String
    package var selection: BlockSelection {
        BlockSelection(
            BlockPosition(x: Int(floor(before.position.x)), y: Int(floor(before.position.y)), z: Int(floor(before.position.z))),
            BlockPosition(x: Int(floor(after.position.x)), y: Int(floor(after.position.y)), z: Int(floor(after.position.z))))
    }

    package func edits() throws -> [RegionEdit] {
        let source = try EntityTree.block(before.data)
        let target = try EntityTree.block(after.data)
        let removed = EntityPatch(before: [before.data], after: [], scoped: false, selected: true)
        let edits: [RegionEdit]
        if source.column == target.column {
            edits = [
                RegionEdit(
                    selection: selection, state: .air, changesBlocks: false,
                    entityPatch: EntityPatch(before: [before.data], after: [after.data], scoped: false, selected: true))
            ]
        } else {
            let added = EntityPatch(before: [], after: [after.data], scoped: true)
            edits = [
                RegionEdit(selection: BlockSelection(source, source), state: .air, changesBlocks: false, entityPatch: removed),
                RegionEdit(selection: BlockSelection(target, target), state: .air, changesBlocks: false, entityPatch: added),
            ]
        }
        return edits.map {
            var edit = $0
            edit.expandsStructure = true
            return edit
        }
    }
    package init(before: WorldEntity, after: WorldEntity, label: String) {
        self.before = before
        self.after = after
        self.label = label
    }
}
