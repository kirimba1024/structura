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

    func save() async throws -> DocumentChange {
        guard restored,operation == nil,!saving,let persistence else { throw WorldError.invalid("Wait for the current operation before saving") }
        saving = true
        defer { saving = false; saveBarrier = false; savingCursor = nil }
        savingCursor = archive.cursor
        let savedView = view,savedSources = archive.sources,draft = draft,files = files
        var originals = view.baselines
        for address in savedSources.keys where originals[address] == nil {
            if let source = try await source(address) {
                guard source.digest == savedSources[address] else { throw WorldError.invalid("The source changed before saving") }
                originals[address] = source.column
            } else if DocumentSource.vacantVersion(savedSources[address]!) == nil { throw WorldError.invalid("The source changed before saving") }
        }
        let prepared = try await Task.detached { try await files.run {
            try persistence.prepare(view: savedView,sources: savedSources,draft: draft)
        } }.value
        saveBarrier = true
        if operation != nil { await withCheckedContinuation { idleWaiters.append($0) } }
        let currentSources = archive.sources
        var installation = try await Task.detached { try await files.run {
            try persistence.install(prepared,sources: currentSources,absentVersions: savedView.originallyAbsent)
        } }.value
        var next = archive
        next.baselines = (next.baselines ?? [:]).merging(originals) { existing,_ in existing }
        next.sources.merge(installation.sources) { _,new in new }
        next.savedDigest = savedView.stateDigest
        next.savedCursor = savingCursor
        next.saveTransaction = installation.transaction.directory.lastPathComponent
        let nextArchive = next,expected = draftDigest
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
            draftDigest = try await Task.detached { try await files.run { try draft.write(nextArchive,replacing: expected) } }.value
            checkpointed = true
            archive = next; view = replacement
            self.persistence = installation.backing
            let transaction = installation.transaction
            let finalized = try await Task.detached { try await files.run {
                var value = transaction
                do { try value.finish() } catch { return false }
                _ = WorldBackups.prune(document: URL(fileURLWithPath: value.journal.document),isWorld: value.journal.isWorld,draft: value.draft)
                return true
            } }.value
            await sourcesChanged(installation.backing)
            let columns = Set(savedSources.keys)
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

    func finishOperation(_ id: UUID) {
        if operation == id { operation = nil }
        if operation == nil { let waiters = idleWaiters; idleWaiters.removeAll(); for waiter in waiters { waiter.resume() } }
    }
}
