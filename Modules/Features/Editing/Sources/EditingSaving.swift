import Analysis
import PixelUI
import DataEditing
import DataUI
import Diagnostics
import Voxel
import Meshing
import MapsCore
import Document
import WorldFiles
import Concurrency
import WorldModel
import Foundation
import AppKit
import UniformTypeIdentifiers

extension EditingSession {
    package func save() {
        guard canSaveToSource else { statusModel.fileMessage = saveRestriction ?? "World saving is unavailable"; return }
        guard !objectModel.drafts.isDirty else {
            statusModel.fileMessage = "Review \(objectModel.drafts.dirtyCount) NBT drafts before saving. Apply or discard each draft."
            reviewDrafts()
            return
        }
        fileAction("Saving…") { try await self.saveAccepted() }
    }

    package func saveAccepted(refreshView: Bool = true,destination: URL? = nil) async throws {
        try validateSave()
        let target = try await firstSaveDestination(destination)
        operations.beginSave()
        defer { operations.finishSave() }
        let progress = LoadingProgress(name: "Save",step: LoadingStep(title: "Preparing save"))
        statusModel.saveProgress = progress
        do {
            let change = try await document.save(destination: target) { progress.update($0) }
            if case .structure(let source)? = await document.persistence as? DocumentPersistence {
                structure = source
                isNewStructure = false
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
            await refreshStatus()
            if progress.finish(.failed) { issues?.loading(progress) }
            throw error
        }
    }

    package func validateSave() throws {
        guard canSaveToSource else { throw WorldError.invalid(saveRestriction ?? "World saving is unavailable") }
        guard !objectModel.drafts.isDirty else { throw WorldError.invalid("Review your NBT drafts before saving. Apply or discard each draft; your text and inventory input are kept at their original targets.") }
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
        guard preview == nil else { throw WorldError.invalid("Apply or cancel the preview before saving this new structure.") }
        let file: URL
        if let destination { file = destination }
        else {
            let panel = NSSavePanel()
            panel.title = "Save new structure"
            panel.allowedContentTypes = [UTType(filenameExtension: "nbt") ?? .data]
            panel.nameFieldStringValue = "Untitled structure.nbt"
            panel.message = "Choose the file for this structure. Future Save actions will update it. Undo history stays in this session."
            guard await dialogs?.response(to: panel) == .OK,let chosen = panel.url else { throw CancellationError() }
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
