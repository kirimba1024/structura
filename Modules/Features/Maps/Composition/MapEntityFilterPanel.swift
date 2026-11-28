import DataUI
import Document
import Maps
import PixelUI
import SwiftUI

struct MapEntityFilterPanel: View {
    @Bindable var session: DocumentSession
    @State private var browser: ResourceBrowserSession
    @State private var choosing = false
    private var maps: MapSession { session.maps }

    init(session: DocumentSession) {
        self.session = session
        _browser = State(initialValue: ResourceBrowserSession(materials: session.editing?.exportMaterials, kind: "entity"))
    }

    var body: some View {
        HStack(alignment: .top, spacing: Appearance.grid) {
            IconActionButton(
                CommandIcon.add.symbol, title: "Add map filter",
                detail: "Choose an entity type to add immediately. The map shows any listed type. An empty list shows every type.",
                selected: !maps.entityFilter.isAll
            ) {
                browser = ResourceBrowserSession(materials: session.editing?.exportMaterials, kind: "entity")
                choosing = true
            }
            .hintPopover(isPresented: $choosing, arrowEdge: .bottom) {
                ResourceBrowser(browser: browser, selected: "", customIdentifier: add) { add($0.identifier) }
            }
            if !maps.entityFilter.isAll {
                ContentSizedScrollView(maximumHeight: 124) {
                    VStack(spacing: Appearance.grid) {
                        ForEach(maps.entityFilter.identifiers, id: \.self) { identifier in
                            HStack(spacing: Appearance.grid) {
                                ResourceIcon(identifier, kind: "entity", materials: session.editing?.exportMaterials, side: 20)
                                Text(ObjectNames.display(identifier)).lineLimit(1).truncationMode(.tail)
                                Spacer(minLength: 0)
                                IconActionButton(
                                    CommandIcon.remove.symbol, title: "Remove " + ObjectNames.display(identifier),
                                    detail: "Remove this type from the map filter. Removing the last type shows everything."
                                ) { maps.entityFilter.remove(identifier) }
                            }.hoverHint(identifier)
                        }
                    }
                }.frame(width: 188)
            }
        }.padding(Appearance.grid).background(Appearance.paper).border(Appearance.muted).font(Appearance.body).foregroundStyle(Appearance.ink)
    }

    private func add(_ identifier: String) {
        maps.entityFilter.add(identifier)
        if !maps.entityFilter.isAll { maps.creatures = .icons }
        choosing = false
    }
}
