import Concurrency
import WorldModel
import Foundation

actor WorldDocument {
    typealias Reader = @Sendable (ColumnAddress) async throws -> DocumentSource?
    var initialBounds: BlockSelection?
    var bounds: BlockSelection? { view.extent ?? initialBounds }
    let read: Reader
    let compute = WorkPool(name: "Edit preparation",count: 1,priority: .interactive)
    let files = WorkPool(name: "Document saving",count: 1,priority: .interactive)
    var archive: DocumentState
    var view = DocumentView()
    var operation: UUID?
    var committing = false
    var cancelled = false
    var worldHeight: WorldHeight?

    var persistence: (any DocumentBacking)?
    let sourcesChanged: @Sendable (any DocumentBacking,Set<ColumnAddress>) async -> Void
    var saving = false
    var saveBarrier = false
    var savingCursor: Int?
    var idleWaiters: [CheckedContinuation<Void,Never>] = []

    init(world: URL,bounds: BlockSelection? = nil,persistence: (any DocumentBacking)? = nil,
         sourcesChanged: @escaping @Sendable (any DocumentBacking,Set<ColumnAddress>) async -> Void = { _,_ in },read: @escaping Reader) {
        self.persistence = persistence; self.sourcesChanged = sourcesChanged
        self.read = read; self.initialBounds = bounds
        archive = DocumentState(world: world.standardizedFileURL.path,initialBounds: bounds)
        view.initialExtent = bounds
    }

    func snapshot() -> DocumentView { view }
    func status() -> DocumentStatus {
        DocumentStatus(revision: view.revision,canUndo: archive.cursor > 0,canRedo: archive.cursor < archive.commands.count,
                       editedPages: view.pageCount,busy: operation != nil,isDirty: archive.incompleteSave || view.stateDigest != (archive.savedDigest ?? DocumentView().stateDigest),saving: saving)
    }

    func column(_ address: ColumnAddress,view snapshot: DocumentView? = nil) async throws -> ChunkColumn? {
        guard let source = try await source(address) else { return nil }
        return (snapshot ?? view).column(source.column)
    }

    func cancel(_ id: UUID) -> Bool {
        guard operation == id, !committing else { return false }
        cancelled = true
        return true
    }

    func waitForOperation() async {
        if operation != nil { await withCheckedContinuation { idleWaiters.append($0) } }
    }

    func copy(_ selection: BlockSelection,id: UUID) async throws -> BlockClipboard {
        try begin(id)
        defer { finishOperation(id) }
        return try await capture(selection,operation: id)
    }

    func readSelection(_ selection: BlockSelection) async throws -> BlockClipboard {
        return try await capture(selection,operation: nil)
    }

    private func capture(_ selection: BlockSelection,operation id: UUID?) async throws -> BlockClipboard {
        try selection.validateEdit()
        let snapshot = view
        let dependencies = snapshot.dependencies(in: selection)
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in selection.columns {
            try checkReading(id,selection: selection,dependencies: dependencies)
            guard let source = try await source(address) else { throw WorldError.invalid("The copied region is not fully available") }
            try checkReading(id,selection: selection,dependencies: dependencies)
            columns[address] = snapshot.column(source.column)
        }
        let captured = columns
        let result = try await compute.run { try ClipboardCapture.read(selection,columns: captured) }
        try checkReading(id,selection: selection,dependencies: dependencies)
        return result
    }

    private func checkReading(_ id: UUID?,selection: BlockSelection,dependencies: DocumentDependencies) throws {
        try Task.checkCancellation()
        if let id { try check(id) }
        else if saveBarrier { throw CancellationError() }
        guard view.dependencies(in: selection) == dependencies else { throw CancellationError() }
    }

    func fill(_ selection: BlockSelection,with state: BlockState,id: UUID) async throws -> DocumentChange {
        try await edit([RegionEdit(selection: selection,state: state)],label: state.isAir ? "Erase" : "Fill",id: id)
    }

    func exportState() throws -> (world: URL,view: DocumentView,sources: [ColumnAddress: Data]) {
        guard operation == nil else { throw WorldError.invalid("Wait for the current edit before saving") }
        return (URL(fileURLWithPath: archive.world),view,archive.sources)
    }

    func undo(id: UUID) async throws -> DocumentChange {
        guard archive.cursor > 0 else { throw WorldError.invalid("Nothing to undo") }
        return try await travel(to: archive.cursor-1,id: id)
    }

    func redo(id: UUID) async throws -> DocumentChange {
        guard archive.cursor < archive.commands.count else { throw WorldError.invalid("Nothing to redo") }
        return try await travel(to: archive.cursor+1,id: id)
    }

    func begin(_ id: UUID) throws {
        try Task.checkCancellation()
        guard operation == nil,!saveBarrier else { throw WorldError.invalid("Another edit or save checkpoint is still being accepted") }
        operation = id; cancelled = false
    }

    func check(_ id: UUID) throws {
        try Task.checkCancellation()
        guard operation == id, !cancelled else { throw CancellationError() }
    }

    func append(_ command: DocumentCommand,to next: inout DocumentState) {
        if let savingCursor,savingCursor > next.cursor { self.savingCursor = nil }
        next.append(command)
    }

    func commit(_ next: DocumentState,command: DocumentCommand,id: UUID) async throws -> DocumentChange {
        try await commit(next,commands: [command],forward: true,label: command.label,id: id)
    }

    func commit(_ next: DocumentState,commands: [DocumentCommand],forward: Bool,label: String,id: UUID) async throws -> DocumentChange {
        guard next.commands.count <= 4096 else { throw WorldError.invalid("Undo history is full. This action was not applied") }
        let previous = view
        let replacement = try await compute.run {
            var value = previous
            for command in commands { try value.apply(command,forward: forward) }
            value.revision += 1
            return value
        }
        try check(id)
        committing = true
        archive = next; view = replacement
        let columns = commands.reduce(into: Set<ColumnAddress>()) { $0.formUnion($1.columns) }
        return DocumentChange(view: view,affected: columns.union(columns.flatMap(\.neighbors)),
                              changedBlocks: commands.reduce(0) { $0+$1.changedBlocks },label: label)
    }
}
