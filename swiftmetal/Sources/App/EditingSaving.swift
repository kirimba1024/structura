import Foundation
import AppKit
import UniformTypeIdentifiers

extension EditingSession {
    func save() {
        guard canSaveToSource else { statusModel.fileMessage = saveRestriction ?? "World saving is unavailable"; return }
        guard !objectModel.drafts.isDirty else {
            statusModel.fileMessage = "Review \(objectModel.drafts.dirtyCount) NBT drafts before saving. Apply or discard each draft."
            reviewDrafts()
            return
        }
        fileAction("Saving…") { try await self.saveAccepted() }
    }

    func saveAccepted(refreshView: Bool = true,destination: URL? = nil) async throws {
        try validateSave()
        let target = try await firstSaveDestination(destination)
        let progress = LoadingProgress(name: "Save",step: LoadingStep(title: "Preparing save"))
        statusModel.saveProgress = progress
        do {
            let change = try await document.save(destination: target) { progress.update($0) }
            if case .structure(let source)? = await document.persistence as? DocumentPersistence {
                structure = source
                newStructureDirectory = nil
                savedStructure?(source)
            }
            await refreshStatus()
            statusModel.fileMessage = statusModel.isDirty ? "Saved; newer changes are still unsaved" : change.label
            if progress.finish(.completed) { issues?.loading(progress) }
            if refreshView {
                let changed = changed
                Task { await changed(change) }
            }
        } catch {
            if progress.finish(.failed) { issues?.loading(progress) }
            throw error
        }
    }

    func validateSave() throws {
        guard canSaveToSource else { throw WorldError.invalid(saveRestriction ?? "World saving is unavailable") }
        guard !objectModel.drafts.isDirty else { throw WorldError.invalid("Review your NBT drafts before saving. Apply or discard each draft; your text and inventory input are kept at their original targets.") }
    }

    func needsSaving() async -> Bool {
        let state = await document.status()
        return state.isDirty || objectModel.drafts.isDirty || newStructureDirectory != nil
    }

    func validateUnsavedChanges() async throws {
        if await needsSaving() { try validateSave() }
    }

    func saveUnsavedChanges(refreshView: Bool = true) async throws {
        guard await needsSaving() else { return }
        try await saveAccepted(refreshView: refreshView)
    }

    func saveCopy() {
        guard !busy,!fileBusy else { return }
        guard canSaveToSource else { statusModel.fileMessage = saveRestriction ?? "World saving is unavailable"; return }
        guard newStructureDirectory == nil else { statusModel.fileMessage = "Save this new structure before making a separate copy."; return }
        guard !objectModel.drafts.isDirty,preview == nil else { statusModel.fileMessage = "Apply or cancel your previews and apply or reload NBT drafts before saving a copy"; return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = structure.map { "Edited-"+$0.file.lastPathComponent } ?? "Edited world"
        panel.message = structure == nil ? "Save the accepted edits as a new Minecraft world folder." : "Save the edited structure as a new file, preserving its format and metadata."
        Task {
            guard !retired else { return }
            guard await dialogs.response(to: panel) == .OK,let destination = panel.url,!retired,!Task.isCancelled else { return }
            fileAction("Saving a Minecraft world copy…") {
                if let structure = self.structure {
                    let extent = await self.document.bounds ?? structure.bounds
                    let value = try await self.document.readSelection(extent)
                    try await self.files.run { try structure.saveCopy(value,to: destination,extent: extent) }
                    self.statusModel.fileMessage = "Copy saved · \(destination.lastPathComponent) · Still editing \(structure.file.lastPathComponent)"
                } else {
                    let state = try await self.document.exportState()
                    try await self.files.run { try WorldExport.saveCopy(world: state.world,to: destination,view: state.view,sources: state.sources) }
                    self.statusModel.fileMessage = "World copy saved · revision \(state.view.revision)"
                }
            }
        }
    }

    private func firstSaveDestination(_ destination: URL?) async throws -> (backing: any DocumentBacking,history: any HistoryStore)? {
        guard let directory = newStructureDirectory,let source = structure else {
            guard destination == nil else { throw WorldError.invalid("This document already has a save location. Use Save copy for a separate file.") }
            return nil
        }
        guard preview == nil else { throw WorldError.invalid("Apply or cancel the preview before saving this new structure.") }
        let file: URL
        if let destination { file = destination }
        else {
            let panel = NSSavePanel()
            panel.title = "Save new structure"
            panel.allowedContentTypes = [UTType(filenameExtension: "nbt") ?? .data]
            panel.nameFieldStringValue = "Untitled structure.nbt"
            panel.message = "Choose the file for this structure. Future Save actions will update it; Undo history is kept."
            guard await dialogs.response(to: panel) == .OK,let chosen = panel.url else { throw CancellationError() }
            file = chosen
        }
        try Task.checkCancellation()
        guard !retired,structure?.file == source.file else { throw CancellationError() }
        guard file.pathExtension.lowercased() == "nbt",file.standardizedFileURL.resolvingSymlinksInPath() != source.file.standardizedFileURL.resolvingSymlinksInPath() else {
            throw WorldError.invalid("Choose a new .nbt file for this structure.")
        }
        let history = JournalHistory(world: file,directory: directory)
        return (DocumentPersistence.newStructure(source,file),history)
    }
}
