import DataEditing
import DataUI
import Editing
import Meshing
import PixelUI
import SwiftUI
import WorldModel

struct EditingPanel: View {
    @Bindable var editing: EditingSession
    let session: DocumentSession

    var section: ToolSection = .blocks

    var body: some View {
        Group {
            if section == .blocks {
                ReplaceSelectionPanel(session: session, editing: editing)
            } else if section == .selection {
                SelectionToolsPanel(editing: editing)
            } else if section == .generation {
                StructureGenerationPanel(editing: editing)
            } else if section.isStructureTask {
                SelectionEditor(editing: editing, session: session, section: section)
            } else if section == .history {
                HistoryPanel(editing: editing, frame: { session.frameHistory($0) })
            }
        }.font(Appearance.body).frame(maxWidth: .infinity, alignment: .leading).padding(8)
            .background(Appearance.paper)
    }

}
