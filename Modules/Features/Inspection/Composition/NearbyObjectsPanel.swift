import Editing
import Inspection
import MapsCore
import Meshing
import PixelUI
import SwiftUI
import Voxel

struct NearbyObjectsPanel: View {
    let session: DocumentSession
    @Bindable var editing: EditingSession
    @ObservedObject var search: ObjectSearchSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Search").font(Appearance.title)
                Spacer(minLength: 4)
                SearchScopeActions(search: search, editing: editing)
                IconActionButton("xmark", title: "Close search · Esc", detail: "Close this search panel. The current query and results remain available.") {
                    dismiss()
                }.keyboardShortcut(.cancelAction)
            }
            ObjectSearchPanel(search: search, editing: editing, session: session, expanded: true, standalone: true)
            PanelNote("Results are ordered by distance from the camera. Double-click any result to go there.")
            PixelActionGroup {
                IconActionButton(
                    "location", title: "Go to nearest result",
                    detail: "Move the camera to the first result, ordered by distance from the camera. Document data stays unchanged.",
                    disabledReason: search.stale
                        ? "Search again for current results." : search.result?.matches.isEmpty != false ? "Find at least one matching object first." : nil
                ) {
                    if let match = search.result?.matches.first {
                        let generation = search.generation
                        Task { await session.goToSearchResult(match, editing: editing, generation: generation) }
                    }
                }
            }
        }.padding(16).frame(width: 480).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
    }
}
