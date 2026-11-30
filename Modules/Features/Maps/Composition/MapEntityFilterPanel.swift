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
    }

    @MainActor static func activeFilters(in session: DocumentSession) -> some View {
        ContentSizedScrollView(maximumHeight: 124) {
            VStack(spacing: Appearance.grid) {
                let identifiers = session.maps.entityFilter.identifiers
                PagedRows(count: identifiers.count, pageSize: 3, subject: "entity types") { index in
                    let identifier = identifiers[index]
                    HStack(spacing: Appearance.grid) {
                        ResourceIcon(identifier, kind: "entity", materials: session.editing?.exportMaterials, side: 20)
                        Text(ObjectNames.display(identifier)).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 0)
                        IconActionButton(
                            CommandIcon.remove.symbol, title: "Remove " + ObjectNames.display(identifier),
                            detail: "Remove this type from the map filter. Removing the last type shows everything."
                        ) { session.maps.entityFilter.remove(identifier) }
                    }.hoverHint(identifier)
                }
            }
        }.frame(width: 188).padding(Appearance.grid)
            .background(Appearance.paper, in: RoundedRectangle(cornerRadius: Appearance.cornerRadius))
    }

    func add(_ identifier: String) {
        maps.entityFilter.add(identifier)
        choosing = false
    }
}
