import Editing
import Foundation
import WorldFiles
import WorldModel

extension DocumentSession {
    var showsApplyControls: Bool {
        guard let editing else { return false }
        return !editing.brushModel.applyImmediately || editing.preview != nil || editing.preparingGeneration
            || activeDataContext != nil || entityTransform.hasPlayerPreview
    }
    func copySelection(_ intent: CopyIntent = .copy) {
        guard canChangeEditorMode, let editing, editing.selection != nil || editing.virtualStructure != nil else { return }
        if intent == .copy {
            editing.copy()
            return
        }
        endEditorMode()
        editing.choosePointerTool(.select)
        editing.copy(intent)
        let follows = editing.placement.followsCursor
        showScene(tool: .select)
        editing.placement.followsCursor = follows
        revealSidePanels()
        startSelecting()
    }

    func pasteClipboard(atOriginalPosition: Bool = false) {
        guard canChangeEditorMode, let editing, let clipboard = availableClipboard else { return }
        if atOriginalPosition, originalClipboardPasteUnavailable != nil { return }
        do {
            let incoming = clipboardToAdopt.map { (value: $0.value, anchor: $0.anchor) }
            guard let paste = try editing.prepareClipboardPaste(atOriginalPosition: atOriginalPosition, incoming: incoming),
                beginPaintPlacement(.init(clipboard: clipboard), showsCatalog: false)
            else { return }
            adoptClipboard()
            editing.installPaste(paste)
        } catch {
            editing.fail(error, "Paste")
        }
    }

    func placeCopy(_ value: BlockClipboard, blocks: Bool, creatures: Bool, anchor: BlockPosition = .zero) throws {
        if commandContext == .jigsaw { throw WorldError.invalid("Jigsaw is view only") }
        let stamp = try StampPlacement.prepareCopy(value, blocks: blocks, creatures: creatures, anchor: anchor)
        try placeCopy(stamp, blocks: blocks, creatures: creatures)
    }

    func placeCopy(_ stamp: StampPlacement, blocks: Bool, creatures: Bool) throws {
        guard let editing, beginPaintPlacement(.init(clipboard: stamp.clipboard), showsCatalog: false) else {
            throw WorldError.invalid("Wait for the current edit or file operation to finish")
        }
        editing.installStamp(stamp, blocks: blocks, creatures: creatures)
    }

    func restoreCopiedSelection() {
        guard canChangeEditorMode, canRestoreCopiedSelection else { return }
        choosePointerTool(.select)
        editing?.restoreCopiedSelection()
    }

    func pasteStructure(from file: URL? = nil, saved: FragmentItem? = nil, accepting: @escaping @MainActor () -> Bool = { true }) {
        guard !closing, commandContext != .jigsaw, canNavigateWorkspace, sheet == nil, !exit.busy,
            let editing, !editing.busy, !editing.fileBusy
        else { return }
        let navigation = workspaceRevision
        let input = sceneInputRevision
        let clipboard = application.clipboard?.id
        editing.pasteStructure(from: file, saved: saved) { [weak self, weak editing] value in
            guard let self, let editing, self.editing === editing, self.workspaceRevision == navigation,
                self.sceneInputRevision == input, self.application.clipboard?.id == clipboard,
                self.editorModeUnavailable(closingStructureCollection: true) == nil, accepting()
            else { return false }
            self.workshop.collectionShown = false
            self.palettePlacement.cancel()
            return self.beginPaintPlacement(.init(clipboard: value), showsCatalog: false)
        }
    }
}
