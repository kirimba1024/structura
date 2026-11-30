import Formats
import Foundation
import Voxel
import WorldModel

package struct EntitySelection: Equatable, Sendable {
    package static let limit = 32
    package let entities: [WorldEntity]
    package let bounds: BlockSelection
    package var storageBounds: BlockSelection { entities.reduce(bounds) { $1.storageBounds(for: $0) } }

    package init(_ entities: [WorldEntity]) throws {
        guard !entities.isEmpty, entities.count <= Self.limit else {
            throw WorldError.invalid("Select between 1 and \(Self.limit) entities")
        }
        guard entities.allSatisfy({ $0.id != "minecraft:player" && EntityIdentity($0.data) != nil }) else {
            throw WorldError.invalid("Group selection needs distinct entity UUIDs. Saved players use their own profiles")
        }
        let identities = Set(entities.compactMap { EntityIdentity($0.data) })
        func checkPassengers(_ node: NBT) throws {
            for child in node["Passengers"]?.items ?? [] {
                guard EntityIdentity(child).map({ !identities.contains($0) }) ?? true else {
                    throw WorldError.invalid("Select either a vehicle or its passengers. Moving the vehicle already includes its passengers")
                }
                try checkPassengers(child)
            }
        }
        var bounds: BlockSelection?
        for entity in entities {
            try checkPassengers(entity.data)
            let point = try EntityTree.block(entity.data)
            try BlockSelection(point, point).validateRange()
            bounds = bounds.map { $0.union(BlockSelection(point, point)) } ?? BlockSelection(point, point)
        }
        guard EntityIdentity.indexed(entities.map(\.data)) != nil else { throw WorldError.invalid("Group selection needs distinct entity UUIDs") }
        self.entities = entities
        self.bounds = bounds!
    }

    package func moved(by delta: SIMD3<Int>) throws -> Self {
        let moved = try entities.map { original in
            let node = try EntityTree.translated([original.data], by: SIMD3<Double>(delta), dataVersion: original.dataVersion, scope: .entity)[0]
            guard
                let entity = try WorldEntity.read(
                    .list(type: 10, [node]), dataVersion: original.dataVersion, containerColumn: original.containerColumn, vehicle: original.vehicle
                ).first
            else {
                throw WorldError.invalid("Invalid moved entity")
            }
            return entity.withVersion(original.version)
        }
        return try Self(moved)
    }
}

package struct EntityGroupEdit: Sendable {
    package let before: EntitySelection
    package let after: EntitySelection?
    private let editsData: Bool
    package init(before: EntitySelection, after: EntitySelection?) {
        self.before = before
        self.after = after
        editsData = false
    }
    package init(before: EntitySelection, editingData after: EntitySelection) {
        self.before = before
        self.after = after
        editsData = true
    }
    package var isMove: Bool { after != nil && !editsData }
    package var label: String { editsData ? "Edit selected entity data" : "\(after == nil ? "Delete" : "Move") \(before.entities.count) entities" }
    package var selection: BlockSelection { after.map { before.storageBounds.union($0.storageBounds) } ?? before.storageBounds }

    package func edits() throws -> [RegionEdit] {
        if let after {
            guard before.entities.count == after.entities.count,
                zip(before.entities, after.entities).allSatisfy({ EntityIdentity($0.0.data) == EntityIdentity($0.1.data) })
            else { throw WorldError.invalid("The selected entity group changed; select it again") }
            return try zip(before.entities, after.entities).flatMap { try EntityTransformPlan(before: $0.0, after: $0.1, label: label).edits() }
        }
        return try before.entities.map { entity in
            let point = try EntityTree.block(entity.data)
            return RegionEdit(
                selection: entity.storageBounds(for: BlockSelection(point, point)),
                patchingEntities: EntityPatch(before: [entity.data], after: [], scoped: false, selected: true, version: entity.version),
                in: entity.containerColumn)
        }
    }
}

extension WorldDocument {
    package func captureEntities(_ expected: [WorldEntity]) async throws -> EntitySelection {
        let selection = try EntitySelection(expected)
        var current = selection.entities
        let revision = view.revision
        let grouped = try Dictionary(grouping: selection.entities, by: { try $0.containerColumn ?? EntityTree.block($0.data).column })
        for address in grouped.keys.sorted() {
            try Task.checkCancellation()
            guard let column = try await column(address), column.isFullyGenerated else {
                throw WorldError.invalid("A selected entity's chunk is unavailable; find the entities again")
            }
            for entity in grouped[address]! {
                let matches = column.entities.filter { EntityIdentity($0.data) == EntityIdentity(entity.data) }
                guard matches.count == 1, let value = matches.first,
                    value == entity || entity.version == nil && value.withVersion(nil) == entity,
                    let index = current.firstIndex(of: entity)
                else {
                    throw WorldError.invalid("A selected entity changed; find the entities again. Nothing was changed")
                }
                current[index] = value
            }
        }
        guard view.revision == revision else { throw WorldError.invalid("The document changed while selecting entities; select them again") }
        return try EntitySelection(current)
    }
}
