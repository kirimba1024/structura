import SwiftUI

enum ToolSection: String,CaseIterable { case blocks = "Blocks",objects = "Objects",history = "History",files = "Files",structure = "Structure",diagnostics = "World diagnostics" }

extension EditorSession {
    func openTools(_ section: ToolSection) {
        showWorkspace(.tools(section))
    }

    func closeTools() { showWorkspace(.scene) }
}

struct ToolWorkspace: View {
    @Bindable var session: EditorSession
    @Bindable var editing: EditingSession
    let section: ToolSection

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("Back") { session.closeTools() }.frame(width: 80)
                Text(section.rawValue).font(Appearance.title)
                Spacer()
                Toggle("Apply immediately",isOn: $editing[dynamicMember: \.brushModel.applyImmediately]).disabled(editing.busy || editing.brushModel.strokeActive)
            }.padding(8).frame(height: 48)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            if section == .structure {
                GeometryReader { geometry in
                    ProjectionPanel(projections: editing.projections,session: session,panelWidth: geometry.size.width,previewHeight: max(1,geometry.size.height-(ProjectionPanel.height-200)))
                }
            } else if section == .diagnostics { ScrollView { CrashReportPanel(session: session,editing: editing) } }
            else { ScrollView {
                EditingPanel(editing: editing,session: session,section: section)
                    .frame(maxWidth: section == .objects || section == .history ? 1100 : 640,alignment: .leading)
                    .frame(maxWidth: .infinity,alignment: .leading)
            } }
            HStack {
                ActionBar(editing: editing,session: session).padding(8)
                Button("Show preview in scene") { session.closeTools() }.disabled(editing.preview == nil)
                Spacer()
            }.frame(height: Appearance.dockHeight)
        }.background(Appearance.paper).frame(maxWidth: .infinity,maxHeight: .infinity)
    }
}
