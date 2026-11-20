import Assets
import DataUI
import Foundation
import Meshing
import PixelUI
import Streaming
import SwiftUI

struct WorkspaceSheetContent: View {
    let session: DocumentSession
    let sheet: WorkspaceSheet

    var body: some View {
        Group {
            switch sheet {
            case .goTo: GoToSheet(session: session)
            case .controls: ControlsSheet()
            case .issues: IssuesSheet(log: session.issues, editing: session.editing, center: TerrainCoordinator.center(at: session.camera.position))
            case .exit: ExitSheet(session: session.applicationRoot)
            case .players: PlayersPanel(session: session, players: session.players)
            case .drafts:
                if let editing = session.editing { PendingNBTDraftsPanel(session: session, drafts: editing.objectModel.drafts) }
            case .nearby:
                if let editing = session.editing { NearbyObjectsPanel(session: session, editing: editing, search: editing.search) }
            case .reference:
                if let guide = session.editing?.exportMaterials?.guide {
                    ResourceGuidePanel(
                        guide: guide, selected: session.editing?.selectedEntity?.id ?? session.editing?.selectionModel.selectionState?.name,
                        materials: session.editing?.exportMaterials, failed: { session.issues.report("Resource reference: " + $0.localizedDescription) },
                        export: session.exportTexture, openResource: session.openReferenceResource)
                }
            }
        }
        .font(Appearance.body).foregroundStyle(Appearance.ink)
        .buttonStyle(PixelButtonStyle()).toggleStyle(PixelToggleStyle()).hoverHints()
        .environment(\.openURL, OpenURLAction { url in session.openWikiURL(url) ? .handled : .systemAction })
    }
}

extension DocumentSession {
    func openReferenceResource(_ resource: WikiSchema.Resource) {
        guard canChangeEditorMode(from: .reference) else { return }
        sheet = nil
        openWiki(resource)
    }
}
