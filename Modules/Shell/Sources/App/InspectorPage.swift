import Editing
import Foundation
import PixelUI

enum InspectorPage: CaseIterable {
    case model, textures, info, generation, cleanup
    var isOperation: Bool { self == .generation || self == .cleanup }
    @MainActor static func available(in session: DocumentSession, editing: EditingSession) -> [Self] {
        if editing.selectedGroup != nil { return [.model, .info] }
        var pages: [Self] = [.model, .textures, .info]
        if editing.selectedEntity == nil, editing.selectedGroup == nil, session.scenePlayer.selected == nil, editing.virtualStructure == nil {
            pages.append(.generation)
            if session.isIsolatedWorkspace { pages.append(.cleanup) }
        }
        return pages
    }
    var symbol: String {
        switch self {
        case .model: CommandIcon.previewModel.symbol
        case .textures: CommandIcon.originalTextures.symbol
        case .info: CommandIcon.info.symbol
        case .generation: CommandIcon.groundDome.symbol
        case .cleanup: CommandIcon.cleanup.symbol
        }
    }
    var title: String {
        switch self {
        case .model: "3D preview"
        case .textures: "Original textures"
        case .info: "About this selection"
        case .generation: "Ground and dome"
        case .cleanup: "Structure cleanup"
        }
    }
    var detail: String {
        switch self {
        case .model: "Inspect the model. Drag to turn it; scroll or pinch to zoom. Preview controls do not change the saved object."
        case .textures: "Inspect the original texture images from the selected client and resource packs, without rendering the object from six sides."
        case .info: "Read this selection’s current data, material counts and analysis. Open Wiki for information about its type."
        case .generation: "Choose ground or a dome, set its parameters and review the generated result before Apply."
        case .cleanup:
            "Process this isolated structure: remove unwanted parts, prepare a clean copy or reshape its occupied blocks. Review the preview before Apply."
        }
    }
}

struct SelectionInspectorTarget: Hashable {
    let editor: ObjectIdentifier
    let version: UInt64
    let virtual: UUID?
    let player: String?

    @MainActor init(editing: EditingSession, player: String?) {
        editor = ObjectIdentifier(editing)
        version = editing.selectionModel.targetVersion
        virtual = editing.virtualStructure?.id
        self.player = player
    }
}

extension DocumentSession {
    var selectionInspectorPage: InspectorPage {
        guard let selectionInspector, let editing,
            selectionInspector.target == SelectionInspectorTarget(editing: editing, player: scenePlayer.selected?.id)
        else { return .model }
        return selectionInspector.page
    }

    func openSelectionInspector(_ page: InspectorPage) {
        guard canChangeEditorMode, let editing, InspectorPage.available(in: self, editing: editing).contains(page) else { return }
        if page.isOperation {
            let section: ToolSection = page == .generation ? .generation : .cleanup
            if toolWorkspace == section { closeTools() } else { openTools(section) }
            return
        }
        let next = selectionInspectorPage == page ? InspectorPage.model : page
        selectionInspector = (SelectionInspectorTarget(editing: editing, player: scenePlayer.selected?.id), next)
    }

    func activateSelectionInformation(_ target: SelectionInspectorTarget, frame: Bool = false) {
        guard canChangeEditorMode, let editing, target == SelectionInspectorTarget(editing: editing, player: scenePlayer.selected?.id),
            WorkspaceSelectionOverlay.hasSelection(in: self, editing: editing)
        else { return }
        if frame { frameSelection() } else { selectionInspector = (target, .info) }
    }

    func closeSelectionInspector() { selectionInspector = nil }
}
