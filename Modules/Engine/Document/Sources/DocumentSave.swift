import Voxel
import Concurrency
import WorldModel
import Foundation

extension WorldDocument {
    package func save(destination: (any DocumentBacking)? = nil,progress: @escaping @Sendable (LoadingStep) -> Void = { _ in }) async throws -> DocumentChange {
        guard operation == nil,!saving,let persistence = destination ?? persistence else { throw WorldError.invalid("Wait for the current operation before saving") }
        guard destination != nil || status().isDirty else { return DocumentChange(view: view,affected: [],changedBlocks: 0,label: "No unsaved changes") }
        saving = true
        defer { saving = false; saveBarrier = false; savingCursor = nil }
        savingCursor = archive.cursor
        let savedView = view,savedSources = archive.sources,files = files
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
            try persistence.prepare(view: savedView,sources: savedSources,progress: progress)
        } }.value
        defer { prepared.release() }
        saveBarrier = true
        if operation != nil { await withCheckedContinuation { idleWaiters.append($0) } }
        var next = archive
        if destination != nil { next.world = persistence.url.standardizedFileURL.path }
        next.baselines = (next.baselines ?? [:]).merging(originals) { existing,_ in existing }
        next.savedDigest = savedView.stateDigest
        next.savedCursor = savingCursor
        next.incompleteSave = false
        let baselineView = view,baselines = next.baselines ?? [:],compute = compute
        let baselineDigests = try await Task.detached { try await compute.run {
            var replacement = baselineView
            try replacement.setBaselines(baselines)
            return replacement.baselineDigests
        } }.value
        var replacement = view
        replacement.baselines = baselines
        replacement.baselineDigests = baselineDigests
        replacement.revision += 1
        let currentSources = archive.sources
        progress(LoadingStep(title: "Writing changed files"))
        let installation: SaveInstallation
        var failure: SaveInstallationFailure?
        do {
            installation = try await Task.detached { try await files.run {
                try prepared.install(sources: currentSources,absentVersions: savedView.originallyAbsent)
            } }.value
        } catch let error as SaveInstallationFailure {
            installation = error.installation
            failure = error
            next.savedDigest = archive.savedDigest
            next.savedCursor = archive.savedCursor
            next.incompleteSave = true
        }
        savedFiles = SavedFileChange.merging(savedFiles,with: installation.files)
        next.sources.merge(installation.sources) { _,new in new }
        archive = next; view = replacement
        self.persistence = installation.backing
        let columns = Set(savedSources.keys)
        await sourcesChanged(installation.backing,columns)
        if let failure { throw failure }
        return DocumentChange(view: view,affected: columns.union(columns.flatMap(\.neighbors)),changedBlocks: 0,label: "Saved")
    }

    package func discardUnsavedChanges(expectedRevision: UInt64? = nil) async throws {
        guard operation == nil,!saving else { throw WorldError.invalid("Wait for the current edit or save to finish") }
        if let expectedRevision,view.revision != expectedRevision { throw WorldError.invalid("The document changed while the save confirmation was open; close it again to review the current changes") }
        guard status().isDirty else { return }
        let revision = view.revision+1
        archive = DocumentState(world: archive.world,initialBounds: initialBounds)
        view = DocumentView(); view.initialExtent = initialBounds; view.revision = revision
    }

    package func finishOperation(_ id: UUID) {
        if operation == id { operation = nil }
        if operation == nil { let waiters = idleWaiters; idleWaiters.removeAll(); for waiter in waiters { waiter.resume() } }
    }
}
