import Editing
import Inspection
import PixelUI
import Voxel
import Meshing
import MapsCore
import SwiftUI

struct NearbyObjectsPanel: View {
    let session: DocumentSession
    @Bindable var editing: EditingSession
    @ObservedObject var search: ObjectSearchSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading,spacing: 10) {
            Text("Search").font(Appearance.title)
            ObjectSearchPanel(search: search,editing: editing,session: session,expanded: true,usesPicker: true)
            PanelNote("Results are ordered by distance from the camera. Double-click any result to go there.")
            HStack {
                Button("Go to nearest") {
                    if let match = search.result?.matches.first {
                        let generation = search.generation
                        Task { await session.goToSearchResult(match,editing: editing,generation: generation) }
                    }
                }.disabled(search.stale || search.result?.matches.isEmpty != false)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(16).frame(width: 480).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
            .disclosureGroupStyle(PixelDisclosureStyle())
    }
}
