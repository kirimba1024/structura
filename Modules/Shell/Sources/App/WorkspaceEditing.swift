import Editing
import Foundation
import WorldModel

extension DocumentSession {
    func copySelection(_ intent: CopyIntent = .copy) {
        guard canChangeEditorMode, let editing, editing.selection != nil || editing.virtualStructure != nil else { return }
        if intent == .copy {
            editing.copy()
            return
        }
        let tab =
            editing.virtualStructure.map { ScenePaletteTab(clipboard: $0.value) } ?? editing.selectedEntity.map { ScenePaletteTab(entity: $0.id) } ?? .blocks
        endEditorMode()
        editing.choosePointerTool(.select)
        editing.copy(intent)
        let follows = editing.placement.followsCursor
        if intent != .move { paletteTab = tab }
        showScene(tool: intent == .move ? .select : .paint)
        editing.placement.followsCursor = follows
        revealSidePanels()
        startSelecting()
    }

    func pasteClipboard(usingOptions: Bool = false, atOriginalPosition: Bool = false) {
        guard canChangeEditorMode, let editing, let clipboard = availableClipboard else { return }
        if atOriginalPosition, originalClipboardPasteUnavailable != nil { return }
        adoptClipboard()
        guard beginPaintPlacement(.init(clipboard: clipboard)) else { return }
        if atOriginalPosition {
            editing.pasteAtOriginalPosition()
        } else {
            if !usingOptions { editing.pasteOptions = PasteOptions() }
            editing.paste(stamping: !usingOptions, usingOptions: usingOptions)
        }
        revealSidePanels()
        startSelecting()
    }

    func placeCopy(_ value: BlockClipboard, blocks: Bool, creatures: Bool, anchor: BlockPosition = .zero) throws {
        if commandContext == .jigsaw { throw WorldError.invalid("Jigsaw is view only") }
        guard let editing, beginPaintPlacement(.init(clipboard: value)) else {
            throw WorldError.invalid("Wait for the current edit or file operation to finish")
        }
        try editing.placeCopy(value, blocks: blocks, creatures: creatures, anchor: anchor, stamping: true)
    }

    func restoreCopiedSelection() {
        guard canChangeEditorMode, canRestoreCopiedSelection else { return }
        choosePointerTool(.select)
        editing?.restoreCopiedSelection()
    }

    func importClipboard(from file: URL? = nil) {
        guard canChangeEditorMode, let editing else { return }
        guard let file else {
            releaseInput(preservingPreview: true)
            let navigation = workspaceRevision
            let input = sceneInputRevision
            Task { [weak self] in
                guard let file = await editing.chooseFile(.importStructure), let self, self.editing === editing,
                    self.workspaceRevision == navigation, self.sceneInputRevision == input, self.canChangeEditorMode
                else { return }
                self.importClipboard(from: file)
            }
            return
        }
        palettePlacement.cancel()
        releaseInput(preservingPreview: true)
        let navigation = workspaceRevision
        let input = sceneInputRevision
        editing.importStructure(
            from: file,
            acceptPlacement: { [weak self] value in
                guard let self, self.editing === editing, self.workspaceRevision == navigation, self.sceneInputRevision == input, self.canChangeEditorMode
                else { return false }
                return self.beginPaintPlacement(.init(clipboard: value))
            })
    }
}
