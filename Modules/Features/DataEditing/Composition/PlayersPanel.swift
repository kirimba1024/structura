import DataEditing
import DataUI
import Document
import Editing
import Foundation
import MapsCore
import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldFiles
import WorldModel

struct PlayersPanel: View {
    @Bindable var session: DocumentSession
    @ObservedObject var players: PlayerSession
    @Environment(\.dismiss) private var dismiss
    @State private var browser = ResourceBrowserSession(materials: nil, kind: "player")
    @State private var selectedID: String?
    @State private var profile: PlayerData?
    @State private var loading = false
    @State private var problem = ""

    private struct ProfileRequest: Equatable {
        let id: String?
        let scope: UUID
        let revision: UInt64
    }

    private var displayed: PlayerData? { profile?.id == selectedID ? profile : nil }

    init(session: DocumentSession, players: PlayerSession) {
        self.session = session
        self.players = players
        _selectedID = State(initialValue: players.chosen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Players").font(Appearance.title)
                Spacer(minLength: 4)
                IconActionButton(
                    "xmark", title: "Close players · Esc", detail: "Close the saved profile list."
                ) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(alignment: .top, spacing: 12) {
                ResourceBrowser(
                    browser: browser, selected: selectedID ?? "", showsHeader: false, embedded: true,
                    maximumContentHeight: 240,
                    choose: { value in
                        if case .player(let profile) = value { selectedID = profile.id }
                    }
                ).frame(width: 260)
                VStack(alignment: .leading, spacing: 8) {
                    PixelActionGroup {
                        IconActionButton(
                            CommandIcon.properties.symbol, title: "Properties",
                            detail:
                                "Open this saved profile in the shared data editor. Its properties, movement, backup tools and complete typed NBT stay together.",
                            enabled: displayed != nil && !loading
                        ) {
                            if let id = displayed?.id { Task { await session.openPlayerProperties(id) } }
                        }.frame(width: Appearance.controlHeight)
                        IconActionButton(
                            CommandIcon.goTo.symbol, title: "Go to player",
                            detail: "Move the camera to this player's saved position and dimension. The saved player stays in place.",
                            enabled: displayed?.position != nil && !loading
                        ) { if let player = displayed { session.goToPlayer(player) } }.frame(width: Appearance.controlHeight)

                        IconActionButton(
                            EditorCommand.save.symbol, title: "Save player",
                            detail: "Validate and write only the selected profile and its pending inventory. Document edits and other profiles stay separate.",
                            disabledReason: loading ? "Wait for this profile to finish loading" : players.saveRestriction(for: displayed)
                        ) { if let id = displayed?.id { session.requestPlayerSaveData(for: id) } }.frame(width: Appearance.controlHeight)
                    }
                    ContentSizedScrollView(maximumHeight: 320) {
                        VStack(alignment: .leading, spacing: 8) {
                            if let player = displayed {
                                Text(player.name).font(Appearance.body).textSelection(.enabled)
                                Text(ObjectNames.display(player.dimension)).font(Appearance.note)
                                if let point = player.position { PositionCoordinates(position: point) }
                                if let message = playerSaveRestriction(for: player) { PanelNote(message) }
                            } else if loading {
                                PanelNote("Reading the selected profile…")
                            } else if !problem.isEmpty {
                                PanelNote(problem)
                            } else {
                                PanelNote(
                                    players.profiles.isEmpty ? "No saved player data was found in this world." : "Choose a saved profile to read its data.")
                            }
                            if !players.readIssues.isEmpty {
                                PagedRows(count: players.readIssues.count, pageSize: 5, subject: "profile issues") { index in
                                    PanelNote(players.readIssues[index].description)
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.frame(maxWidth: .infinity)
            }.disabled(players.busy || session.editing?.busy == true)
            HStack {
                Text(players.status).font(Appearance.note).lineLimit(1).hoverHint(players.status)
                Spacer()
                TextActionButton(
                    "Revert player changes…",
                    detail: "Restore saved data for changed profiles after confirmation.",
                    disabledReason: players.profilesForSaveAll.isEmpty ? "There are no player changes to revert" : nil
                ) { Task { await session.revertPlayerChanges() } }
                IconActionButton(
                    CommandIcon.refresh.symbol, title: "Reload players",
                    detail: "Refresh the saved profile list and keep edits and open input."
                ) { Task { await session.reloadPlayers() } }.frame(width: Appearance.controlHeight)
            }.frame(height: Appearance.controlHeight).disabled(players.busy || session.editing?.busy == true || session.dataWork.accepting)
        }.padding(16).frame(width: 600).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
            .task { await players.loadIfNeeded() }
            .task(id: ProfileRequest(id: selectedID, scope: players.scopeID, revision: players.dataRevision)) { await inspect() }
            .onChange(of: PlayerCatalogSource.profiles(players), initial: true) { _, value in
                browser.profiles = value
                if selectedID == nil { selectedID = players.chosen ?? value.first?.id }
            }
            .onChange(of: PlayerCatalogSource.notice(players), initial: true) { _, value in browser.profileNotice = value }
    }

    private func inspect() async {
        let id = selectedID
        let scope = players.scopeID
        profile = nil
        problem = ""
        loading = false
        guard let id else { return }
        loading = true
        defer { if selectedID == id, players.scopeID == scope, !Task.isCancelled { loading = false } }
        do {
            let value = try await players.inspectProfile(id)
            guard selectedID == id, players.scopeID == scope, !Task.isCancelled else { return }
            profile = value
        } catch is CancellationError {} catch {
            guard selectedID == id, players.scopeID == scope, !Task.isCancelled else { return }
            problem = error.localizedDescription
        }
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
