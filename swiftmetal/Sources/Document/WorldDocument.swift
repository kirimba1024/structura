import Foundation

actor WorldDocument {
    typealias Reader = @Sendable (ColumnAddress) async throws -> DocumentSource?
    let bounds: BlockSelection?
    private let read: Reader
    private let draft: DocumentDraft
    private let compute = WorkPool(name: "Edit preparation",count: 1)
    private var draftDigest: Data?
    private var archive: DocumentArchive
    private var view = DocumentView()
    private var operation: UUID?
    private var committing = false
    private var cancelled = false
    private var restored = false

    init(world: URL,draft: DocumentDraft,bounds: BlockSelection? = nil,read: @escaping Reader) {
        self.read = read; self.draft = draft; self.bounds = bounds
        archive = DocumentArchive(world: world.standardizedFileURL.path)
    }

    func restore() async throws {
        guard !restored, operation == nil else { return }
        let id = UUID(); operation = id
        defer { operation = nil }
        let draft = draft
        guard let stored = try await compute.run({ try draft.read() }) else { restored = true; return }
        let saved = stored.archive
        guard saved.format == 1,saved.world == archive.world,(0...saved.commands.count).contains(saved.cursor),saved.commands.count <= 4096 else {
            throw WorldError.invalid("The editing draft is incompatible; the source world has not been changed")
        }
        for (address,digest) in saved.sources {
            guard let source = try await read(address),source.digest == digest else {
                throw WorldError.invalid("The world changed outside Structura at \(address.x), \(address.z). Its draft was preserved separately")
            }
        }
        var restoredView = DocumentView()
        for (index,command) in saved.commands.enumerated() {
            try command.selection.validateEdit()
            guard command.pages.count <= 3072,command.changedBlocks > 0 else { throw WorldError.invalid("Invalid editing draft command") }
            for change in command.pages {
                guard saved.sources[change.address.column] != nil,(-4..<20).contains(change.address.y) else { throw WorldError.invalid("Invalid draft page address") }
                for patch in [change.before,change.after].compactMap({ $0 }) {
                    guard patch.page.y == change.address.y,patch.page.indices.count == 4096,!patch.page.palette.isEmpty,
                          patch.page.palette.count <= 4096,patch.page.indices.allSatisfy({ Int($0) < patch.page.palette.count }),
                          Set((patch.addedObjects ?? []).map(\.position)).count == (patch.addedObjects ?? []).count,
                          (patch.addedObjects ?? []).allSatisfy({ $0.position.column == change.address.column && $0.position.section == change.address.y }),
                          patch.removedObjects.allSatisfy({ $0.column == change.address.column && $0.section == change.address.y }) else {
                        throw WorldError.invalid("Invalid editing draft page")
                    }
                }
            }
            if index < saved.cursor { try restoredView.apply(command.pages,forward: true) }
        }
        restoredView.revision = UInt64(saved.cursor)
        view = restoredView; archive = saved; draftDigest = stored.digest; restored = true
    }

    func snapshot() -> DocumentView { view }
    func status() -> DocumentStatus {
        DocumentStatus(revision: view.revision,canUndo: archive.cursor > 0,canRedo: archive.cursor < archive.commands.count,
                       editedPages: view.pageCount,busy: operation != nil)
    }

    func column(_ address: ColumnAddress) async throws -> ChunkColumn? {
        guard let source = try await read(address) else { return nil }
        return view.column(source.column)
    }

    func cancel(_ id: UUID) -> Bool {
        guard operation == id, !committing else { return false }
        cancelled = true
        return true
    }

    func copy(_ selection: BlockSelection,id: UUID) async throws -> BlockClipboard {
        try begin(id)
        defer { if operation == id { operation = nil } }
        try selection.validateEdit()
        let snapshot = view
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in selection.columns {
            try check(id)
            guard let source = try await read(address) else { throw WorldError.invalid("The copied region is not fully available") }
            columns[address] = snapshot.column(source.column)
        }
        let captured = columns
        let result = try await compute.run { try BlockClipboard.capture(selection,columns: captured) }
        try check(id)
        return result
    }

    func fill(_ selection: BlockSelection,with state: BlockState,id: UUID) async throws -> DocumentChange {
        try await edit([RegionEdit(selection: selection,state: state)],label: state.isAir ? "Erase" : "Fill",id: id)
    }

    func edit(_ edits: [RegionEdit],label: String,id: UUID) async throws -> DocumentChange {
        try begin(id)
        defer { if operation == id { operation = nil }; committing = false }
        guard let selection = edits.last?.selection, (1...65).contains(edits.count) else { throw WorldError.invalid("Invalid edit request") }
        for edit in edits {
            try edit.selection.validateEdit()
            if let bounds {
                guard bounds.contains(edit.selection.lower),bounds.contains(edit.selection.upper) else { throw WorldError.invalid("The edit extends beyond this structure. Keep the selection inside the document bounds") }
            }
            if let clipboard = edit.clipboard {
                try clipboard.validate()
                guard edit.selection.dimensions == clipboard.size else { throw WorldError.invalid("Clipboard dimensions do not match the destination") }
            }
        }
        let snapshot = view, columns = Set(edits.flatMap { $0.selection.columns }).sorted()
        guard columns.count <= 128,edits.reduce(0,{ $0+$1.selection.volume }) <= 4_194_304 else { throw WorldError.invalid("One action supports up to 4,194,304 blocks across 128 columns") }
        var pages: [PageChange] = [], count = 0, sources = archive.sources
        for address in columns {
            try check(id)
            guard let source = try await read(address) else { throw WorldError.invalid("Column \(address.x), \(address.z) is unavailable; no blocks were changed") }
            if let expected = sources[address], expected != source.digest { throw WorldError.invalid("The source world changed; no blocks were changed") }
            sources[address] = source.digest
            let changed = try await compute.run {
                var local = snapshot, touched = Set<PageAddress>()
                for edit in edits where edit.selection.columns.contains(address) {
                    let result = try BlockFill.changes(in: source.column,view: local,edit: edit)
                    try local.apply(result.pages,forward: true); touched.formUnion(result.pages.map(\.address))
                }
                var changes: [PageChange] = [], count = 0
                for key in touched.sorted(by: { $0.y < $1.y }) {
                    let before = snapshot.pages[address]?[key.y], after = local.pages[address]![key.y]!
                    guard before != after else { continue }
                    let original = snapshot.column(source.column).sections[key.y]
                    let changed = (0..<4096).filter { index in
                        let old = original.map { $0.palette[Int($0.indices[index])] } ?? BlockFill.air
                        return old != after.page.palette[Int(after.page.indices[index])]
                    }.count
                    let metadataChanged = (before?.addedObjects ?? []) != (after.addedObjects ?? []) || (before?.removedObjects ?? []) != after.removedObjects
                    guard changed > 0 || metadataChanged else { continue }
                    count += max(changed,metadataChanged ? 1 : 0)
                    changes.append(PageChange(address: key,before: before,after: after))
                }
                return (pages: changes,count: count)
            }
            pages += changed.pages; count += changed.count
        }
        try check(id)
        guard count > 0 else { return DocumentChange(view: view,affected: [],changedBlocks: 0,label: "No change") }
        let command = DocumentCommand(label: label,selection: selection,changedBlocks: count,pages: pages)
        var next = archive
        next.commands = Array(next.commands.prefix(next.cursor))+[command]; next.cursor = next.commands.count
        let used = Set(next.commands.flatMap { $0.pages.map(\.address.column) })
        next.sources = sources.filter { used.contains($0.key) }
        return try await commit(next,command: command,forward: true,id: id)
    }

    func exportState() throws -> (world: URL,view: DocumentView,sources: [ColumnAddress: Data]) {
        guard operation == nil else { throw WorldError.invalid("Wait for the current edit before saving") }
        return (URL(fileURLWithPath: archive.world),view,archive.sources)
    }

    func undo(id: UUID) async throws -> DocumentChange { try await travel(forward: false,id: id) }
    func redo(id: UUID) async throws -> DocumentChange { try await travel(forward: true,id: id) }

    private func begin(_ id: UUID) throws {
        guard restored else { throw WorldError.invalid("The editing draft is not ready") }
        guard operation == nil else { throw WorldError.invalid("Another edit is still being accepted") }
        operation = id; cancelled = false
    }

    private func check(_ id: UUID) throws {
        try Task.checkCancellation()
        guard operation == id, !cancelled else { throw CancellationError() }
    }

    private func travel(forward: Bool,id: UUID) async throws -> DocumentChange {
        try begin(id)
        defer { if operation == id { operation = nil }; committing = false }
        let index = forward ? archive.cursor : archive.cursor-1
        guard archive.commands.indices.contains(index) else { throw WorldError.invalid(forward ? "Nothing to redo" : "Nothing to undo") }
        var next = archive; next.cursor += forward ? 1 : -1
        return try await commit(next,command: archive.commands[index],forward: forward,id: id)
    }

    private func commit(_ next: DocumentArchive,command: DocumentCommand,forward: Bool,id: UUID) async throws -> DocumentChange {
        let previous = view
        let replacement = try await compute.run {
            var value = previous
            try value.apply(command.pages,forward: forward)
            value.revision += 1
            return value
        }
        try check(id)
        committing = true
        let draft = draft, expected = draftDigest
        draftDigest = try await Task.detached { try draft.write(next,replacing: expected) }.value
        archive = next; view = replacement
        let columns = Set(command.pages.map(\.address.column))
        return DocumentChange(view: view,affected: columns.union(columns.flatMap(\.neighbors)),
                              changedBlocks: command.changedBlocks,label: forward ? command.label : "Undo \(command.label)")
    }
}
