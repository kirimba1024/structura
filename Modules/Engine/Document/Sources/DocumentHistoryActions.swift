import Formats
import Foundation
import Voxel
import WorldModel

package struct DocumentHistoryInspection: Sendable {
    package let commandID: UUID
    package let revision: UInt64
    package let label: String
    package let bounds: BlockSelection
    package let before: BlockClipboard?
    package let after: BlockClipboard?
    package let detail: String
}

extension WorldDocument {
    package func inspectHistory(_ identifier: UUID) async throws -> DocumentHistoryInspection {
        let revision = view.revision
        let index = try historyIndex(identifier)
        let command = archive.commands[index]
        let columns = command.columns
        if columns.count > 64 || command.selection.columnCount > 64 || command.selection.volume > 131_072
            || command.created?.isEmpty == false || command.extent != nil || command.quarantine != nil
        {
            var bounds = command.selection
            for change in command.pages {
                let p = BlockPosition(x: change.address.column.x * 16, y: change.address.y * 16, z: change.address.column.z * 16)
                bounds = bounds.union(BlockSelection(p, p + SIMD3(repeating: 15)))
            }
            try requireHistory(identifier, revision: revision)
            return DocumentHistoryInspection(
                commandID: identifier, revision: revision, label: command.label, bounds: bounds, before: nil, after: nil,
                detail: command.quarantine != nil
                    ? "Bounds only · this action edits quarantined records"
                    : command.created?.isEmpty == false || command.extent != nil
                        ? "Bounds only · this action creates chunks or changes structure bounds"
                        : "Bounds only · detailed history preview supports 131,072 cells in 64 chunks")
        }
        let states = try await historyViews(at: index)
        var inputs = try await historyInputs(columns, revision: revision, identifier: identifier)
        let loaded = inputs
        let bounds = try await compute.runCancellable { check in
            var bounds = states.command.selection
            for change in states.command.pages {
                try check()
                guard let source = loaded[change.address.column] else { throw WorldError.invalid("History source is unavailable") }
                let base = states.before.baselines[source.address] ?? source
                for point in HistoryDelta.cells(change, base: base) { bounds = bounds.union(BlockSelection(point, point)) }
            }
            return bounds
        }
        try requireHistory(identifier, revision: revision)
        guard bounds.volume <= 131_072, bounds.columnCount <= 64, states.command.quarantine == nil else {
            return DocumentHistoryInspection(
                commandID: identifier, revision: revision, label: states.command.label, bounds: bounds, before: nil, after: nil,
                detail: states.command.quarantine == nil
                    ? "Bounds only · detailed history preview supports 131,072 cells" : "Bounds only · this action edits quarantined records")
        }
        inputs.merge(
            try await historyInputs(Set(bounds.columns).subtracting(inputs.keys), revision: revision, identifier: identifier, omittingUnavailableColumns: true)
        ) { _, new in new }
        let captured = inputs
        let result = try await compute.runCancellable { check in
            let before = try ClipboardCapture.read(
                bounds, columns: captured.mapValues { states.before.column($0) }, omittingUnavailableColumns: true, check: check)
            let after = try ClipboardCapture.read(
                bounds, columns: captured.mapValues { states.after.column($0) }, omittingUnavailableColumns: true, check: check)
            return DocumentHistoryInspection(
                commandID: identifier, revision: revision, label: states.command.label, bounds: bounds, before: before, after: after,
                detail: "Read-only operation preview · red marks removal · Esc closes")
        }
        try requireHistory(identifier, revision: revision)
        return result
    }

    package func undoOnly(_ identifier: UUID, revision: UInt64, id: UUID) async throws -> DocumentChange {
        try await changeOnly(identifier, direction: .undo, revision: revision, id: id)
    }

    package func changeOnly(_ identifier: UUID, direction: HistoryCompensation.Direction, revision: UInt64, id: UUID) async throws -> DocumentChange {
        try begin(id)
        defer {
            finishOperation(id)
            committing = false
        }
        guard view.revision == revision else { throw WorldError.invalid("History changed; choose the action again") }
        let index = try historyIndex(identifier)
        guard index < archive.cursor else { throw WorldError.invalid("Choose an action in the current history state") }
        let original = archive.commands[index]
        guard original.compensation == nil else { throw WorldError.invalid("Choose the original action for selective Undo or Redo") }
        let related = archive.commands[(index + 1)..<archive.cursor].lastIndex { $0.compensation?.actionID == identifier }
        let effectIndex = related ?? index
        let effect = archive.commands[effectIndex]
        guard direction == (effect.compensation?.direction.opposite ?? .undo) else {
            throw WorldError.invalid("The action’s selective state changed. Choose the action again")
        }
        if let restriction = effect.selectiveRestriction { throw WorldError.invalid(restriction.message(for: direction)) }
        let states = try await historyViews(at: effectIndex)
        guard !effect.columns.contains(where: { view.quarantine[$0] != nil || states.before.quarantine[$0] != nil }) else {
            throw WorldError.invalid("This action shares a chunk with quarantined-record changes. Use ordinary Undo or Restore to this state")
        }
        let inputs = try await historyInputs(effect.columns, revision: revision, identifier: identifier)
        for column in inputs.values { try checkWriteVersion(column) }
        let current = view
        let later = Array(archive.commands[(effectIndex + 1)..<archive.cursor])
        let label = direction.label(for: original.label)
        var command = try await compute.runCancellable { check in
            try HistoryDelta.inverse(
                effect, label: label, direction: direction, later: later, current: current, before: states.before, after: states.after, inputs: inputs,
                check: check)
        }
        command.compensation = HistoryCompensation(actionID: identifier, direction: direction)
        try check(id)
        try requireHistory(identifier, revision: revision)
        var sources: [ColumnAddress: DocumentSource] = [:]
        for address in Set(command.pages.map(\.address.column)).sorted() {
            try check(id)
            guard let value = try await source(address) else { throw WorldError.invalid("The history lighting source is unavailable") }
            sources[address] = value
        }
        let lit = try await prepareLighting(command, snapshot: current, available: sources, operation: id)
        command = lit.command
        var next = archive
        next.sources.merge(lit.sources.mapValues(\.digest)) { _, new in new }
        append(command, to: &next)
        var change = try await commit(next, command: command, id: id)
        change.commandID = command.identifier
        return change
    }

    private func historyIndex(_ identifier: UUID) throws -> Int {
        guard let index = archive.commands.firstIndex(where: { $0.identifier == identifier }) else {
            throw WorldError.invalid("This history action no longer exists")
        }
        return index
    }

    private func historyViews(at index: Int) async throws -> (command: DocumentCommand, before: DocumentView, after: DocumentView) {
        let commands = archive.commands
        let cursor = archive.cursor
        let current = view
        return try await compute.runCancellable { check in
            var before = current
            if index < cursor {
                for command in commands[index..<cursor].reversed() {
                    try check()
                    try before.apply(command, forward: false)
                }
            } else {
                for command in commands[cursor..<index] {
                    try check()
                    try before.apply(command, forward: true)
                }
            }
            var after = before
            try after.apply(commands[index], forward: true)
            return (commands[index], before, after)
        }
    }

    private func historyInputs(
        _ addresses: Set<ColumnAddress>, revision: UInt64, identifier: UUID, omittingUnavailableColumns: Bool = false
    ) async throws -> [ColumnAddress: ChunkColumn] {
        var result: [ColumnAddress: ChunkColumn] = [:]
        for address in addresses.sorted() {
            try requireHistory(identifier, revision: revision)
            let source = try await source(address, fullyGeneratedOnly: omittingUnavailableColumns)
            try requireHistory(identifier, revision: revision)
            guard let source else {
                guard omittingUnavailableColumns else { throw WorldError.invalid("History preview source is unavailable; no data were changed") }
                continue
            }
            if let expected = archive.sources[address], expected != source.digest {
                throw WorldError.invalid("The source world changed; reopen it before using this history action")
            }
            result[address] = source.column
        }
        return result
    }

    private func requireHistory(_ identifier: UUID, revision: UInt64) throws {
        try Task.checkCancellation()
        guard view.revision == revision, archive.commands.contains(where: { $0.identifier == identifier }), !saveBarrier else { throw CancellationError() }
    }
}

private enum HistoryDelta {
    static func cells(_ change: PageChange, base: ChunkColumn) -> Set<BlockPosition> {
        let y = change.address.y
        let column = change.address.column
        let old = change.before?.page ?? base.sections[y]
        let new = change.after.page
        let before = objects(change.before, base: base, y: y)
        let after = objects(change.after, base: base, y: y)
        var result = Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }
        for index in 0..<4096 {
            let x = index & 15
            let z = index >> 4 & 15
            let dy = index >> 8
            if (old?.state(x, dy, z) ?? .air) != new.state(x, dy, z) {
                result.insert(BlockPosition(x: column.x * 16 + x, y: y * 16 + dy, z: column.z * 16 + z))
            }
        }
        return result
    }

    private static func objects(_ patch: PagePatch?, base: ChunkColumn, y: Int) -> [BlockPosition: BlockEntity] {
        let removed = Set(patch?.removedObjects ?? [])
        return Dictionary(
            uniqueKeysWithValues: (base.blockEntities.filter { $0.position.section == y && !removed.contains($0.position) } + (patch?.addedObjects ?? [])).map {
                ($0.position, $0)
            })
    }

    static func inverse(
        _ command: DocumentCommand, label: String, direction: HistoryCompensation.Direction, later: [DocumentCommand], current: DocumentView,
        before: DocumentView, after: DocumentView,
        inputs: [ColumnAddress: ChunkColumn], check: @Sendable () throws -> Void
    ) throws -> DocumentCommand {
        let bases = inputs.mapValues { current.baselines[$0.address] ?? $0 }
        let touched = Dictionary(uniqueKeysWithValues: command.pages.map { ($0.address, cells($0, base: bases[$0.address.column]!)) })
        let dependencies = command.pages.reduce(into: Set<ColumnAddress>()) { $0.formUnion($1.after.sourceDependencies ?? []) }
        for action in later {
            try check()
            if let quarantine = action.quarantine, command.columns.contains(quarantine.column) { throw conflict(action.label, direction: direction) }
            if let extent = action.extent, touched.values.contains(where: { $0.contains { !extent.after.contains($0) } }) {
                throw conflict(action.label, direction: direction)
            }
            for page in action.pages {
                if !dependencies.isDisjoint(with: [page.address.column]) || !(page.after.sourceDependencies ?? []).isDisjoint(with: command.columns) {
                    throw conflict(action.label, direction: direction)
                }
                guard let points = touched[page.address], let base = bases[page.address.column] else { continue }
                if !points.isDisjoint(with: cells(page, base: base)) { throw conflict(action.label, direction: direction) }
            }
        }
        var pages: [PageChange] = []
        var entityChanges: [EntityChange] = []
        var count = 0
        for change in command.pages {
            try check()
            let address = change.address.column
            let y = change.address.y
            let points = touched[change.address]!
            let base = bases[address]!
            guard !points.isEmpty else { continue }
            let prior = before.column(inputs[address]!)
            let expected = after.column(inputs[address]!)
            let now = current.column(inputs[address]!)
            var palette: [BlockState] = []
            var lookup: [BlockState: UInt16] = [:]
            var indices = [UInt16](repeating: 0, count: 4096)
            for index in 0..<4096 {
                let x = index & 15
                let z = index >> 4 & 15
                let dy = index >> 8
                let point = BlockPosition(x: address.x * 16 + x, y: y * 16 + dy, z: address.z * 16 + z)
                let state = (points.contains(point) ? prior.sections[y] : now.sections[y])?.state(x, dy, z) ?? .air
                if points.contains(point), (now.sections[y]?.state(x, dy, z) ?? .air) != (expected.sections[y]?.state(x, dy, z) ?? .air) {
                    throw conflict("a later block edit", direction: direction)
                }
                if lookup[state] == nil {
                    lookup[state] = UInt16(palette.count)
                    palette.append(state)
                }
                indices[index] = lookup[state]!
            }
            let oldObjects = Dictionary(uniqueKeysWithValues: prior.blockEntities.map { ($0.position, $0) })
            let expectedObjects = Dictionary(uniqueKeysWithValues: expected.blockEntities.map { ($0.position, $0) })
            var desired = Dictionary(uniqueKeysWithValues: now.blockEntities.filter { $0.position.section == y }.map { ($0.position, $0) })
            for point in points {
                guard desired[point] == expectedObjects[point] else { throw conflict("a later NBT edit", direction: direction) }
                desired[point] = oldObjects[point]
            }
            let originals = Dictionary(uniqueKeysWithValues: base.blockEntities.filter { $0.position.section == y }.map { ($0.position, $0) })
            let removed = originals.keys.filter { originals[$0] != desired[$0] }.sorted { ($0.x, $0.y, $0.z) < ($1.x, $1.y, $1.z) }
            let added = desired.values.filter { originals[$0.position] != $0 }.sorted {
                ($0.position.x, $0.position.y, $0.position.z) < ($1.position.x, $1.position.y, $1.position.z)
            }
            let page = SectionPage(y: y, palette: palette, indices: indices)
            var patch = PagePatch(
                page: page, removedObjects: removed, addedObjects: added.isEmpty ? nil : added, changedCells: page.differences(from: base.sections[y]))
            patch.sourceDependencies = current.pages[address]?[y]?.sourceDependencies
            pages.append(PageChange(address: change.address, before: current.pages[address]?[y], after: patch))
            count += points.count
        }
        for change in command.entities ?? [] {
            try check()
            let address = change.column
            let base = bases[address]!
            let old = try EntityTree.roots(before.entities[address] ?? base.entities)
            let new = try EntityTree.roots(after.entities[address] ?? base.entities)
            let difference = try EntityTree.difference(from: old, to: new)
            let identities = try identities(difference.added + difference.removed)
            for action in later {
                try check()
                if let extent = action.extent, try difference.removed.contains(where: { !extent.after.contains(try EntityTree.block($0)) }) {
                    throw conflict(action.label, direction: direction)
                }
                for laterChange in action.entities ?? [] where laterChange.column == address {
                    let delta = try EntityTree.difference(from: EntityTree.roots(laterChange.before ?? base.entities), to: EntityTree.roots(laterChange.after))
                    if !identities.isDisjoint(with: try self.identities(delta.added + delta.removed)) { throw conflict(action.label, direction: direction) }
                }
            }
            let roots = try EntityTree.roots(current.entities[address] ?? base.entities)
            let restored = try EntityPatch(before: difference.added, after: difference.removed, scoped: true).applying(to: roots)
            let version = EntityVersion(base.entityDataVersion)
            let entities = try WorldEntity.read(.list(type: 10, restored), dataVersion: version.value).map { $0.withVersion(version) }
            entityChanges.append(EntityChange(column: address, before: current.entities[address], after: entities))
            count += max(difference.added.count, difference.removed.count)
        }
        guard count > 0 else { throw WorldError.invalid("This action has no reversible content changes") }
        return DocumentCommand(
            label: label, selection: command.selection, changedBlocks: count, pages: pages,
            entities: entityChanges.isEmpty ? nil : entityChanges)
    }

    private static func identities(_ nodes: [NBT]) throws -> Set<EntityIdentity> {
        let values = nodes.compactMap(EntityIdentity.init)
        guard values.count == nodes.count else { throw WorldError.invalid("An entity in this action has no stable identity; use Restore to this state") }
        return Set(values)
    }
    private static func conflict(_ label: String, direction: HistoryCompensation.Direction) -> WorldError {
        WorldError.invalid(
            "Cannot \(direction.rawValue.lowercased()) only this action. \(label) affects the same cells, NBT, entities, structure bounds or connection dependencies. Nothing was changed. Undo the dependent action first or use Restore to this state"
        )
    }
}
