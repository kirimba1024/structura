import Foundation

extension WorldDocument {
    func restore() async throws {
        guard !restored, operation == nil else { return }
        let id = UUID(); operation = id
        defer { finishOperation(id) }
        let prepared: (snapshot: DraftSnapshot,archive: DocumentArchive,view: DocumentView)?
        do { prepared = try await prepareDraft() }
        catch {
            let reason = error.localizedDescription
            try await setAsideDraft { name in
                name.map { "The editing draft could not be restored (\(reason)). It was kept in Preserved/\($0); the document opened as it is now." }
                    ?? "The imported Undo history could not be restored (\(reason)); the structure opened without it."
            }
            return
        }
        guard let prepared else { restored = true; return }
        let saved = prepared.archive
        for (address,digest) in saved.sources {
            let vacant = saved.commands.compactMap { $0.created?[address] }.first.map { DocumentSource.vacant(address,version: $0.dataVersion) }
            let current = try await read(address)
            guard (current ?? vacant)?.digest == digest else {
                let unsaved = prepared.view.stateDigest != (saved.savedDigest ?? DocumentView().stateDigest)
                try await setAsideDraft { name in
                    let kept = name.map { "Preserved/"+$0 } ?? "the source file"
                    return unsaved
                        ? "The files changed outside this editing session at chunk \(address.x), \(address.z), for example in Minecraft or by restoring a backup. Your unsaved edits were kept in \(kept); the document opened as it is now."
                        : "The files changed outside this editing session at chunk \(address.x), \(address.z) since the last save. The document opened as it is now; the earlier Undo history was kept in \(kept)."
                }
                return
            }
        }
        initialBounds = saved.initialBounds ?? initialBounds
        let draft = draft
        let digest = prepared.snapshot.digest.isEmpty ? try await compute.run { try draft.write(saved,replacing: nil) } : prepared.snapshot.digest
        view = prepared.view; archive = saved; draftDigest = digest; restored = true
    }

    private func prepareDraft() async throws -> (snapshot: DraftSnapshot,archive: DocumentArchive,view: DocumentView)? {
        let draft = draft,persistence = persistence,world = archive.world,bounds = initialBounds
        return try await compute.run {
            guard let snapshot = try Self.readDraft(draft,persistence: persistence) else { return nil }
            var archive = snapshot.archive
            let view = try Self.rebuild(&archive,world: world,initialBounds: bounds)
            return (snapshot,archive,view)
        }
    }

    private func setAsideDraft(_ notice: (String?) -> String) async throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyyMMdd-HHmmss"
        let suffix = UUID().uuidString.prefix(8).lowercased()
        let source = draft.file,name = source.deletingPathExtension().lastPathComponent+"-"+formatter.string(from: Date())+"-"+suffix+".json"
        let destination = source.deletingLastPathComponent().appendingPathComponent("Preserved").appendingPathComponent(name)
        let moved = try await compute.run { () -> Bool in
            guard FileManager.default.fileExists(atPath: source.path) else { return false }
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: source,to: destination)
            return true
        }
        restoreNotice = notice(moved ? name : nil)
        restored = true
    }

    private static func readDraft(_ draft: DocumentDraft,persistence: DocumentPersistence?) throws -> DraftSnapshot? {
        if let existing = try draft.read() { return existing }
        guard case .structure(let source) = persistence,case .bytes(let bytes)? = source.root["StructuraImportedHistory"] else { return nil }
        guard bytes.count <= DocumentDraft.byteLimit else { throw WorldError.invalid("Imported history exceeds 32 MiB") }
        let decoded = try JSONDecoder().decode(DocumentArchive.self,from: bytes)
        var archive = DocumentArchive(world: source.file.standardizedFileURL.path,sources: decoded.sources,commands: decoded.commands,cursor: decoded.cursor,
                                      baselines: decoded.baselines,savedDigest: decoded.savedDigest,selection: decoded.selection,
                                      initialBounds: decoded.initialBounds,savedCursor: decoded.savedCursor)
        for address in archive.sources.keys { archive.sources[address] = try persistence?.source(address)?.digest }
        return DraftSnapshot(archive: archive,digest: Data())
    }

    static func rebuild(_ saved: inout DocumentArchive,world: String,initialBounds: BlockSelection?) throws -> DocumentView {
        try saved.selection?.validateRange()
        guard saved.format == 1,saved.world == world,(0...saved.commands.count).contains(saved.cursor),saved.commands.count <= 4096 else {
            throw WorldError.invalid("The editing draft is incompatible")
        }
        if let savedCursor = saved.savedCursor,!(0...saved.commands.count).contains(savedCursor) { saved.savedCursor = nil }
        var view = DocumentView()
        view.initialExtent = saved.initialBounds ?? initialBounds
        for (address,column) in saved.baselines ?? [:] {
            guard address == column.address,saved.sources[address] != nil,column.sections.count <= 256 else { throw WorldError.invalid("Invalid saved baseline") }
            for (y,page) in column.sections {
                guard (-128..<128).contains(y),page.y == y,validPage(page) else { throw WorldError.invalid("Invalid saved baseline page") }
            }
        }
        try view.setBaselines(saved.baselines ?? [:])
        for (index,command) in saved.commands.enumerated() {
            try validate(command,sources: saved.sources)
            for (address,column) in command.created ?? [:] { view.originallyAbsent[address] = column.dataVersion }
            if index < saved.cursor { try view.apply(command,forward: true) }
        }
        view.revision = UInt64(saved.cursor)
        return view
    }

    private static func validPage(_ page: SectionPage) -> Bool {
        page.indices.count == 4096 && !page.palette.isEmpty && page.palette.count <= 4096 && page.indices.allSatisfy { Int($0) < page.palette.count }
    }

    private static func validate(_ command: DocumentCommand,sources: [ColumnAddress: Data]) throws {
        try command.selection.validateEdit()
        guard command.pages.count <= 3072,command.changedBlocks > 0 else { throw WorldError.invalid("Invalid editing draft command") }
        if let extent = command.extent { try extent.before.validateDocument(); try extent.after.validateDocument() }
        for (address,column) in command.created ?? [:] {
            guard sources[address] != nil,column.address == address,column.sections.isEmpty,column.entities.isEmpty,column.blockEntities.isEmpty,
                  (1...Int(Int32.max)).contains(column.dataVersion),command.selection.columns.contains(address) else { throw WorldError.invalid("Invalid new column in draft") }
        }
        for change in command.pages {
            guard sources[change.address.column] != nil,(-128..<128).contains(change.address.y) else { throw WorldError.invalid("Invalid draft page address") }
            for patch in [change.before,change.after].compactMap({ $0 }) {
                let added = patch.addedObjects ?? []
                guard patch.page.y == change.address.y,validPage(patch.page),Set(added.map(\.position)).count == added.count,
                      added.allSatisfy({ $0.position.column == change.address.column && $0.position.section == change.address.y }),
                      patch.removedObjects.allSatisfy({ $0.column == change.address.column && $0.section == change.address.y }) else {
                    throw WorldError.invalid("Invalid editing draft page")
                }
            }
        }
        for change in command.entities ?? [] {
            guard sources[change.column] != nil else { throw WorldError.invalid("Invalid draft entity column") }
            for values in [change.before,change.after].compactMap({ $0 }) {
                let roots = try EntityTree.roots(values)
                try EntityTree.validate(roots)
                guard try roots.allSatisfy({ try EntityTree.block($0).column == change.column }) else { throw WorldError.invalid("Invalid draft entity position") }
            }
        }
    }
}
