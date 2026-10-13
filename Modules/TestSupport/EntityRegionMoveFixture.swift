import Document
import Formats
import Voxel
import WorldFiles
import WorldModel
import Foundation

package final class EntityRegionMoveFixture: Sendable {
    package let base: SaveWorldFixture
    package let source: ColumnAddress
    package let target: ColumnAddress
    package let parent: NBT
    package let moved: NBT
    package let identities: Set<EntityIdentity>

    package init(version: Int = 3955,reverse: Bool = false) throws {
        base = try SaveWorldFixture(version: version)
        source = reverse ? SaveWorldFixture.second : SaveWorldFixture.first
        target = reverse ? SaveWorldFixture.first : SaveWorldFixture.second
        parent = try EntityTree.translated([base.parent],by: SIMD3(reverse ? 512 : 0,0,0))[0]
        moved = try EntityTree.translated([parent],by: SIMD3(reverse ? -512 : 512,0,0))[0]
        identities = Set(try WorldEntity.read(.list(type: 10,[parent])).compactMap { EntityIdentity($0.data) })
        var fields = try SaveWorldFixture.fields(base.root(folder: "entities"))
        fields["Position"] = .ints([Int32(source.x),Int32(source.z)])
        fields["Entities"] = .list(type: 10,[parent])
        try FileManager.default.removeItem(at: base.world.appendingPathComponent("entities"))
        try AnvilWriter.write([source:NBTWriter.encode(.compound(fields))],to: base.world.appendingPathComponent("entities"))
    }

    package func edit(_ document: WorldDocument) async throws {
        try await base.edit(document,entities: false)
        let before = try WorldEntity.read(.list(type: 10,[parent]))[0]
        let after = try WorldEntity.read(.list(type: 10,[moved]))[0]
        let plan = EntityTransformPlan(before: before,after: after,label: "Move parent and passenger")
        _ = try await document.edit(plan.edits(),label: plan.label,id: UUID())
    }

    package func savedIdentities() throws -> Set<EntityIdentity> {
        let reader = AnvilReader(world: base.world)
        return Set(try [source,target].flatMap { try reader.documentSource($0)?.column.entities ?? [] }.compactMap { EntityIdentity($0.data) })
    }

    package func remove() { base.remove() }
}
