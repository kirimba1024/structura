import Editing
import Foundation

extension DocumentSession {
    func copySelection(_ intent: CopyIntent = .copy) {
        guard canChangeEditorMode,let editing,editing.selection != nil || editing.virtualStructure != nil else { return }
        if intent == .copy { editing.copy(); return }
        endEditorMode()
        editing.choosePointerTool(.select)
        editing.copy(intent)
        let follows = editing.placement.followsCursor
        showWorkspace(.scene(intent == .move ? .select : .paint))
        editing.placement.followsCursor = follows
        revealSidePanels()
        startSelecting()
    }

    func pasteClipboard(usingOptions: Bool = false,atOriginalPosition: Bool = false) {
        guard canChangeEditorMode,let editing,editing.clipboard != nil else { return }
        if atOriginalPosition,editing.originalPasteUnavailable != nil { return }
        endEditorMode()
        showWorkspace(.scene(.paint))
        if atOriginalPosition { editing.pasteAtOriginalPosition() }
        else { editing.paste(usingOptions: usingOptions) }
        revealSidePanels()
        startSelecting()
    }

    func restoreCopiedSelection() {
        guard canChangeEditorMode,editing?.canRestoreCopiedSelection == true else { return }
        choosePointerTool(.select)
        editing?.restoreCopiedSelection()
    }

    func importClipboard(from file: URL? = nil) {
        guard canChangeEditorMode,let editing else { return }
        guard let file else {
            releaseInput()
            let navigation = workspaceRevision
            Task { [weak self] in
                guard let file = await editing.chooseFile(.importStructure),let self,self.editing === editing,
                      self.workspaceRevision == navigation,self.canChangeEditorMode else { return }
                self.importClipboard(from: file)
            }
            return
        }
        choosePointerTool(.paint)
        editing.importStructure(from: file)
    }
}
