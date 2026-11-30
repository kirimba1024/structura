import Concurrency
import Formats
import Foundation
import Voxel
import WorldModel

package actor WorldDocument {
    package typealias Reader = @Sendable (ColumnAddress) async throws -> DocumentSource?
    package var initialBounds: BlockSelection?
    package var bounds: BlockSelection? { view.extent ?? initialBounds }
    package let read: Reader
    let preparationIdentity = UUID()
    package let compute = WorkPool(name: "Edit preparation", count: 1, priority: .interactive)
    package let files = WorkPool(name: "Document saving", count: 1, priority: .interactive)
    package var archive: DocumentState { didSet { cachedHistory = nil } }
    package var savedFiles: [SavedFileChange] = []
    package var view = DocumentView() { didSet { cachedContent = nil } }
    var cachedHistory: DocumentHistory?
    var structureBoundsCache: StructureBoundsSnapshot?
    private var cachedContent: (digest: Data, pages: Int)?
    private static let emptyDigest = DocumentView().stateDigest
    package var operation: UUID?
    package var committing = false
    package var cancelled = false
    package var worldHeight: WorldHeight?

    package var context: (any DocumentContext)?
    package var persistence: (any DocumentBacking)?
    package let sourcesChanged: @Sendable (any DocumentBacking, Set<ColumnAddress>) async -> Void
    package var saving = false
    package var saveBarrier = false
    package var savingCursor: Int?
    package var idleWaiters: [CheckedContinuation<Void, Never>] = []
    var saveBarrierWaiters: [CheckedContinuation<Void, Never>] = []

    package init(
        world: URL, bounds: BlockSelection? = nil, context: (any DocumentContext)? = nil, persistence: (any DocumentBacking)? = nil,
        sourcesChanged: @escaping @Sendable (any DocumentBacking, Set<ColumnAddress>) async -> Void = { _, _ in }, read: @escaping Reader
    ) {
        self.persistence = persistence
        self.sourcesChanged = sourcesChanged
        self.context = context ?? persistence
        self.read = read
        self.initialBounds = bounds
        archive = DocumentState(world: world.standardizedFileURL.path, initialBounds: bounds)
        view.initialExtent = bounds
    }

    package func snapshot() -> DocumentView { view }
    package func referenceScope() async throws -> ObjectAnchors.Scope {
        let context = context
        return try await files.run { try context?.referenceScope() ?? .structure }
    }
    package var revision: UInt64 { view.revision }
    package func status() -> DocumentStatus {
        if cachedContent == nil { cachedContent = (view.stateDigest, view.pageCount) }
        let content = cachedContent!
        return DocumentStatus(
            revision: view.revision, canUndo: archive.cursor > 0, canRedo: archive.cursor < archive.commands.count,
            editedPages: content.pages, busy: operation != nil, isDirty: archive.incompleteSave || content.digest != (archive.savedDigest ?? Self.emptyDigest),
            saving: saving)
    }

    package func column(_ address: ColumnAddress, view snapshot: DocumentView? = nil) async throws -> ChunkColumn? {
        guard let source = try await source(address) else { return nil }
        return (snapshot ?? view).column(source.column)
    }

    package func cancel(_ id: UUID) -> Bool {
        guard operation == id, !committing else { return false }
        cancelled = true
        return true
    }

    package func waitForOperation() async {
        if operation != nil { await withCheckedContinuation { idleWaiters.append($0) } }
    }

    package func copy(
        _ selection: BlockSelection, id: UUID, includingEntities: Bool = true, omittingUnavailableColumns: Bool = false,
        check: @escaping @Sendable () throws -> Void = {}
    ) async throws -> BlockClipboard {
        try begin(id)
        defer { finishOperation(id) }
        return try await capture(
            selection, operation: id, includingEntities: includingEntities, omittingUnavailableColumns: omittingUnavailableColumns, check: check
        ).value
    }

    package func readSelection(_ selection: BlockSelection) async throws -> BlockClipboard {
        return try await capture(selection, operation: nil).value
    }

    package func exposedBlocks(in selection: BlockSelection, id: UUID) async throws -> (cells: Set<BlockPosition>, limited: Bool) {
        try selection.validateEdit()
        try begin(id)
        defer { finishOperation(id) }
        var innerFaces: [BlockSelection] = []
        var outerFaces: [BlockSelection] = []
        var addresses = Set(selection.columns)
        for axis in BlockAxis.allCases {
            for value in [selection.lower[axis] - 1, selection.upper[axis] + 1] {
                let face = BlockSelection(selection.lower.replacing(axis, with: value), selection.upper.replacing(axis, with: value))
                guard (try? face.validateRange()) != nil else { continue }
                if addresses.contains(face.lower.column), addresses.contains(face.upper.column) {
                    innerFaces.append(face)
                } else {
                    outerFaces.append(face)
                }
            }
        }
        var regions = [selection]
        var cellsLeft = EditLimits.cells - selection.volume
        for face in innerFaces + outerFaces where face.volume <= cellsLeft {
            let covered = addresses.union(face.columns)
            guard covered.count <= EditLimits.selectionColumns else { continue }
            addresses = covered
            cellsLeft -= face.volume
            regions.append(face)
        }
        let limited = regions.count - 1 < innerFaces.count + outerFaces.count
        let requested = regions
        let extent = requested.reduce(selection) { $0.union($1) }
        let snapshot = view
        let dependencies = requested.map { snapshot.dependencies(in: $0, entities: false) }
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in addresses.sorted() {
            try check(id)
            guard let source = try await source(address) else { throw WorldError.invalid("The copied region is not fully available") }
            columns[address] = snapshot.column(source.column)
        }
        let captured = columns
        let result = try await compute.runCancellable { check in
            for bounds in requested {
                try ClipboardCapture.validateQuarantine(in: bounds, columns: captured, includingEntities: false, check: check)
            }
            _ = try ClipboardCapture.blockDataVersion(in: captured)
            return try ExposedBlocks.cells(in: selection, check: check) { point in
                guard extent.contains(point), let column = captured[point.column] else { return nil }
                if let page = column.sections[point.section] { return page.state(point.x & 15, point.y & 15, point.z & 15) }
                return column.isFullyGenerated ? .air : nil
            }
        }
        try check(id)
        guard zip(requested, dependencies).allSatisfy({ view.dependencies(in: $0.0, entities: false) == $0.1 }) else { throw CancellationError() }
        return (result, limited)
    }

    package func readEntities(_ request: SelectionRequest) async throws -> CapturedEntities {
        guard request.entity == nil || request.group == nil else { throw WorldError.invalid("Choose one entity target") }
        if request.group == nil { try request.selection.validateEdit() } else { try request.selection.validateRange() }
        let snapshot = view
        let bounds = request.dependencyBounds
        let dependencies = snapshot.dependencies(in: bounds)
        let addresses: [ColumnAddress]
        if let group = request.group {
            addresses = try Array(Set(group.entities.map { try $0.containerColumn ?? EntityTree.block($0.data).column })).sorted()
        } else if let entity = request.entity {
            addresses = [try entity.containerColumn ?? EntityTree.block(entity.data).column]
        } else {
            addresses = request.selection.columns
        }
        var columns: [ColumnAddress: ChunkColumn] = [:]
        var sources: [ColumnAddress: Data] = [:]
        for address in addresses {
            try checkReading(nil, selection: bounds, dependencies: dependencies)
            guard let source = try await source(address) else { throw WorldError.invalid("The copied region is not fully available") }
            try checkReading(nil, selection: bounds, dependencies: dependencies)
            columns[address] = snapshot.column(source.column)
            sources[address] = source.digest
        }
        let captured = columns
        let scope: ObjectAnchors.Scope
        if request.isEntityTarget { scope = .entity } else { scope = try await referenceScope() }
        let result = try await compute.runCancellable { check -> (dataVersion: Int, entities: [NBT]) in
            if let group = request.group {
                var nodes: [NBT] = []
                var version = 0
                for entity in group.entities {
                    let value = try EntityCapture.read(request.selection, columns: captured, selected: entity, check: check)
                    guard version == 0 || version == value.dataVersion else {
                        throw WorldError.invalid("Copied entities must have one known DataVersion; version conversion is not supported")
                    }
                    version = value.dataVersion
                    nodes += value.entities
                }
                return (version, nodes)
            }
            return try EntityCapture.read(
                request.selection, columns: captured, shape: request.shape, cells: request.cells, thickness: request.thickness,
                selected: request.entity, scope: scope, check: check)
        }
        try checkReading(nil, selection: bounds, dependencies: dependencies)
        return CapturedEntities(
            revision: snapshot.revision, dataVersion: result.dataVersion, entities: result.entities,
            anchorScope: scope, dependencies: dependencies,
            sourceRequirement: DocumentSourceRequirement(document: preparationIdentity, selection: bounds, dependencies: dependencies, sources: sources))
    }

    func capture(
        _ selection: BlockSelection, operation id: UUID?, shape: SelectionShape = .box, cells: Set<BlockPosition>? = nil, thickness: Int = 1,
        includingEntities: Bool = true, omittingUnavailableColumns: Bool = false,
        check additionalCheck: @escaping @Sendable () throws -> Void = {}
    ) async throws
        -> (value: BlockClipboard, sources: [ColumnAddress: Data])
    {
        try selection.validateEdit()
        let snapshot = view
        let dependencies = snapshot.dependencies(in: selection)
        var columns: [ColumnAddress: ChunkColumn] = [:]
        var sources: [ColumnAddress: Data] = [:]
        for address in selection.columns {
            try checkReading(id, selection: selection, dependencies: dependencies)
            let source = try await source(address, fullyGeneratedOnly: omittingUnavailableColumns)
            try checkReading(id, selection: selection, dependencies: dependencies)
            guard let source else {
                guard omittingUnavailableColumns else { throw WorldError.invalid("The copied region is not fully available") }
                continue
            }
            columns[address] = snapshot.column(source.column)
            sources[address] = source.digest
        }
        if omittingUnavailableColumns, columns.isEmpty { throw WorldError.invalid("No terrain columns are available for this stroke") }
        let captured = columns
        let scope: ObjectAnchors.Scope
        if includingEntities { scope = try await referenceScope() } else { scope = .structure }
        let result = try await compute.runCancellable { check in
            try ClipboardCapture.validateQuarantine(
                in: selection, columns: captured, shape: shape, cells: cells, thickness: thickness, includingEntities: includingEntities,
                check: {
                    try check()
                    try additionalCheck()
                })
            var value = try ClipboardCapture.read(
                selection, columns: captured, includingEntities: false, omittingUnavailableColumns: omittingUnavailableColumns, scope: scope,
                check: {
                    try check()
                    try additionalCheck()
                })
            if includingEntities {
                let entities = try EntityCapture.read(
                    selection, columns: captured, shape: shape, cells: cells, thickness: thickness, scope: scope,
                    check: {
                        try check()
                        try additionalCheck()
                    })
                guard entities.entities.isEmpty || entities.dataVersion == value.dataVersion else {
                    throw WorldError.invalid("Blocks and entities have different DataVersion; version conversion is not supported")
                }
                value.entities = entities.entities.isEmpty ? nil : entities.entities
            }
            return value
        }
        try checkReading(id, selection: selection, dependencies: dependencies)
        return (result, sources)
    }

    private func checkReading(_ id: UUID?, selection: BlockSelection, dependencies: DocumentDependencies) throws {
        try Task.checkCancellation()
        if let id { try check(id) } else if saveBarrier { throw CancellationError() }
        guard view.dependencies(in: selection) == dependencies else { throw CancellationError() }
    }

    package func fill(_ selection: BlockSelection, with state: BlockState, id: UUID) async throws -> DocumentChange {
        try await edit([RegionEdit(selection: selection, state: state)], label: state.isAir ? "Erase" : "Fill", id: id)
    }

    package func undo(id: UUID) async throws -> DocumentChange {
        guard archive.cursor > 0 else { throw WorldError.invalid("Nothing to undo") }
        return try await travel(to: archive.cursor - 1, id: id)
    }

    package func redo(id: UUID) async throws -> DocumentChange {
        guard archive.cursor < archive.commands.count else { throw WorldError.invalid("Nothing to redo") }
        return try await travel(to: archive.cursor + 1, id: id)
    }

    package func begin(_ id: UUID) throws {
        try Task.checkCancellation()
        guard operation == nil, !saveBarrier else { throw WorldError.invalid("Another edit or save checkpoint is still being accepted") }
        operation = id
        cancelled = false
    }

    package func check(_ id: UUID) throws {
        try Task.checkCancellation()
        guard operation == id, !cancelled else { throw CancellationError() }
    }

    package func append(_ command: DocumentCommand, to next: inout DocumentState) {
        if let savingCursor, savingCursor > next.cursor { self.savingCursor = nil }
        next.append(command)
    }

    package func commit(_ next: DocumentState, command: DocumentCommand, id: UUID) async throws -> DocumentChange {
        try await commit(next, commands: [command], forward: true, label: command.label, id: id)
    }

    package func commit(_ next: DocumentState, commands: [DocumentCommand], forward: Bool, label: String, id: UUID) async throws -> DocumentChange {
        guard next.commands.count <= DocumentHistory.maximumWorldActions else {
            throw WorldError.invalid("Undo history is full. Clear history to keep editing; current changes will stay. This action was not applied")
        }
        let previous = view
        let replacement = try await compute.run {
            var value = previous
            for command in commands { try value.apply(command, forward: forward) }
            value.revision += 1
            return value
        }
        try check(id)
        committing = true
        archive = next
        view = replacement
        let columns = commands.reduce(into: Set<ColumnAddress>()) {
            $0.formUnion($1.columns)
            $0.formUnion(($1.lighting ?? []).map(\.column))
        }
        let affected = columns.union(columns.flatMap(\.neighbors))
        return DocumentChange(
            view: view, affected: affected,
            changedBlocks: commands.reduce(0) { $0 + $1.changedBlocks }, label: label)
    }
}
