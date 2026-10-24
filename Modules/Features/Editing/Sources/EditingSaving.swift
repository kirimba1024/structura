import Diagnostics
import Document
import WorldFiles
import Concurrency
import WorldModel
import Foundation

extension EditingSession {
    package var canQueueSave: Bool {
        !retired && !isNewStructure && !objectModel.drafts.isDirty && operations.active?.kind == .change
    }

    package func save() {
        guard canSaveToSource else { statusModel.fileMessage = saveRestriction ?? "World saving is unavailable"; return }
        guard !objectModel.drafts.isDirty else {
            statusModel.fileMessage = "Review \(objectModel.drafts.dirtyCount) NBT drafts before saving. Apply or discard each draft."
            reviewDrafts()
            return
        }
        let queued = canQueueSave
        fileAction(queued ? "Save queued · Waiting for the current edit…" : "Saving…",afterChange: queued) {
            self.statusModel.fileMessage = "Saving…"
            try await self.saveAccepted()
        }
    }

    package func saveAutomatically() {
        guard !isNewStructure,canSaveToSource else { return }
        fileAction("Saving accepted changes…") { try await self.saveAccepted(acceptedOnly: true) }
    }

    package func saveAccepted(refreshView: Bool = true,destination: URL? = nil,acceptedOnly: Bool = false) async throws {
        try validateSave(acceptedOnly: acceptedOnly)
        let target = try await firstSaveDestination(destination)
        try validateSave(acceptedOnly: acceptedOnly)
        operations.beginSave()
        defer { operations.finishSave() }
        let progress = LoadingProgress(name: "Save",step: LoadingStep(title: "Preparing save"))
        statusModel.saveProgress = progress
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
            if !(error is CancellationError) { statusModel.saveNotice = error.localizedDescription }
            if progress.finish(.failed) { issues?.loading(progress) }
            throw error
        }
    }

    private func adoptSavedStructure() async {
        guard case .structure(let source)? = await document.persistence as? DocumentPersistence,source.isStored else { return }
        structure = source
        isNewStructure = false
        savedStructure?(source)
    }

    package func validateSave(acceptedOnly: Bool = false) throws {
        guard canSaveToSource else { throw WorldError.invalid(saveRestriction ?? "World saving is unavailable") }
        guard acceptedOnly || !objectModel.drafts.isDirty else { throw WorldError.invalid("Review your NBT drafts before saving. Apply or discard each draft; your text and inventory input are kept at their original targets.") }
        guard !isNewStructure || preview == nil else { throw WorldError.invalid("Apply or cancel the preview before saving this new structure.") }
    }

    package func needsSaving() async -> Bool {
        let state = await document.status()
        return state.isDirty || objectModel.drafts.isDirty || isNewStructure
    }

    package func validateUnsavedChanges() async throws {
        if await needsSaving() { try validateSave() }
    }

    package func saveUnsavedChanges(refreshView: Bool = true) async throws {
        guard await needsSaving() else { return }
        try await saveAccepted(refreshView: refreshView)
    }

    private func firstSaveDestination(_ destination: URL?) async throws -> (any DocumentBacking)? {
        guard isNewStructure,let source = structure else {
            guard destination == nil else { throw WorldError.invalid("This document already has a save location. Use Export for a separate file.") }
            return nil
        }
        let file: URL
        if let destination { file = destination }
        else {
            guard let chosen = await chooseFirstSaveFile() else { throw CancellationError() }
            file = chosen
        }
        try Task.checkCancellation()
        guard !retired,structure?.file == source.file else { throw CancellationError() }
        guard file.pathExtension.lowercased() == "nbt",file.standardizedFileURL.resolvingSymlinksInPath() != source.file.standardizedFileURL.resolvingSymlinksInPath() else {
            throw WorldError.invalid("Choose a new .nbt file for this structure.")
        }
        guard !FileManager.default.fileExists(atPath: file.path) else { throw WorldError.invalid("Choose a new file for this structure") }
        return DocumentPersistence.newStructure(source,file)
    }
}
