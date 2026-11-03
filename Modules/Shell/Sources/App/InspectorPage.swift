import Editing
import Foundation

enum InspectorPage: CaseIterable {
    case model, textures, info, analysis, cleanup
    @MainActor static func available(in session: DocumentSession, editing: EditingSession) -> [Self] {
        var pages: [Self] = [.model, .textures, .info]
        if editing.selectedEntity == nil, session.scenePlayer.selected == nil, editing.virtualStructure == nil {
            pages.append(.analysis)
            if session.isIsolatedWorkspace { pages.append(.cleanup) }
        }
        return pages
    }
    var symbol: String {
        switch self {
        case .model: "cube"
        case .textures: "square.grid.2x2"
        case .info: "info.circle"
        case .analysis: "chart.bar"
        case .cleanup: "wand.and.stars"
        }
    }
    var title: String {
        switch self {
        case .model: "3D preview"
        case .textures: "Original textures"
        case .info: "About this selection"
        case .analysis: "Detailed analysis"
        case .cleanup: "Structure cleanup"
        }
    }
    var detail: String {
        switch self {
        case .model: "Inspect the model. Drag to turn it; scroll or pinch to zoom. Preview controls do not change the saved object."
        case .textures: "Inspect the original texture images from the selected client and resource packs, without rendering the object from six sides."
        case .info: "Read a description, inspect appearance settings and open the Minecraft Wiki. Regions show their material counts here."
        case .analysis: "Inspect material counts, connected parts and enclosed spaces. Analysis never changes blocks."
        case .cleanup:
            "Process this isolated structure: remove unwanted parts, prepare a clean copy or reshape its occupied blocks. Review the preview before Apply."
        }
    }
}

struct SelectionInspectorTarget: Equatable {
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
        let next = toolControlsShown && selectionInspectorPage == page ? InspectorPage.model : page
        showScene(tool: .select, preservingPreview: true)
        selectionInspector = (SelectionInspectorTarget(editing: editing, player: scenePlayer.selected?.id), next)
        toolControlsShown = true
    }
}
