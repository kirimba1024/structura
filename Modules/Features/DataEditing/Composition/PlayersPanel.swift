import DataEditing
import DataUI
import Document
import Editing
import MapsCore
import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldFiles

struct PlayersPanel: View {
    @Bindable var session: DocumentSession
    @ObservedObject var players: PlayerSession
    @Environment(\.dismiss) private var dismiss
    @State private var browser = ResourceBrowserSession(materials: nil, kind: "player")

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Players").font(Appearance.title)
                Spacer(minLength: 4)
                IconActionButton(
                    "xmark", title: "Close players · Esc", detail: "Close this profile list. All unsaved profile drafts and pending input are kept."
                ) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(alignment: .top, spacing: 12) {
                ResourceBrowser(
                    browser: browser, selected: players.chosen ?? "", showsHeader: false, embedded: true,
                    maximumContentHeight: 240,
                    choose: { value in
                        if case .player(let profile) = value { Task { await players.choose(profile.id) } }
                    }
                ).frame(width: 260)
                VStack(alignment: .leading, spacing: 8) {
                    PixelActionGroup {
                        IconActionButton(
                            CommandIcon.properties.symbol, title: "Player properties",
                            detail:
                                "Open this saved profile in the shared data editor. Its properties, movement, backup tools and complete typed NBT stay together.",
                            enabled: players.selected != nil
                        ) { session.openPlayerDataEditor() }.frame(width: Appearance.controlHeight)
                        IconActionButton(
                            "shippingbox", title: "Player inventory",
                            detail: "Open this profile's inventory and Ender chest in the shared data editor. Pending slot input is preserved.",
                            enabled: players.selected != nil
                        ) { session.openPlayerDataEditor(tab: .inventory) }.frame(width: Appearance.controlHeight)
                        IconActionButton(
                            CommandIcon.goTo.symbol, title: "Go to player",
                            detail: "Move the camera to this player's saved position and dimension. The saved player stays in place.",
                            enabled: players.selected?.position != nil
                        ) { if let player = players.selected { session.goToPlayer(player) } }.frame(width: Appearance.controlHeight)

                        IconActionButton(
                            EditorCommand.save.symbol, title: "Save player",
                            detail: "Validate and write only the selected profile and its pending inventory. Document edits and other profiles stay separate.",
                            disabledReason: players.saveRestriction(for: players.selected)
                        ) { session.requestPlayerSaveData() }.frame(width: Appearance.controlHeight)
                    }
                    ContentSizedScrollView(maximumHeight: 320) {
                        VStack(alignment: .leading, spacing: 8) {
                            if let player = players.selected {
                                Text(player.name).font(Appearance.body).textSelection(.enabled)
                                Text(ObjectNames.display(player.dimension)).font(Appearance.note)
                                if let point = player.position { PositionCoordinates(position: point) }
                                if let message = playerSaveRestriction(for: player) { PanelNote(message) }
                            } else {
                                PanelNote(
                                    players.profiles.isEmpty ? "No saved player data was found in this world." : "Choose a saved profile to read its data.")
                            }
                            if !players.readIssues.isEmpty { PanelNote(players.readIssues.map(\.description).joined(separator: "\n")) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.frame(maxWidth: .infinity)
            }.disabled(players.busy || session.editing?.busy == true)
            HStack {
                Text(players.status).font(Appearance.note).lineLimit(1).hoverHint(players.status)
                Spacer()
                IconActionButton(
                    CommandIcon.refresh.symbol, title: "Reload players",
                    detail: "Read this world's saved profile list again. Unsaved profile drafts and pending fields are kept.",
                    enabled: !players.busy && session.editing?.busy != true
                ) { Task { await players.reload() } }.frame(width: Appearance.controlHeight)
                IconActionButton(
                    "arrow.counterclockwise", title: "Discard drafts and reload",
                    detail: "Confirm discarding profile drafts, then read their saved values again. Document edits stay unchanged.",
                    enabled: !players.busy && session.editing?.busy != true
                ) { Task { await session.reloadPlayersDiscardingDrafts() } }.frame(width: Appearance.controlHeight)
            }.frame(height: Appearance.controlHeight)
        }.padding(16).frame(width: 600).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
            .task { await players.loadIfNeeded() }
            .onChange(of: PlayerCatalogSource.profiles(players), initial: true) { _, value in browser.profiles = value }
            .onChange(of: PlayerCatalogSource.notice(players), initial: true) { _, value in browser.profileNotice = value }
    }
}

@MainActor enum PlayerCatalogSource {
    static func profiles(_ players: PlayerSession) -> [CatalogProfile] {
        players.profiles.map { CatalogProfile(id: $0.id, name: $0.name, detail: $0.file.lastPathComponent) }
    }
    static func notice(_ players: PlayerSession) -> String? {
        if players.world == nil { return "Saved players are available in a world. Return to the world to edit a profile." }
        if players.busy, players.profiles.isEmpty { return "Reading saved profiles…" }
        return players.readIssues.isEmpty ? nil : players.readIssues.map(\.description).joined(separator: "\n")
    }
}
