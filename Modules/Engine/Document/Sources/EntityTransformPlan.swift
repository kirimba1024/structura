import Formats
import Foundation
import Voxel
import WorldModel

package struct EntityTransformPlan: Sendable {
    package let before: WorldEntity
    package let after: WorldEntity
    package let label: String
    package var selection: BlockSelection {
        before.storageBounds(
            for: BlockSelection(
                BlockPosition(x: Int(floor(before.position.x)), y: Int(floor(before.position.y)), z: Int(floor(before.position.z))),
                BlockPosition(x: Int(floor(after.position.x)), y: Int(floor(after.position.y)), z: Int(floor(after.position.z)))))
    }

    package func edits() throws -> [RegionEdit] {
        let source = try EntityTree.block(before.data)
        let target = try EntityTree.block(after.data)
        let version = before.version ?? .unknown
        let removed = EntityPatch(before: [before.data], after: [], scoped: false, selected: true, version: version)
        let edits: [RegionEdit]
        if (before.containerColumn ?? source.column) == (before.containerColumn ?? target.column) {
            edits = [
                RegionEdit(
                    selection: selection,
                    patchingEntities: EntityPatch(before: [before.data], after: [after.data], scoped: false, selected: true, version: version),
                    in: before.containerColumn)
            ]
        } else {
            let added = EntityPatch(before: [], after: [after.data], scoped: true, version: version)
            edits = [
                RegionEdit(selection: BlockSelection(source, source), patchingEntities: removed),
                RegionEdit(selection: BlockSelection(target, target), patchingEntities: added),
            ]
        }
        return try edits.map { try $0.expandingStructure() }
    }
    package init(before: WorldEntity, after: WorldEntity, label: String) {
        self.before = before
        self.after = WorldEntity(
            id: after.id, position: after.position, yaw: after.yaw, data: after.data, containerColumn: before.containerColumn, vehicle: before.vehicle,
            version: before.version)
        self.label = label
    }
}
