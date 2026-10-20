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
    @State private var inventoryShown = false
    private var matchingPlayers: [PlayerReference] { players.profiles.filter { search.isEmpty || ($0.name+" "+$0.id).localizedCaseInsensitiveContains(search) } }

    var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            Text("Players").font(Appearance.title)
            TextField("Find a player by name or UUID",text: $search).modifier(PixelTextFieldAppearance())
            HStack(alignment: .top,spacing: 12) {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(matchingPlayers) { player in
                            Button { Task { await players.choose(player.id) } } label: {
                                VStack(alignment: .leading,spacing: 2) {
                                    Text(player.name).font(Appearance.note).fixedSize(horizontal: false,vertical: true)
                                    Text(player.id).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1)
                                }.frame(maxWidth: .infinity,alignment: .leading).padding(4).background(players.chosen == player.id ? Appearance.highlight : Appearance.paper).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(width: 170)
                ScrollView {
                    if let player = players.selected {
                        VStack(alignment: .leading,spacing: 8) {
                            Text(player.name).font(Appearance.body).textSelection(.enabled)
                            Text(ObjectNames.display(player.dimension)).font(Appearance.note)
                            HStack {
                                Button("Properties") { session.openPlayerDataEditor() }
                                Button("Inventory") { session.openPlayerDataEditor(tab: .inventory) }
                            }
                            if let point = player.position {
                                Text(String(format: "XYZ: %.1f %.1f %.1f",point.x,point.y,point.z)).font(Appearance.note)
                                Button("Go to player") { session.goToPlayer(player) }
                            }
                            PlayerSupportPanel(session: session, players: players, id: player.id)
                            DisclosureGroup("Inventory",isExpanded: $inventoryShown) {
                                InventoryGridPanel(text: $players.text,dataVersion: player.dataVersion,key: "Inventory",player: true,materials: session.editing?.exportMaterials,acceptance: "Save player to accept.",input: players.inventoryInput(for: player.id),properties: players.propertyInput(for: player.id))
                            }
                            if !inventoryShown { NBTPropertiesPanel(text: $players.text,input: players.propertyInput(for: player.id),player: true,dataVersion: player.dataVersion).frame(minHeight: 240) }
                            DisclosureGroup("Advanced fields") {
                                NBTTreePanel(text: $players.text,expanded: true,player: true,worker: players.worker)
                            }
                            DisclosureGroup("Raw NBT…") {
                                TextEditor(text: $players.text).font(.system(size: 11,design: .monospaced)).frame(height: 160)
                            }
                            if let message = playerSaveRestriction(for: player) { PanelNote(message) }
                            Button("Save player") { session.requestPlayerSaveData() }.disabled(!player.canSave)
                            PanelNote("Save player writes this player's data separately.")
                        }.id(player.id)
                    } else { PanelNote(players.profiles.isEmpty ? "No saved player data was found in this world." : "Choose a saved profile to read its data.") }
                    if !players.readIssues.isEmpty { PanelNote(players.readIssues.map(\.description).joined(separator: "\n")) }
                }.frame(maxWidth: .infinity)
            }.frame(height: 450).disabled(players.busy || session.editing?.busy == true)
            HStack {
                Text(players.status).font(Appearance.note).fixedSize(horizontal: false,vertical: true)
                Spacer()
                Button("Reload") { Task { await players.reload() } }.disabled(players.busy || session.editing?.busy == true)
                Button("Discard drafts and reload…") { Task { await session.reloadPlayersDiscardingDrafts() } }.disabled(players.busy || session.editing?.busy == true)
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(16).frame(width: 600).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
            .disclosureGroupStyle(PixelDisclosureStyle()).task { await players.loadIfNeeded() }
    }
}
