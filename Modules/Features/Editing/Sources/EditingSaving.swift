import Concurrency
import Diagnostics
import Document
import Foundation
import WorldFiles
import WorldModel

extension EditingSession {
    package var canQueueSave: Bool {
        !retired && !isNewStructure && !objectModel.dataInput.isDirty && !gestureQueue.pending && operations.active?.kind == .change
    }

    package var firstSavePreviewRestriction: String? {
        isNewStructure && preview != nil ? "Apply or cancel the preview before saving this new structure." : nil
    }

    package func save() {
        guard !gestureQueue.pending else {
            statusModel.fileMessage = "Finish or cancel the pending brush strokes before saving"
            return
        }
        guard canSaveToSource else {
            statusModel.fileMessage = saveRestriction ?? "World saving is unavailable"
            return
        }
        guard !objectModel.dataInput.isDirty else {
            statusModel.fileMessage = "Apply or cancel the current data operation before saving."
            return
        }
        if let restriction = firstSavePreviewRestriction {
            statusModel.fileMessage = restriction
            return
        }
        let queued = canQueueSave
        guard !fileBusy, !busy || queued else { return }
        let waiting = "Waiting for the current edit…"
        let progress = queued ? LoadingProgress(name: "Save", step: LoadingStep(title: waiting)) : nil
        if let progress { statusModel.saveProgress = progress }
        fileAction(
            queued ? "Save queued · \(waiting)" : "Saving…", afterChange: queued,
            completed: { [self] error in
                if let progress, let error { failSave(progress, error: error) }
            }
        ) {
            self.statusModel.fileMessage = "Saving…"
            try await self.saveAccepted(progress: progress)
        }
    }

    package func saveAccepted(refreshView: Bool = true, destination: URL? = nil, progress queuedProgress: LoadingProgress? = nil) async throws {
        try validateSave()
        let target = try await firstSaveDestination(destination)
        try validateSave()
        operations.beginSave()
        defer { operations.finishSave() }
        let preparation = LoadingStep(title: "Preparing save")
        let progress = queuedProgress ?? LoadingProgress(name: "Save", step: preparation)
        if queuedProgress != nil {
            progress.update(preparation)
        } else {
            statusModel.saveProgress = progress
        }
        do {
            let change = try await document.save(destination: target) { progress.update($0) }
            await adoptSavedStructure()
            await refreshStatus()
            statusModel.saveNotice = nil
            statusModel.showSavedMessage(statusModel.isDirty ? "Saved; newer changes are still unsaved" : change.label)
            if progress.finish(.completed) { issues?.loading(progress) }
            if refreshView {
                let changed = changed
                Task { await changed(change) }
            }
        } catch {
            await adoptSavedStructure()
            await refreshStatus()
            failSave(progress, error: error)
            throw error
        }
    }

    private func failSave(_ progress: LoadingProgress, error: Error) {
        let cancelled = error is CancellationError
        guard progress.finish(cancelled ? .cancelled : .failed) else { return }
        if !cancelled { statusModel.saveNotice = error.localizedDescription }
        issues?.loading(progress)
    }

    private func adoptSavedStructure() async {
        guard case .structure(let source)? = await document.persistence as? DocumentPersistence, source.isStored else { return }
        structure = source
        isNewStructure = false
        savedStructure?(source)
    }

    package func validateSave() throws {
        guard canSaveToSource else { throw WorldError.invalid(saveRestriction ?? "World saving is unavailable") }
        guard !objectModel.dataInput.isDirty else {
            throw WorldError.invalid("Apply or cancel the current data operation before saving.")
        }
        if let restriction = firstSavePreviewRestriction { throw WorldError.invalid(restriction) }
    }

    package func needsSaving() async -> Bool {
        await document.status().isDirty
    }

    package func validateUnsavedChanges() async throws {
        let dirty = await needsSaving()
        if dirty || objectModel.dataInput.isDirty { try validateSave() }
    }

    package func saveUnsavedChanges(refreshView: Bool = true) async throws {
        guard await needsSaving() else { return }
        try await saveAccepted(refreshView: refreshView)
    }

    private func firstSaveDestination(_ destination: URL?) async throws -> (any DocumentBacking)? {
        guard isNewStructure, let source = structure else {
            guard destination == nil else { throw WorldError.invalid("This document already has a save location. Use Export for a separate file.") }
            return nil
        }
        let file: URL
        if let destination {
            file = destination
        } else {
            guard let chosen = await chooseFirstSaveFile() else { throw CancellationError() }
            file = chosen
        }
        try Task.checkCancellation()
        guard !retired, structure?.file == source.file else { throw CancellationError() }
        guard file.pathExtension.lowercased() == "nbt",
            file.standardizedFileURL.resolvingSymlinksInPath() != source.file.standardizedFileURL.resolvingSymlinksInPath()
        else {
            throw WorldError.invalid("Choose a new .nbt file for this structure.")
        }
        guard !FileManager.default.fileExists(atPath: file.path) else { throw WorldError.invalid("Choose a new file for this structure") }
        return DocumentPersistence.newStructure(source, file)
    }
}
