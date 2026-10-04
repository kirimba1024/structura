import Foundation

struct PreparedColumnEdit: Sendable {
    let pages: [PageChange]
    let entities: EntityChange?
    let count: Int
}

enum EditPreparation {
    static func column(_ source: ChunkColumn,view snapshot: DocumentView,edits: [RegionEdit],placements: [[NBT]]) throws -> PreparedColumnEdit {
        let address = source.address
        var local = snapshot,touched = Set<PageAddress>()
        for edit in edits where edit.selection.columns.contains(address) {
            if edit.recoveryExpected != nil { try RecoveryValidation.check(edit,in: local.column(source)) }
            let result = try BlockFill.changes(in: source,view: local,edit: edit)
            try local.apply(result.pages,forward: true)
            touched.formUnion(result.pages.map(\.address))
        }
        var pages: [PageChange] = [],count = 0
        let originalColumn = snapshot.column(source),baseline = snapshot.baselines[address] ?? source
        for key in touched.sorted(by: { $0.y < $1.y }) {
            let before = snapshot.pages[address]?[key.y]
            var after = local.pages[address]![key.y]!
            guard before != after else { continue }
            after.changedCells = after.page.differences(from: baseline.sections[key.y])
            let original = originalColumn.sections[key.y]
            let changed = (0..<4096).filter { index in
                let old = original.map { $0.palette[Int($0.indices[index])] } ?? BlockFill.air
                return old != after.page.palette[Int(after.page.indices[index])]
            }.count
            let metadataChanged = (before?.addedObjects ?? []) != (after.addedObjects ?? []) || (before?.removedObjects ?? []) != after.removedObjects
            guard changed > 0 || metadataChanged else { continue }
            count += max(changed,metadataChanged ? 1 : 0)
            pages.append(PageChange(address: key,before: before,after: after,
                original: before == nil ? RecoveryPage(column: baseline,y: key.y) : nil))
        }
        var roots = try EntityTree.roots(originalColumn.entities)
        for (i,edit) in edits.enumerated() where edit.selection.columns.contains(address) {
            if let patch = edit.entityPatch {
                guard try (patch.before+patch.after).allSatisfy({ try edit.selection.contains(EntityTree.block($0)) }) else {
                    throw WorldError.invalid("Recovered creatures extend beyond the preview bounds")
                }
                roots = try patch.applying(to: roots)
            }
            if edit.removeEntities {
                roots = try roots.filter { node in
                    let p = try EntityTree.block(node)
                    return !edit.selection.contains(p) || edit.cells?.contains(p) == false
                }
            }
            roots += try placements[i].filter { try EntityTree.block($0).column == address }
        }
        try EntityTree.validate(roots)
        guard try roots.allSatisfy({ try EntityTree.block($0).column == address }) else { throw WorldError.invalid("Creature changes extend beyond their destination chunk") }
        let afterEntities = try WorldEntity.read(.list(type: 10,roots))
        var entityChange: EntityChange?
        if originalColumn.entities != afterEntities {
            count += max(1,abs(originalColumn.entities.count-afterEntities.count))
            entityChange = EntityChange(column: address,before: snapshot.entities[address],after: afterEntities,
                original: snapshot.entities[address] == nil ? baseline.entities : nil)
        }
        return PreparedColumnEdit(pages: pages,entities: entityChange,count: count)
    }
}
