import Foundation
import CryptoKit

extension WorldDocument {
    func persistSelection(_ selection: BlockSelection?) async throws {
        guard selection != archive.selection else { return }
        try selection?.validateRange()
        let id = UUID(); try begin(id)
        defer { finishOperation(id); committing = false }
        var next = archive; next.selection = selection
        let draft = draft,expected = draftDigest,snapshot = next
        committing = true
        draftDigest = try await Task.detached { try draft.write(snapshot,replacing: expected) }.value
        archive = next
    }

    func save(destination: (backing: any DocumentBacking,history: any HistoryStore)? = nil,progress: @escaping @Sendable (LoadingStep) -> Void = { _ in }) async throws -> DocumentChange {
        let result = try await saveChanges(destination: destination,progress: progress)
        if result.label == "Saved",let persistence {
            persistence.schedulePrune(draft: draft)
        }
        return result
    }

    private func saveChanges(destination: (backing: any DocumentBacking,history: any HistoryStore)?,progress: @escaping @Sendable (LoadingStep) -> Void) async throws -> DocumentChange {
        guard restored,operation == nil,!saving,let persistence = destination?.backing ?? persistence else { throw WorldError.invalid("Wait for the current operation before saving") }
        guard destination != nil || status().isDirty else { return DocumentChange(view: view,affected: [],changedBlocks: 0,label: "No unsaved changes") }
        saving = true
        defer { saving = false; saveBarrier = false; savingCursor = nil }
        savingCursor = archive.cursor
        let savedView = view,savedSources = archive.sources,draft = destination?.history ?? draft,files = files
        if destination != nil {
            guard try await files.run({ try draft.read() }) == nil else { throw WorldError.invalid("The chosen file already has an editing history. Choose a new file to keep both documents safe.") }
        }
        progress(LoadingStep(title: "Reading changed columns",completed: 0,total: savedSources.count))
        var originals = view.baselines
        for (index,address) in savedSources.keys.sorted().enumerated() {
            if originals[address] == nil {
                if let source = try await source(address) {
                    guard source.digest == savedSources[address] else { throw WorldError.invalid("The source changed before saving") }
                    originals[address] = source.column
                } else if DocumentSource.vacantVersion(savedSources[address]!) == nil { throw WorldError.invalid("The source changed before saving") }
            }
            progress(LoadingStep(title: "Reading changed columns",completed: index+1,total: savedSources.count))
        }
        let prepared = try await Task.detached { try await files.run {
            try persistence.prepare(view: savedView,sources: savedSources,draft: draft,progress: progress)
        } }.value
        defer { prepared.release() }
        saveBarrier = true
        if operation != nil { await withCheckedContinuation { idleWaiters.append($0) } }
        let currentSources = archive.sources
        progress(LoadingStep(title: "Writing changed files"))
        var installation = try await Task.detached { try await files.run {
            try persistence.install(prepared,sources: currentSources,absentVersions: savedView.originallyAbsent)
        } }.value
        var next = archive
        if destination != nil { next.world = persistence.url.standardizedFileURL.path }
        next.baselines = (next.baselines ?? [:]).merging(originals) { existing,_ in existing }
        next.sources.merge(installation.sources) { _,new in new }
        next.savedDigest = savedView.stateDigest
        next.savedCursor = savingCursor
        next.saveTransaction = installation.transaction.directory.lastPathComponent
        let nextArchive = next,expected = destination == nil ? draftDigest : nil
        progress(LoadingStep(title: "Recording saved changes"))
        var checkpointed = false
        do {
            var replacement = view
            try replacement.setBaselines(next.baselines ?? [:]); replacement.revision += 1
            let encoded = try await Task.detached { try await files.run { try draft.encode(nextArchive) } }.value
            let hash = Data(SHA256.hash(data: encoded))
            let prepared = installation.transaction
            installation.transaction = try await Task.detached { try await files.run {
                var value = prepared; try value.checkpoint(hash); return value
            } }.value
            draftDigest = try await Task.detached { try await files.run { try draft.write(encoded,replacing: expected) } }.value
            checkpointed = true
            self.draft = draft
            archive = next; view = replacement
            self.persistence = installation.backing
            let transaction = installation.transaction
            progress(LoadingStep(title: "Finishing backup"))
            let finalized = try await Task.detached { try await files.run {
                var value = transaction
                do { try value.finish(removeStaging: false) } catch { return false }
                return true
            } }.value
            let columns = Set(savedSources.keys)
            await sourcesChanged(installation.backing,columns)
            return DocumentChange(view: view,affected: columns.union(columns.flatMap(\.neighbors)),changedBlocks: 0,
                label: finalized ? "Saved" : "Saved; recovery journal retained")
        } catch {
            let installedDraft = try? await Task.detached { try draft.read()?.archive.saveTransaction }.value
            if !checkpointed,installedDraft != installation.transaction.directory.lastPathComponent {
                let transaction = installation.transaction
                try await Task.detached { try await files.run { try transaction.rollback() } }.value
            }
            throw error
        }
    }

    func discardUnsavedChanges(expectedRevision: UInt64? = nil) async throws {
        guard restored,operation == nil,!saving else { throw WorldError.invalid("Wait for the current edit or save to finish") }
        if let expectedRevision,view.revision != expectedRevision { throw WorldError.invalid("The document changed while the save confirmation was open; close it again to review the current changes") }
        guard status().isDirty else { return }
        let next = DocumentArchive(world: archive.world,initialBounds: initialBounds)
        let draft = draft,expected = draftDigest
        saveBarrier = true
        defer { saveBarrier = false }
        draftDigest = try await files.run { try draft.write(next,replacing: expected) }
        archive = next
        view = DocumentView(); view.initialExtent = initialBounds
    }

    func finishOperation(_ id: UUID) {
        if operation == id { operation = nil }
        if operation == nil { let waiters = idleWaiters; idleWaiters.removeAll(); for waiter in waiters { waiter.resume() } }
    }
}
