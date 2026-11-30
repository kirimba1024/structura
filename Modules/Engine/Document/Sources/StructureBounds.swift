import Formats
import Foundation
import Voxel
import WorldModel

package struct StructureBoundsSnapshot: Equatable, Sendable {
    package let revision: UInt64
    package let bounds: BlockSelection
    package let occupied: BlockSelection?
    var hasExternalEntities = false

    package func keepingContents(_ proposed: BlockSelection) -> BlockSelection {
        occupied.map { proposed.union($0) } ?? proposed
    }

    package func removesContents(_ proposed: BlockSelection) -> Bool {
        occupied.map { !proposed.contains($0.lower) || !proposed.contains($0.upper) } ?? false
    }

    package func outside(_ kept: BlockSelection) -> [BlockSelection] {
        var low = SIMD3(bounds.lower.x, bounds.lower.y, bounds.lower.z)
        var high = SIMD3(bounds.upper.x, bounds.upper.y, bounds.upper.z)
        let a = SIMD3(kept.lower.x, kept.lower.y, kept.lower.z)
        let b = SIMD3(kept.upper.x, kept.upper.y, kept.upper.z)
        var result: [BlockSelection] = []
        func box(_ lo: SIMD3<Int>, _ hi: SIMD3<Int>) -> BlockSelection {
            BlockSelection(.init(x: lo.x, y: lo.y, z: lo.z), .init(x: hi.x, y: hi.y, z: hi.z))
        }
        for axis in 0..<3 {
            if a[axis] > low[axis] {
                var edge = high
                edge[axis] = min(high[axis], a[axis] - 1)
                result.append(box(low, edge))
                low[axis] = edge[axis] + 1
            }
            guard low[axis] <= high[axis] else { return result }
            if b[axis] < high[axis] {
                var edge = low
                edge[axis] = max(low[axis], b[axis] + 1)
                result.append(box(edge, high))
                high[axis] = edge[axis] - 1
            }
            guard low[axis] <= high[axis] else { return result }
        }
        return result
    }
}

extension WorldDocument {
    package func structureBoundsSnapshot() async throws -> StructureBoundsSnapshot {
        guard let bounds, let version = context?.structureVersion, context?.isWorld == false else {
            throw WorldError.invalid("Bounds belong to a standalone structure")
        }
        if let cached = structureBoundsCache, cached.revision == view.revision, cached.bounds == bounds { return cached }
        let snapshot = view
        let sourceEntities = context?.structureEntityColumns ?? []
        var occupied: BlockSelection?
        var hasExternalEntities = false
        for address in structureBoundsColumns(bounds, snapshot: snapshot, sourceEntities: sourceEntities) {
            try checkPreparation(nil, revision: snapshot.revision)
            let source = try await structureBoundsSource(address, version: version, requiresSource: sourceEntities.contains(address))
            let column = snapshot.column(source.column)
            let part = try await compute.runCancellable { check in
                try Self.occupiedBounds(column, in: bounds, check: check)
            }
            if let part = part.occupied { occupied = occupied.map { $0.union(part) } ?? part }
            hasExternalEntities = hasExternalEntities || part.hasExternalEntities
        }
        try checkPreparation(nil, revision: snapshot.revision)
        let result = StructureBoundsSnapshot(revision: snapshot.revision, bounds: bounds, occupied: occupied, hasExternalEntities: hasExternalEntities)
        structureBoundsCache = result
        return result
    }

    private func structureBoundsColumns(_ bounds: BlockSelection, snapshot: DocumentView, sourceEntities: Set<ColumnAddress>) -> [ColumnAddress] {
        var columns = sourceEntities
        columns.formUnion(snapshot.entities.keys)
        for (address, base) in snapshot.baselines where !base.entities.isEmpty { columns.insert(address) }
        return columns.isEmpty ? bounds.columns : columns.union(bounds.columns).sorted()
    }

    private func structureBoundsSource(_ address: ColumnAddress, version: Int, requiresSource: Bool) async throws -> DocumentSource {
        if let source = try await source(address) { return source }
        guard !requiresSource else { throw WorldError.invalid("The structure is not fully available") }
        return .vacant(address, version: version)
    }

    private static func occupiedBounds(_ column: ChunkColumn, in bounds: BlockSelection, check: @Sendable () throws -> Void) throws
        -> (occupied: BlockSelection?, hasExternalEntities: Bool)
    {
        if column.quarantined?.isEmpty == false { return (bounds, true) }
        var result: BlockSelection?
        var hasExternalEntities = false
        func include(_ point: BlockPosition) {
            guard bounds.contains(point) else { return }
            let cell = BlockSelection(point, point)
            result = result.map { $0.union(cell) } ?? cell
        }
        for page in column.sections.values where page.palette.contains(where: { !$0.isAir }) {
            try check()
            for index in 0..<4096 where !page.palette[Int(page.indices[index])].isAir {
                include(.init(x: column.address.x * 16 + (index & 15), y: page.y * 16 + (index >> 8), z: column.address.z * 16 + ((index >> 4) & 15)))
            }
        }
        for object in column.blockEntities { include(object.position) }
        for entity in column.entities {
            try check()
            let point = try EntityTree.block(entity.data)
            if bounds.contains(point) { include(point) } else { hasExternalEntities = true }
        }
        return (result, hasExternalEntities)
    }

    package func resizeStructure(to extent: BlockSelection, revision: UInt64, trimming: Bool, id: UUID) async throws -> DocumentChange {
        try extent.validateDocument()
        let limits = try await structureBoundsSnapshot()
        guard limits.revision == revision, let version = context?.structureVersion else { throw CancellationError() }
        guard trimming || !limits.removesContents(extent) else {
            throw WorldError.invalid("The boundary stops at contents. Enable Trim contents to remove the part outside")
        }
        guard extent != limits.bounds else { return DocumentChange(view: view, affected: [], changedBlocks: 0, label: "No change") }
        try begin(id)
        defer {
            finishOperation(id)
            committing = false
        }
        let snapshot = view
        var next = archive
        var pages: [PageChange] = []
        var entities: [EntityChange] = []
        var created: [ColumnAddress: ChunkColumn] = [:]
        var available: [ColumnAddress: DocumentSource] = [:]
        var changed = 0
        if trimming, !limits.outside(extent).isEmpty {
            let sourceEntities = context?.structureEntityColumns ?? []
            for address in structureBoundsColumns(limits.bounds, snapshot: snapshot, sourceEntities: sourceEntities) {
                try check(id)
                let source = try await structureBoundsSource(address, version: version, requiresSource: sourceEntities.contains(address))
                if let expected = archive.sources[address], expected != source.digest {
                    throw WorldError.invalid("The source structure changed; reopen it before resizing")
                }
                let column = snapshot.column(source.column)
                let clipped = try await compute.runCancellable { check in
                    try Self.crop(column, from: limits.bounds, to: extent, snapshot: snapshot, check: check)
                }
                pages += clipped.pages
                if let entity = clipped.entities { entities.append(entity) }
                changed += clipped.changed
                if !clipped.pages.isEmpty || clipped.entities != nil {
                    next.sources[address] = source.digest
                    available[address] = source
                }
            }
        }
        for address in extent.columns {
            try check(id)
            if try await source(address) == nil {
                let vacant = DocumentSource.vacant(address, version: version)
                created[address] = vacant.column
                next.sources[address] = vacant.digest
            }
        }
        try check(id)
        guard view.revision == revision else { throw CancellationError() }
        let label = limits.removesContents(extent) ? "Trim structure" : "Resize structure"
        var command = DocumentCommand(
            label: label, selection: limits.bounds.union(extent), changedBlocks: max(1, changed), pages: pages,
            entities: entities.isEmpty ? nil : entities, created: created, extent: .init(before: limits.bounds, after: extent), countsBlocks: false)
        let lighting = try await prepareLighting(command, snapshot: snapshot, available: available, operation: id)
        command = lighting.command
        next.sources.merge(lighting.sources.mapValues(\.digest)) { _, new in new }
        append(command, to: &next)
        var result = try await commit(next, command: command, id: id)
        result.commandID = command.identifier
        let grew = !limits.bounds.contains(extent.lower) || !limits.bounds.contains(extent.upper)
        structureBoundsCache =
            limits.removesContents(extent) || grew && limits.hasExternalEntities
            ? nil
            : StructureBoundsSnapshot(
                revision: result.revision, bounds: extent, occupied: limits.occupied, hasExternalEntities: limits.hasExternalEntities)
        return result
    }

    private static func crop(
        _ column: ChunkColumn, from original: BlockSelection, to kept: BlockSelection, snapshot: DocumentView, check: @Sendable () throws -> Void
    ) throws -> (pages: [PageChange], entities: EntityChange?, changed: Int) {
        var pages: [PageChange] = []
        var changed = 0
        let removedObjects = column.blockEntities.filter { original.contains($0.position) && !kept.contains($0.position) }
        let sectionIDs = Set(column.sections.keys).union(removedObjects.map { $0.position.section })
        if column.quarantined?.isEmpty == false {
            throw WorldError.invalid("Review the structure's unrecognized records in Issues before trimming contents")
        }
        for y in sectionIDs.sorted() {
            try check()
            guard sectionNeedsTrim(column.address, y: y, from: original, to: kept) else { continue }
            let page = column.sections[y] ?? SectionPage(y: y, palette: [.air], indices: [UInt16](repeating: 0, count: 4096))
            var palette = page.palette
            let air: UInt16
            if let index = palette.firstIndex(of: .air) {
                air = UInt16(index)
            } else {
                air = UInt16(palette.count)
                palette.append(.air)
            }
            var indices = (0..<4096).map { page.indices[$0] }
            var modified = false
            for index in 0..<4096 {
                let point = BlockPosition(
                    x: column.address.x * 16 + (index & 15), y: y * 16 + (index >> 8), z: column.address.z * 16 + ((index >> 4) & 15))
                if original.contains(point), !kept.contains(point), indices[index] != air {
                    indices[index] = air
                    modified = true
                    changed += 1
                }
            }
            let removed = removedObjects.filter { $0.position.section == y }.map(\.position)
            guard modified || !removed.isEmpty else { continue }
            let before = snapshot.pages[column.address]?[y]
            let replacement = SectionPage(y: y, palette: palette, indices: indices)
            var mask = replacement.differences(from: page)
            if let previous = before?.changedCells {
                if mask == nil { mask = previous } else { for i in previous.indices { mask![i] |= previous[i] } }
            }
            var after = PagePatch(
                page: replacement, removedObjects: Array(Set(before?.removedObjects ?? []).union(removed)).sorted { ($0.x, $0.y, $0.z) < ($1.x, $1.y, $1.z) },
                addedObjects: before?.addedObjects?.filter { kept.contains($0.position) }, changedCells: mask)
            after.sourceDependencies = before?.sourceDependencies
            pages.append(PageChange(address: .init(column: column.address, y: y), before: before, after: after))
        }
        let roots = try EntityTree.roots(column.entities)
        func stays(_ node: NBT) throws -> Bool {
            let point = try EntityTree.block(node)
            return try (!original.contains(point) || kept.contains(point)) && (node["Passengers"]?.items ?? []).allSatisfy(stays)
        }
        let retained = try roots.filter(stays)
        let entityChange: EntityChange?
        if retained.count != roots.count {
            let after = try WorldEntity.read(.list(type: 10, retained), containerColumn: column.address)
            changed += column.entities.count - after.count
            entityChange = EntityChange(column: column.address, before: snapshot.entities[column.address], after: after)
        } else {
            entityChange = nil
        }
        return (pages, entityChange, changed)
    }

    static func sectionNeedsTrim(_ address: ColumnAddress, y: Int, from original: BlockSelection, to kept: BlockSelection) -> Bool {
        let lower = BlockPosition(x: max(address.x * 16, original.lower.x), y: max(y * 16, original.lower.y), z: max(address.z * 16, original.lower.z))
        let upper = BlockPosition(
            x: min(address.x * 16 + 15, original.upper.x), y: min(y * 16 + 15, original.upper.y), z: min(address.z * 16 + 15, original.upper.z))
        return lower.x <= upper.x && lower.y <= upper.y && lower.z <= upper.z && (!kept.contains(lower) || !kept.contains(upper))
    }
}
