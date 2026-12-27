import Formats
import Foundation
import Voxel
import WorldModel

package struct PreparedColumnEdit: Sendable {
    package let pages: [PageChange]
    package let entities: EntityChange?
    package let count: Int
    let clearedBlocks: Int
    package init(pages: [PageChange], entities: EntityChange?, count: Int, clearedBlocks: Int = 0) {
        self.pages = pages
        self.entities = entities
        self.count = count
        self.clearedBlocks = clearedBlocks
    }
}

package enum EditPreparation {
    package struct Inputs: Sendable {
        package let bounds: [BlockSelection?]
        package let objects: [[ColumnAddress: [Int: [BlockPosition: BlockEntity]]]]
        package let entities: [[ColumnAddress: [NBT]]]
        package let masks: [[ColumnAddress: [Int: Data]]?]

        package init(edits: [RegionEdit], placements: [[NBT]], check: @Sendable () throws -> Void = {}) throws {
            bounds = try zip(edits, placements).map { edit, roots in
                try roots.reduce(edit.affectedSelection) { bounds, node in
                    try check()
                    let point = try EntityTree.block(node)
                    let cell = BlockSelection(point, point)
                    try cell.validateRange()
                    return bounds?.union(cell) ?? cell
                }
            }
            objects = try edits.map { try BlockFill.pastedObjects($0, check: check) }
            masks = try edits.map { edit in
                try edit.changesBlocks ? edit.cells.map { try BlockFill.cellMask($0, in: edit.selection, check: check) } : nil
            }
            entities = try placements.map { roots in
                try Dictionary(
                    grouping: roots,
                    by: { node in
                        try check()
                        return try EntityTree.block(node).column
                    })
            }
        }
    }

    package static func column(
        _ source: ChunkColumn, view snapshot: DocumentView, edits: [RegionEdit], placements: [[NBT]], inputs: Inputs? = nil,
        blockRegistry: JavaBlockRegistry.Schema? = nil, requiresVerifiedBlockData: Bool = true, countClearedBlocks: Bool = false,
        check: @Sendable () throws -> Void = {}
    ) throws -> PreparedColumnEdit {
        try check()
        let inputs = try inputs ?? Inputs(edits: edits, placements: placements, check: check)
        let address = source.address
        var local = snapshot
        var touched = Set<PageAddress>()
        local.pages = [address: snapshot.pages[address] ?? [:]]
        for (i, edit) in edits.enumerated() {
            let selected = edit.clipboardWriteColumns?.contains(address) ?? (edit.affectedSelection?.columns.contains(address) == true)
            guard selected || inputs.entities[i][address] != nil else { continue }
            try check()
            let pastedVersion = edit.clipboard.flatMap { (inputs.entities[i][address] ?? []).isEmpty ? nil : $0.dataVersion }
            if let version = edit.entityReplacement?.dataVersion ?? pastedVersion, version != source.entityDataVersion {
                throw WorldError.invalid(
                    "Entity DataVersion \(version) does not match destination \(source.entityDataVersion.map(String.init) ?? "unknown"); version conversion is not supported"
                )
            }
            guard selected, edit.changesBlocks else { continue }
            let changes = try BlockFill.changes(
                in: local.column(source), edit: edit, objects: inputs.objects[i][address] ?? [:],
                mask: inputs.masks[i].map { $0[address] ?? [:] }, blockRegistry: blockRegistry, requiresVerifiedBlockData: requiresVerifiedBlockData,
                check: check)
            let pages = try changes.map { change in
                let key = PageAddress(column: address, y: change.page.y)
                let previous = local.pages[address]?[key.y]
                let retained = (previous?.addedObjects ?? []).filter { !change.changedCells.contains($0.position.index) }
                let additions = retained + change.addedObjects
                if !additions.isEmpty {
                    let records = local.quarantine[address]?.records ?? (snapshot.baselines[address] ?? source).quarantined ?? []
                    let protected = Set(records.filter { $0.folder == "region" && $0.path.last != "Entities" }.compactMap(\.blockPosition))
                    guard !additions.contains(where: { protected.contains($0.position) }) else {
                        throw WorldError.invalid("A quarantined block entity occupies this position. Review its record in Issues before adding block data")
                    }
                }
                var patch = PagePatch(
                    page: change.page,
                    removedObjects: Array(Set((previous?.removedObjects ?? []) + change.removedObjects)),
                    addedObjects: additions.isEmpty ? nil : additions)
                patch.sourceDependencies = previous?.sourceDependencies
                return PageChange(address: key, before: previous, after: patch)
            }
            for change in pages {
                try check()
                local.pages[address, default: [:]][change.address.y] = change.after
            }
            touched.formUnion(pages.map(\.address))
        }
        var pages: [PageChange] = []
        var count = 0
        var clearedBlocks = 0
        let originalColumn = snapshot.column(source)
        let baseline = snapshot.baselines[address] ?? source
        for key in touched.sorted(by: { $0.y < $1.y }) {
            try check()
            let before = snapshot.pages[address]?[key.y]
            var after = local.pages[address]![key.y]!
            guard before != after else { continue }
            after.changedCells = after.page.differences(from: baseline.sections[key.y])
            let original = originalColumn.sections[key.y]
            let differences = before == nil ? after.changedCells : after.page.differences(from: original)
            let changed = differences?.reduce(0) { $0 + $1.nonzeroBitCount } ?? 0
            let metadataChanged = (before?.addedObjects ?? []) != (after.addedObjects ?? []) || (before?.removedObjects ?? []) != after.removedObjects
            guard changed > 0 || metadataChanged else { continue }
            count += max(changed, metadataChanged ? 1 : 0)
            if countClearedBlocks, let differences, let original {
                clearedBlocks += clearedBlockCount(in: differences, changed: changed, before: original, after: after.page)
            }
            pages.append(PageChange(address: key, before: before, after: after))
        }
        let changesEntities =
            placements.contains { !$0.isEmpty }
            || edits.contains {
                $0.entityReplacement != nil || $0.entityPatch != nil || !$0.entityPatches.isEmpty || $0.removeEntities || $0.removeCreatures || $0.removeItems
            }
        guard changesEntities else { return PreparedColumnEdit(pages: pages, entities: nil, count: count, clearedBlocks: clearedBlocks) }
        let originalRoots = try EntityTree.roots(originalColumn.entities)
        var roots = originalRoots
        for (i, edit) in edits.enumerated() {
            let selected = edit.clipboardWriteColumns?.contains(address) ?? (edit.affectedSelection?.columns.contains(address) == true)
            if selected, let patch = edit.entityPatch ?? edit.entityPatches[address] {
                if let expected = patch.version {
                    let destination = source.entityDataVersion
                    guard let version = expected.value, version > 0, version == destination else {
                        let originVersion = expected.value.map(String.init) ?? "unknown"
                        let destinationVersion = destination.map(String.init) ?? "unknown"
                        throw WorldError.invalid(
                            "Entity DataVersion \(originVersion) does not match destination \(destinationVersion); version conversion is not supported")
                    }
                }
                guard try (patch.before + patch.after).allSatisfy({ try edit.selection.contains(EntityTree.block($0)) }) else {
                    throw WorldError.invalid("Recovered creatures extend beyond the preview bounds")
                }
                roots = try patch.applying(to: roots)
            }
            if selected, edit.entityReplacement != nil || edit.removeEntities || edit.removeCreatures || edit.removeItems {
                if edit.entityReplacement == nil, !edit.removeEntities {
                    func retained(_ node: NBT) throws -> NBT? {
                        try check()
                        let p = try EntityTree.block(node)
                        let selected = edit.affectedShape.contains(p, in: edit.selection, thickness: edit.thickness) && edit.cells?.contains(p) != false
                        let remove = selected && RegionEdit.matchesEraseCategory(node["id"]?.text, creatures: edit.removeCreatures, items: edit.removeItems)
                        let children = try (node["Passengers"]?.compounds("Passengers") ?? []).compactMap(retained)
                        if remove {
                            guard children.isEmpty else {
                                throw WorldError.invalid(
                                    "This vehicle has passengers outside Erase's targets. Include its passengers or select the exact object to delete its whole tree."
                                )
                            }
                            return nil
                        }
                        guard case .compound(var fields) = node else { throw WorldError.invalid("Invalid entity compound") }
                        if node["Passengers"] != nil { fields["Passengers"] = .list(type: 10, children) }
                        return .compound(fields)
                    }
                    roots = try roots.compactMap(retained)
                } else {
                    roots = try roots.filter { node in
                        let p = try EntityTree.block(node)
                        guard edit.affectedShape.contains(p, in: edit.selection, thickness: edit.thickness), edit.cells?.contains(p) != false else {
                            return true
                        }
                        let nodes = try EntityTree.renderNodes([node])
                        if nodes.contains(where: { $0["id"]?.text == "minecraft:player" }) { return true }
                        let matchesCategory = RegionEdit.matchesEraseCategory(node["id"]?.text, creatures: edit.removeCreatures, items: edit.removeItems)
                        return edit.entityReplacement == nil && !edit.removeEntities && !matchesCategory
                    }
                }
            }
            roots += inputs.entities[i][address] ?? []
        }
        let version = source.entityVersion ?? .known(source.dataVersion)
        let afterEntities = try WorldEntity.validateRoots(roots, dataVersion: source.entityDataVersion).map { $0.withVersion(version) }
        guard try roots.allSatisfy({ try EntityTree.block($0).column == address }) else {
            throw WorldError.invalid("Creature changes extend beyond their destination chunk")
        }
        var entityChange: EntityChange?
        if originalRoots != roots {
            count += max(1, abs(originalColumn.entities.count - afterEntities.count))
            entityChange = EntityChange(column: address, before: snapshot.entities[address], after: afterEntities)
        }
        return PreparedColumnEdit(pages: pages, entities: entityChange, count: count, clearedBlocks: clearedBlocks)
    }

    private static func clearedBlockCount(in differences: Data, changed: Int, before: SectionPage, after: SectionPage) -> Int {
        let beforeIndices = before.indices
        let afterIndices = after.indices
        if let old = beforeIndices.uniformValue, let new = afterIndices.uniformValue {
            let previous = before.palette[Int(old)]
            return after.palette[Int(new)].isAir && !previous.isAir && !previous.isOmitted ? changed : 0
        }
        let air = after.palette.map(\.isAir)
        guard air.contains(true) else { return 0 }
        let occupied = before.palette.map { !$0.isAir && !$0.isOmitted }
        guard occupied.contains(true) else { return 0 }
        var count = 0
        for (offset, mask) in differences.enumerated() where mask != 0 {
            var remaining = mask
            while remaining != 0 {
                let index = offset * 8 + remaining.trailingZeroBitCount
                remaining &= remaining - 1
                if air[Int(afterIndices[index])], occupied[Int(beforeIndices[index])] { count += 1 }
            }
        }
        return count
    }
}
