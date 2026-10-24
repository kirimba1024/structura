import DataEditing
import Editing
import DataUI
import PixelUI
import Voxel
import Meshing
import MapsCore
import Document
import WorldFiles
import SwiftUI

struct PlayersPanel: View {
    @Bindable var session: DocumentSession
    @ObservedObject var players: PlayerSession
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    private var matchingPlayers: [PlayerReference] { players.profiles.filter { search.isEmpty || ($0.name+" "+$0.id).localizedCaseInsensitiveContains(search) } }

    var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            HStack {
                Text("Players").font(Appearance.title)
                Spacer(minLength: 4)
                IconActionButton("xmark",title: "Close players · Esc",detail: "Close this profile list. All unsaved profile drafts and pending input are kept.") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            TextField("Find a player by name or UUID",text: $search).modifier(PixelTextFieldAppearance())
                .hoverHint("Find a saved player\nFilter this world's profile list by name or UUID. Searching does not change profile data.")
            HStack(alignment: .top,spacing: 12) {
                ContentSizedScrollView(maximumHeight: 320) {
                    LazyVStack(spacing: 4) {
                        ForEach(matchingPlayers) { player in
                            Button { Task { await players.choose(player.id) } } label: {
                                VStack(alignment: .leading,spacing: 2) {
                                    Text(player.name).font(Appearance.note).fixedSize(horizontal: false,vertical: true)
                                    Text(player.id).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1)
                                }.frame(maxWidth: .infinity,alignment: .leading).padding(4).background(players.chosen == player.id ? Appearance.highlight : Appearance.paper).contentShape(Rectangle())
                            }.buttonStyle(.plain).hoverHint(player.name+"\nRead this saved profile from "+player.file.lastPathComponent+". Pending input stays with its original profile.")
                        }
                    }
                }.frame(width: 170)
                VStack(alignment: .leading,spacing: 8) {
                    HStack(spacing: 4) {
                        IconActionButton("slider.horizontal.3",title: "Player properties",detail: "Open this saved profile in the shared data editor. Its properties, movement, backup tools and complete typed NBT stay together.",enabled: players.selected != nil) { session.openPlayerDataEditor() }.frame(width: Appearance.controlHeight)
                        IconActionButton("shippingbox",title: "Player inventory",detail: "Open this profile's inventory and Ender chest in the shared data editor. Pending slot input is preserved.",enabled: players.selected != nil) { session.openPlayerDataEditor(tab: .inventory) }.frame(width: Appearance.controlHeight)
                        IconActionButton("location",title: "Go to player",detail: "Move the camera to this player's saved position and dimension. The saved player stays in place.",enabled: players.selected?.position != nil) { if let player = players.selected { session.goToPlayer(player) } }.frame(width: Appearance.controlHeight)
                        Spacer(minLength: 0)
                        IconActionButton("square.and.arrow.down",title: "Save player",detail: "Validate and write only the selected profile and its pending inventory. Document edits and other profiles stay separate.",enabled: players.selected?.canSave == true,disabledReason: playerSaveRestriction(for: players.selected)) { session.requestPlayerSaveData() }.frame(width: Appearance.controlHeight)
                    }
                    ContentSizedScrollView(maximumHeight: 320) {
                        VStack(alignment: .leading,spacing: 8) {
                            if let player = players.selected {
                                Text(player.name).font(Appearance.body).textSelection(.enabled)
                                Text(ObjectNames.display(player.dimension)).font(Appearance.note)
                                if let point = player.position { PositionCoordinates(position: point) }
                                if let message = playerSaveRestriction(for: player) { PanelNote(message) }
                            } else { PanelNote(players.profiles.isEmpty ? "No saved player data was found in this world." : "Choose a saved profile to read its data.") }
                            if !players.readIssues.isEmpty { PanelNote(players.readIssues.map(\.description).joined(separator: "\n")) }
                        }.frame(maxWidth: .infinity,alignment: .leading)
                    }
                }.frame(maxWidth: .infinity)
            }.disabled(players.busy || session.editing?.busy == true)
            HStack {
                Text(players.status).font(Appearance.note).lineLimit(1).hoverHint(players.status)
                Spacer()
                IconActionButton("arrow.clockwise",title: "Reload players",detail: "Read this world's saved profile list again. Unsaved profile drafts and pending fields are kept.",enabled: !players.busy && session.editing?.busy != true) { Task { await players.reload() } }.frame(width: Appearance.controlHeight)
                IconActionButton("arrow.counterclockwise",title: "Discard drafts and reload",detail: "Confirm discarding profile drafts, then read their saved values again. Document edits stay unchanged.",enabled: !players.busy && session.editing?.busy != true) { Task { await session.reloadPlayersDiscardingDrafts() } }.frame(width: Appearance.controlHeight)
            }.frame(height: Appearance.controlHeight)
        }.padding(16).frame(width: 600).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
            .disclosureGroupStyle(PixelDisclosureStyle()).task { await players.loadIfNeeded() }
    }
}
