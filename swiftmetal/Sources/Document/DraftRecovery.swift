import Foundation

struct DraftRecovery: Sendable {
    let columns: [ColumnAddress]
    let newColumns: [ColumnAddress: Int]
    private let saved: DocumentArchive
    private let desired: DocumentView
    private let expected: DocumentView
    private var originals: [PageAddress: RecoveryPage] = [:]
    private var originalEntities: [ColumnAddress: [WorldEntity]] = [:]

    init(_ archive: DocumentArchive,world: String,bounds: BlockSelection?) throws {
        var saved = archive
        desired = try WorldDocument.rebuild(&saved,world: world,initialBounds: bounds)
        var previous = saved
        if saved.savedDigest == nil { previous.cursor = 0 }
        else if let cursor = saved.savedCursor { previous.cursor = cursor }
        else { throw WorldError.invalid("This draft no longer identifies its last saved revision. It was kept; no edits were recovered") }
        expected = try WorldDocument.rebuild(&previous,world: world,initialBounds: bounds)
        guard Set(expected.created.keys).isSubset(of: Set(desired.created.keys)) else {
            throw WorldError.invalid("This draft would remove previously saved chunks. It was kept; reopen its earlier state separately before removing world data")
        }
        if let before = expected.extent ?? expected.initialExtent,let after = desired.extent ?? desired.initialExtent {
            guard after.contains(before.lower),after.contains(before.upper) else {
                throw WorldError.invalid("This draft would shrink a previously saved structure. It was kept; shrinking cannot be reapplied over external edits")
            }
        }
        self.saved = saved
        let existingCreated = Set(expected.created.keys)
        newColumns = desired.created.filter { !existingCreated.contains($0.key) }.mapValues(\.dataVersion)
        columns = Set(desired.pages.keys).union(expected.pages.keys).union(desired.entities.keys).union(expected.entities.keys).union(newColumns.keys).sorted()
        guard columns.count <= 65 else { throw WorldError.invalid("This draft affects more than 65 chunks. It was kept; recovery cannot fit in one action") }
        for command in saved.commands {
            for change in command.pages where originals[change.address] == nil { originals[change.address] = change.original }
            for change in command.entities ?? [] where originalEntities[change.column] == nil { originalEntities[change.column] = change.original }
        }
    }

    func edit(over current: ChunkColumn) throws -> RegionEdit? {
        var conflicts = RecoveryConflicts()
        let entities = try entityStates()
        let patches = try EntityRecovery.patches(from: entities.base.filter { $0.key == current.address },
            to: entities.wanted.filter { $0.key == current.address },over: [current.address: current],choice: .requireAgreement,conflicts: &conflicts)
        return try edit(over: current,bounds: nil,entities: patches[current.address],choice: .requireAgreement,conflicts: &conflicts)
    }

    func plan(over current: [ColumnAddress: ChunkColumn],missing: Set<ColumnAddress>,bounds: BlockSelection?,choice: RecoveryChoice) throws -> RecoveryPlan {
        var conflicts = RecoveryConflicts()
        let states = try entityStates()
        let entities = try EntityRecovery.patches(from: states.base,to: states.wanted,over: current,choice: choice,conflicts: &conflicts)
        var extent: StructureExtentChange?
        if let wanted = desired.extent ?? desired.initialExtent,wanted != (expected.extent ?? expected.initialExtent),let bounds {
            let after = BlockSelection(BlockPosition(x: min(bounds.lower.x,wanted.lower.x),y: min(bounds.lower.y,wanted.lower.y),z: min(bounds.lower.z,wanted.lower.z)),
                BlockPosition(x: max(bounds.upper.x,wanted.upper.x),y: max(bounds.upper.y,wanted.upper.y),z: max(bounds.upper.z,wanted.upper.z)))
            if after != bounds { extent = StructureExtentChange(before: bounds,after: after) }
        }
        let targetBounds = extent?.after ?? bounds
        var edits: [RegionEdit] = [],volume = 0
        for address in columns {
            guard let column = current[address] else { throw WorldError.invalid("A recovery column is unavailable") }
            if let edit = try edit(over: column,bounds: targetBounds,entities: entities[address],choice: choice,conflicts: &conflicts) {
                volume += edit.selection.volume
                guard volume <= 4_194_304 else { throw WorldError.invalid("This recovery exceeds 4,194,304 blocks in one action. The draft was kept; nothing was recovered") }
                edits.append(edit)
            }
        }
        let created = newColumns.filter { missing.contains($0.key) }
        var growth: RecoveryGrowth?
        if !created.isEmpty || extent != nil {
            let boxes = saved.commands.prefix(saved.cursor).filter { command in
                !(Set(command.created?.keys ?? [:].keys).intersection(created.keys)).isEmpty
            }.map(\.selection)
            guard let selection = extent?.after ?? enclosing(boxes+edits.map(\.selection)) else { throw WorldError.invalid("The recovery has no bounds for its new chunks") }
            try selection.validateEdit()
            growth = RecoveryGrowth(selection: selection,created: created,extent: extent)
        }
        guard !edits.isEmpty || growth != nil else {
            throw WorldError.invalid(conflicts.total > 0 ? "All conflicting edits were kept as world values. The draft was kept; there is nothing else to recover" : "This draft has no unsaved edits to recover, or they already match the world")
        }
        return RecoveryPlan(edits: edits,growth: growth,conflicts: conflicts,choice: choice)
    }

    private func entityStates() throws -> (base: [ColumnAddress: [WorldEntity]],wanted: [ColumnAddress: [WorldEntity]]) {
        var base: [ColumnAddress: [WorldEntity]] = [:],wanted: [ColumnAddress: [WorldEntity]] = [:]
        for address in Set(desired.entities.keys).union(expected.entities.keys) {
            guard let original = saved.baselines?[address]?.entities ?? originalEntities[address] else {
                throw WorldError.invalid("This older draft has no original creatures for chunk \(address.x), \(address.z). It was kept; safe recovery is unavailable")
            }
            base[address] = expected.entities[address] ?? original
            wanted[address] = desired.entities[address] ?? original
        }
        return (base,wanted)
    }

    private func enclosing(_ boxes: [BlockSelection]) -> BlockSelection? {
        guard let first = boxes.first else { return nil }
        return boxes.dropFirst().reduce(first) { box,next in
            BlockSelection(BlockPosition(x: min(box.lower.x,next.lower.x),y: min(box.lower.y,next.lower.y),z: min(box.lower.z,next.lower.z)),
                           BlockPosition(x: max(box.upper.x,next.upper.x),y: max(box.upper.y,next.upper.y),z: max(box.upper.z,next.upper.z)))
        }
    }

    private func edit(over current: ChunkColumn,bounds: BlockSelection?,entities: EntityPatch?,choice: RecoveryChoice,conflicts: inout RecoveryConflicts) throws -> RegionEdit? {
        let address = current.address
        var target = DocumentView(),changed: [Int: [Int]] = [:]
        let levels = Set(desired.pages[address]?.keys ?? [:].keys).union(expected.pages[address]?.keys ?? [:].keys)
        for y in levels.sorted() {
            let key = PageAddress(column: address,y: y)
            guard let original = saved.baselines?[address].map({ RecoveryPage(column: $0,y: y) }) ?? originals[key] else {
                throw WorldError.invalid("This older draft has no original blocks and block data for chunk \(address.x), \(address.z), section \(y). It was kept; safe recovery is unavailable")
            }
            guard original.dataVersion == current.dataVersion else {
                throw WorldError.invalid("The world version differs from this draft at chunk \(address.x), \(address.z). Nothing was recovered; the draft was kept")
            }
            let base = original.applying(expected.pages[address]?[y]),wanted = original.applying(desired.pages[address]?[y])
            try base.validate(at: key); try wanted.validate(at: key)
            let indices = try Self.changedCells(from: base,to: wanted,over: RecoveryPage(column: current,y: y),at: key,choice: choice,conflicts: &conflicts)
            guard !indices.isEmpty else { continue }
            changed[y] = indices
            target.pages[address,default: [:]][y] = PagePatch(page: wanted.page,
                removedObjects: current.blockEntities.filter { $0.position.section == y }.map(\.position),addedObjects: wanted.objects)
        }
        guard !changed.isEmpty || entities != nil else { return nil }
        let result = target.column(current)
        var rows = Set(changed.keys)
        if let entities {
            for node in entities.before+entities.after { rows.insert(try EntityTree.block(node).section) }
        }
        guard let low = rows.min(),let high = rows.max() else { return nil }
        let lower = BlockPosition(x: max(address.x*16,bounds?.lower.x ?? address.x*16),y: max(low*16,bounds?.lower.y ?? low*16),z: max(address.z*16,bounds?.lower.z ?? address.z*16))
        let upper = BlockPosition(x: min(address.x*16+15,bounds?.upper.x ?? address.x*16+15),y: min(high*16+15,bounds?.upper.y ?? high*16+15),z: min(address.z*16+15,bounds?.upper.z ?? address.z*16+15))
        guard lower.x <= upper.x,lower.y <= upper.y,lower.z <= upper.z else { throw WorldError.invalid("The recovered chunk is outside the current structure bounds") }
        let box = BlockSelection(lower,upper)
        try box.validateEdit()
        let wanted = try BlockClipboard.capture(box,columns: [address: result]),before = try BlockClipboard.capture(box,columns: [address: current])
        let clipboard = try Self.sparse(wanted,changed: changed,box: box,address: address)
        let comparison = try Self.sparse(before,changed: changed,box: box,address: address)
        return RegionEdit(selection: box,state: BlockFill.air,clipboard: clipboard,includeAir: true,
                          preserveEntityIDs: true,recoveryExpected: comparison,entityPatch: entities)
    }

    private static func changedCells(from base: RecoveryPage,to wanted: RecoveryPage,over current: RecoveryPage,at address: PageAddress,choice: RecoveryChoice,conflicts: inout RecoveryConflicts) throws -> [Int] {
        let oldObjects = Dictionary(uniqueKeysWithValues: base.objects.map { ($0.position.index,$0.data) })
        let newObjects = Dictionary(uniqueKeysWithValues: wanted.objects.map { ($0.position.index,$0.data) })
        let worldObjects = Dictionary(uniqueKeysWithValues: current.objects.map { ($0.position.index,$0.data) })
        var changed: [Int] = []
        for i in 0..<4096 {
            let old = base.page.palette[Int(base.page.indices[i])],new = wanted.page.palette[Int(wanted.page.indices[i])]
            guard old != new || oldObjects[i] != newObjects[i] else { continue }
            let world = current.page.palette[Int(current.page.indices[i])]
            if world == new && worldObjects[i] == newObjects[i] { continue }
            if world != old || worldObjects[i] != oldObjects[i] {
                conflicts.blocks += 1
                if choice == .requireAgreement {
                    let p = BlockPosition(x: address.column.x*16+(i & 15),y: address.y*16+(i >> 8),z: address.column.z*16+(i >> 4 & 15))
                    throw WorldError.invalid("Recovery conflict at block \(p.x), \(p.y), \(p.z): the world and draft both changed this block or its data. Nothing was recovered; the draft is still in Recover")
                }
                if choice == .keepWorld { continue }
            }
            changed.append(i)
        }
        return changed
    }

    private static func sparse(_ clipboard: BlockClipboard,changed: [Int: [Int]],box: BlockSelection,address: ColumnAddress) throws -> BlockClipboard {
        var indices = [UInt32](repeating: BlockClipboard.omitted,count: clipboard.indices.count)
        for (y,cells) in changed { for i in cells {
            let p = BlockPosition(x: address.x*16+(i & 15),y: y*16+(i >> 8),z: address.z*16+(i >> 4 & 15))
            guard box.contains(p) else { throw WorldError.invalid("A recovered block is outside the current structure bounds") }
            let offset = p.x-box.lower.x+(p.z-box.lower.z)*clipboard.size.x+(p.y-box.lower.y)*clipboard.size.x*clipboard.size.z
            indices[offset] = clipboard.indices[offset]
        } }
        let objects = clipboard.objects.filter { object in
            let p = object.position
            return indices[p.x+p.z*clipboard.size.x+p.y*clipboard.size.x*clipboard.size.z] != BlockClipboard.omitted
        }
        return BlockClipboard(dataVersion: clipboard.dataVersion,size: clipboard.size,palette: clipboard.palette,
                              indices: indices,objects: objects)
    }
}
