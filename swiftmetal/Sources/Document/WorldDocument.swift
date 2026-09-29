import Foundation

actor WorldDocument {
    typealias Reader = @Sendable (ColumnAddress) async throws -> DocumentSource?
    var initialBounds: BlockSelection?
    var bounds: BlockSelection? { view.extent ?? initialBounds }
    let read: Reader
    let draft: DocumentDraft
    let compute = WorkPool(name: "Edit preparation",count: 1)
    let files = WorkPool(name: "Document saving",count: 1)
    var draftDigest: Data?
    var archive: DocumentArchive
    var view = DocumentView()
    var operation: UUID?
    var committing = false
    var cancelled = false
    var restored = false
    var worldHeight: WorldHeight?
    private(set) var restoreNotice: String?

    var persistence: DocumentPersistence?
    let sourcesChanged: @Sendable (DocumentPersistence) async -> Void
    var saving = false
    var saveBarrier = false
    var savingCursor: Int?
    var idleWaiters: [CheckedContinuation<Void,Never>] = []

    init(world: URL,draft: DocumentDraft,bounds: BlockSelection? = nil,persistence: DocumentPersistence? = nil,
         sourcesChanged: @escaping @Sendable (DocumentPersistence) async -> Void = { _ in },read: @escaping Reader) {
        self.persistence = persistence; self.sourcesChanged = sourcesChanged
        self.read = read; self.draft = draft; self.initialBounds = bounds
        archive = DocumentArchive(world: world.standardizedFileURL.path,initialBounds: bounds)
        view.initialExtent = bounds
    }

    func restore() async throws {
        guard !restored, operation == nil else { return }
        let id = UUID(); operation = id
        defer { finishOperation(id) }
        let draft = draft,persistence = persistence
        let imported = try await compute.run { () -> DraftSnapshot? in
            if let existing = try draft.read() { return existing }
            guard case .structure(let source) = persistence,case .bytes(let bytes)? = source.root["StructuraImportedHistory"] else { return nil }
            guard bytes.count <= DocumentDraft.byteLimit else { throw WorldError.invalid("Imported history exceeds 32 MiB") }
            let decoded = try JSONDecoder().decode(DocumentArchive.self,from: bytes)
            var archive = DocumentArchive(world: source.file.standardizedFileURL.path,sources: decoded.sources,commands: decoded.commands,cursor: decoded.cursor,baselines: decoded.baselines,savedDigest: decoded.savedDigest,selection: decoded.selection,initialBounds: decoded.initialBounds,savedCursor: decoded.savedCursor)
            for address in archive.sources.keys { archive.sources[address] = try persistence?.source(address)?.digest }
            return DraftSnapshot(archive: archive,digest: Data())
        }
        guard let stored = imported else { restored = true; return }
        var saved = stored.archive
        try saved.selection?.validateEdit()
        guard saved.format == 1,saved.world == archive.world,(0...saved.commands.count).contains(saved.cursor),saved.commands.count <= 4096 else {
            throw WorldError.invalid("The editing draft is incompatible; the source world has not been changed")
        }
        if let savedCursor = saved.savedCursor,!(0...saved.commands.count).contains(savedCursor) { saved.savedCursor = nil }
        var restoredView = DocumentView()
        restoredView.initialExtent = saved.initialBounds ?? initialBounds
        for (address,column) in saved.baselines ?? [:] {
            guard address == column.address,saved.sources[address] != nil,column.sections.count <= 256 else { throw WorldError.invalid("Invalid saved baseline") }
            for (y,page) in column.sections {
                guard (-128..<128).contains(y),page.y == y,page.indices.count == 4096,!page.palette.isEmpty,
                      page.palette.count <= 4096,page.indices.allSatisfy({ Int($0) < page.palette.count }) else { throw WorldError.invalid("Invalid saved baseline page") }
            }
        }
        try restoredView.setBaselines(saved.baselines ?? [:])
        for (index,command) in saved.commands.enumerated() {
            try command.selection.validateEdit()
            guard command.pages.count <= 3072,command.changedBlocks > 0 else { throw WorldError.invalid("Invalid editing draft command") }
            if let extent = command.extent { try extent.before.validateEdit(); try extent.after.validateEdit() }
            for (address,column) in command.created ?? [:] {
                guard saved.sources[address] != nil,column.address == address,column.sections.isEmpty,column.entities.isEmpty,column.blockEntities.isEmpty,(1...Int(Int32.max)).contains(column.dataVersion),command.selection.columns.contains(address) else { throw WorldError.invalid("Invalid new column in draft") }
            }
            for change in command.pages {
                guard saved.sources[change.address.column] != nil,(-128..<128).contains(change.address.y) else { throw WorldError.invalid("Invalid draft page address") }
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
            for change in command.entities ?? [] {
                guard saved.sources[change.column] != nil else { throw WorldError.invalid("Invalid draft entity column") }
                for values in [change.before,change.after].compactMap({ $0 }) {
                    let roots = try EntityTree.roots(values)
                    try EntityTree.validate(roots)
                    guard try roots.allSatisfy({ try EntityTree.block($0).column == change.column }) else { throw WorldError.invalid("Invalid draft entity position") }
                }
            }
            for (address,column) in command.created ?? [:] { restoredView.originallyAbsent[address] = column.dataVersion }
            if index < saved.cursor { try restoredView.apply(command,forward: true) }
        }
        restoredView.revision = UInt64(saved.cursor)
        for (address,digest) in saved.sources {
            let vacant = saved.commands.compactMap { $0.created?[address] }.first.map { DocumentSource.vacant(address,version: $0.dataVersion) }
            let current = try await read(address)
            guard (current ?? vacant)?.digest == digest else {
                let unsaved = restoredView.stateDigest != (saved.savedDigest ?? DocumentView().stateDigest)
                try await setAsideChangedDraft(unsaved: unsaved,at: address)
                return
            }
        }
        initialBounds = saved.initialBounds ?? initialBounds
        let accepted = saved
        let digest = stored.digest.isEmpty ? try await compute.run { try draft.write(accepted,replacing: nil) } : stored.digest
        view = restoredView; archive = accepted; draftDigest = digest; restored = true
    }

    private func setAsideChangedDraft(unsaved: Bool,at address: ColumnAddress) async throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyyMMdd-HHmmss"
        let source = draft.file,name = source.deletingPathExtension().lastPathComponent+"-"+formatter.string(from: Date())+".json"
        let destination = source.deletingLastPathComponent().appendingPathComponent("Preserved").appendingPathComponent(name)
        try await compute.run {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: source,to: destination)
        }
        restoreNotice = unsaved
            ? "The world changed outside Structura at chunk \(address.x), \(address.z), for example in Minecraft. Your unsaved edits were kept in Preserved/\(name); the world opened as it is now."
            : "The world changed outside Structura at chunk \(address.x), \(address.z) since the last save. It opened as it is now; the earlier Undo history was kept in Preserved/\(name)."
        restored = true
    }

    func snapshot() -> DocumentView { view }
    func restoredSelection() -> BlockSelection? { archive.selection }
    func status() -> DocumentStatus {
        DocumentStatus(revision: view.revision,canUndo: archive.cursor > 0,canRedo: archive.cursor < archive.commands.count,
                       editedPages: view.pageCount,busy: operation != nil,isDirty: view.stateDigest != (archive.savedDigest ?? DocumentView().stateDigest),saving: saving)
    }

    func column(_ address: ColumnAddress) async throws -> ChunkColumn? {
        guard let source = try await source(address) else { return nil }
        return view.column(source.column)
    }

    func cancel(_ id: UUID) -> Bool {
        guard operation == id, !committing else { return false }
        cancelled = true
        return true
    }

    func copy(_ selection: BlockSelection,id: UUID) async throws -> BlockClipboard {
        try begin(id)
        defer { finishOperation(id) }
        try selection.validateEdit()
        let snapshot = view
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in selection.columns {
            try check(id)
            guard let source = try await source(address) else { throw WorldError.invalid("The copied region is not fully available") }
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
        defer { finishOperation(id); committing = false }
        guard let selection = edits.last?.selection, (1...65).contains(edits.count) else { throw WorldError.invalid("Invalid edit request") }
        if worldHeight == nil,case .world(let world) = persistence { worldHeight = try await files.run {
            guard (try? WorldDirectory(world)) != nil else { return .overworld }
            return try AnvilReader(world: world).growthVersion().height
        } }
        for edit in edits {
            try edit.selection.validateEdit()
            if let worldHeight {
                guard edit.selection.lower.y >= worldHeight.minimum,edit.selection.upper.y < worldHeight.maximum else { throw WorldError.invalid("The edit is outside this dimension’s height range") }
            }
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
        let placements = try edits.map { edit in
            let nodes = try EntityTree.translated(edit.clipboard?.entities ?? [],by: edit.selection.lower.vector,copy: !edit.preserveEntityIDs)
            guard try nodes.allSatisfy({ try edit.selection.contains(EntityTree.block($0)) }) else { throw WorldError.invalid("Entity placement extends beyond the selected bounds") }
            return nodes
        }
        var pages: [PageChange] = [], entityChanges: [EntityChange] = [], count = 0, sources = archive.sources
        for address in columns {
            try check(id)
            guard let source = try await source(address) else { throw WorldError.invalid("Column \(address.x), \(address.z) is unavailable; no blocks were changed") }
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
            let beforeEntities = snapshot.column(source.column).entities
            let afterEntities = try await compute.run {
                var roots = try EntityTree.roots(beforeEntities)
                for (i,edit) in edits.enumerated() where edit.selection.columns.contains(address) {
                    if edit.removeEntities {
                        roots = try roots.filter { node in
                            let p = try EntityTree.block(node)
                            return !edit.selection.contains(p) || edit.cells?.contains(p) == false
                        }
                    }
                    roots += try placements[i].filter { try EntityTree.block($0).column == address }
                }
                return try WorldEntity.read(.list(type: 10,roots))
            }
            if beforeEntities != afterEntities {
                count += max(1,abs(beforeEntities.count-afterEntities.count))
                entityChanges.append(EntityChange(column: address,before: snapshot.entities[address],after: afterEntities))
            }
        }
        try check(id)
        guard count > 0 else { return DocumentChange(view: view,affected: [],changedBlocks: 0,label: "No change") }
        let command = DocumentCommand(label: label,selection: selection,changedBlocks: count,pages: pages,entities: entityChanges.isEmpty ? nil : entityChanges)
        var next = archive
        append(command,to: &next)
        let used = next.commands.reduce(into: Set(view.baselines.keys)) { $0.formUnion($1.columns) }
        next.sources = sources.filter { used.contains($0.key) }
        return try await commit(next,command: command,id: id)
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
        guard restored else { throw WorldError.invalid("The editing draft is not ready") }
        guard operation == nil,!saveBarrier else { throw WorldError.invalid("Another edit or save checkpoint is still being accepted") }
        operation = id; cancelled = false
    }

    func check(_ id: UUID) throws {
        try Task.checkCancellation()
        guard operation == id, !cancelled else { throw CancellationError() }
    }

    func append(_ command: DocumentCommand,to next: inout DocumentArchive) {
        if let savingCursor,savingCursor > next.cursor { self.savingCursor = nil }
        next.append(command)
    }

    func commit(_ next: DocumentArchive,command: DocumentCommand,id: UUID) async throws -> DocumentChange {
        try await commit(next,commands: [command],forward: true,label: command.label,id: id)
    }

    func commit(_ next: DocumentArchive,commands: [DocumentCommand],forward: Bool,label: String,id: UUID) async throws -> DocumentChange {
        let previous = view
        let replacement = try await compute.run {
            var value = previous
            for command in commands { try value.apply(command,forward: forward) }
            value.revision += 1
            return value
        }
        try check(id)
        committing = true
        let draft = draft, expected = draftDigest
        draftDigest = try await Task.detached { try draft.write(next,replacing: expected) }.value
        archive = next; view = replacement
        let columns = commands.reduce(into: Set<ColumnAddress>()) { $0.formUnion($1.columns) }
        return DocumentChange(view: view,affected: columns.union(columns.flatMap(\.neighbors)),
                              changedBlocks: commands.reduce(0) { $0+$1.changedBlocks },label: label)
    }
}
