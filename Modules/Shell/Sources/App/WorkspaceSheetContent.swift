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
            case .findFiles: FileDiscoverySheet(session: session, kind: session.fileDiscoveryKind)
            }
        }
        .font(Appearance.body).foregroundStyle(Appearance.ink)
        .buttonStyle(PixelButtonStyle()).toggleStyle(PixelToggleStyle()).hoverHints()
        .environment(\.openURL, OpenURLAction { url in session.openWikiURL(url) ? .handled : .systemAction })
    }
}
