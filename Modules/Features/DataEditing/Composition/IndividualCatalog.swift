import DataEditing
import DataUI
import Document
import SwiftUI

struct IndividualCatalog: View {
    let session: DocumentSession
    @Bindable var individual: IndividualSession
    @ObservedObject var players: PlayerSession
    @State private var browsers: [IndividualKind: ResourceBrowserSession]

    init(session: DocumentSession,individual: IndividualSession,players: PlayerSession) {
        self.session = session; self.individual = individual; self.players = players
        _browsers = State(initialValue: Dictionary(uniqueKeysWithValues: IndividualKind.allCases.map { kind in
            (kind,ResourceBrowserSession(materials: session.editing?.exportMaterials,kind: kind.resourceKind,
                accepts: { $0.id != "minecraft:player" && (kind != .entity || $0.id != "minecraft:item") }))
        }))
    }

    var body: some View {
        if let browser = browsers[individual.catalogKind] {
            ResourceBrowser(browser: browser,selected: individual.catalogKind == .player ? individual.context?.playerID ?? "" : individual.identifier,
                showsHeader: false,embedded: true,types: [.block,.entity,.item,.player],
                typeSelection: Binding(get: { ResourceCatalogKind(rawValue: individual.catalogKind.resourceKind) ?? .player },set: { value in
                    if let kind = IndividualKind.allCases.first(where: { $0.resourceKind == value.rawValue }) { individual.catalogKind = kind }
                }),customIdentifier: individual.catalogKind == .player ? nil : { individual.choose($0,kind: individual.catalogKind,in: session) },
                choose: { value in
                    switch value {
                    case .player(let profile): individual.selectPlayer(profile.id,in: session)
                    case .resource(let entry,_): individual.choose(entry.id,kind: individual.catalogKind,in: session)
                    }
                })
                .disabled(session.editing?.busy == true || session.editing?.fileBusy == true || session.editing?.preview != nil)
                .task(id: individual.catalogKind) { if individual.catalogKind == .player { await players.loadIfNeeded() } }
                .onChange(of: PlayerCatalogSource.profiles(players),initial: true) { _,value in browsers[.player]?.profiles = value }
                .onChange(of: PlayerCatalogSource.notice(players),initial: true) { _,value in browsers[.player]?.profileNotice = value }
                .id(individual.catalogKind)
        }
    }
}
