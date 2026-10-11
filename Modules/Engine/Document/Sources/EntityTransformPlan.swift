import Voxel
import Meshing
import MapsCore
import Minecraft
import Formats
import WorldModel
import Foundation

package struct EntityTransformPlan: Sendable {
    package let before: WorldEntity
    package let after: WorldEntity
    package let label: String
    package var selection: BlockSelection {
        BlockSelection(BlockPosition(x: Int(floor(before.position.x)),y: Int(floor(before.position.y)),z: Int(floor(before.position.z))),
            BlockPosition(x: Int(floor(after.position.x)),y: Int(floor(after.position.y)),z: Int(floor(after.position.z))))
    }

    package func edits() throws -> [RegionEdit] {
        let source = try EntityTree.block(before.data),target = try EntityTree.block(after.data)
        let removed = EntityPatch(before: [before.data],after: [],scoped: false,selected: true)
        if source.column == target.column {
            return [RegionEdit(selection: selection,state: .air,changesBlocks: false,
                entityPatch: EntityPatch(before: [before.data],after: [after.data],scoped: false,selected: true))]
        }
        let nodes = try EntityTree.translated([after.data],by: -target.vector)
        let value = BlockClipboard(dataVersion: MinecraftTarget.dataVersion,size: SIMD3(repeating: 1),palette: [.air],indices: [BlockClipboard.omitted],objects: [],entities: nodes)
        return [RegionEdit(selection: BlockSelection(source,source),state: .air,changesBlocks: false,entityPatch: removed),
                RegionEdit(selection: BlockSelection(target,target),state: .air,clipboard: value,preserveEntityIDs: true,changesBlocks: false)]
    }
    package init(before: WorldEntity, after: WorldEntity, label: String) {
        self.before = before
        self.after = after
        self.label = label
    }
}
