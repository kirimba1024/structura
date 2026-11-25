import Document
import Formats
import Foundation
import Voxel
import WorldFiles
import WorldModel

package final class EntityRegionMoveFixture: Sendable {
    package let base: SaveWorldFixture
    package let source: ColumnAddress
    package let target: ColumnAddress
    package let parent: NBT
    package let moved: NBT
    package let identities: Set<EntityIdentity>

    package init(version: Int = 3955, reverse: Bool = false, anonymous: Bool = false) throws {
        base = try SaveWorldFixture(version: version)
        source = reverse ? SaveWorldFixture.second : SaveWorldFixture.first
        target = reverse ? SaveWorldFixture.first : SaveWorldFixture.second
        let root = anonymous ? Self.withoutIdentities(base.parent) : base.parent
        parent = try EntityTree.translated([root], by: SIMD3(reverse ? 512 : 0, 0, 0))[0]
        moved = try EntityTree.translated([parent], by: SIMD3(reverse ? -512 : 512, 0, 0))[0]
        identities = Set(try WorldEntity.read(.list(type: 10, [parent])).compactMap { EntityIdentity($0.data) })
        var fields = try SaveWorldFixture.fields(base.root(folder: "entities"))
        fields["Position"] = .ints([Int32(source.x), Int32(source.z)])
        fields["Entities"] = .list(type: 10, [parent])
        try FileManager.default.removeItem(at: base.world.appendingPathComponent("entities"))
        try AnvilWriter.write([source: NBTWriter.encode(.compound(fields))], to: base.world.appendingPathComponent("entities"))
    }

    package func edit(_ document: WorldDocument) async throws {
        try await base.edit(document, entities: false)
        guard let before = try await document.column(source)?.entities.first else { throw WorldError.invalid("Missing source entity") }
        let after = try WorldEntity.read(.list(type: 10, [moved]), dataVersion: before.dataVersion)[0]
        let plan = EntityTransformPlan(before: before, after: after, label: "Move parent and passenger")
        _ = try await document.edit(plan.edits(), label: plan.label, id: UUID())
    }

    package func savedIdentities() throws -> Set<EntityIdentity> {
        let reader = AnvilReader(world: base.world)
        return Set(try [source, target].flatMap { try reader.documentSource($0)?.column.entities ?? [] }.compactMap { EntityIdentity($0.data) })
    }

    package func remove() { base.remove() }

    private static func withoutIdentities(_ node: NBT) -> NBT {
        guard case .compound(var fields) = node else { return node }
        for key in ["UUID", "UUIDMost", "UUIDLeast"] { fields[key] = nil }
        if case .list(let type, let values) = fields["Passengers"] {
            fields["Passengers"] = .list(type: type, values.map(withoutIdentities))
        }
        return .compound(fields)
    }
}
