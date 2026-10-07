import SwiftUI

@MainActor final class PlayerSession: ObservableObject {
    @Published private(set) var players: [PlayerData] = []
    @Published var chosen: String?
    @Published var text = ""
    @Published var status = ""
    @Published private(set) var busy = false
    var world: URL?
    var draft: (any HistoryStore)?
    private let worker = WorkPool(name: "Players",count: 1)
    var selected: PlayerData? { players.first { $0.id == chosen } }

    func reset() { world = nil; draft = nil; players = []; chosen = nil; text = ""; status = "" }

    func reload() async {
        guard !busy,let world else { return }
        busy = true
        defer { busy = false }
        do {
            let rows = try await worker.runCancellable { check in try PlayerStorage.list(world,check: check) }
            guard self.world == world else { return }
            players = rows
            choose(rows.first { $0.id == chosen }?.id ?? rows.first?.id)
            status = "\(rows.count) saved players"
        } catch { status = error.localizedDescription }
    }

    func choose(_ id: String?) {
        chosen = id
        text = selected.flatMap { try? SNBT.encode($0.player) } ?? ""
    }

    @discardableResult func save() async -> Bool {
        guard !busy,let player = selected,let draft else { return false }
        let source = text
        busy = true
        do {
            try await worker.run { try PlayerStorage.save(player,SNBT.decode(source),draft: draft) }
            busy = false
            await reload()
            status = "Player saved; a backup was kept"
            return true
        } catch { busy = false; status = error.localizedDescription; return false }
    }
}

struct PlayersPanel: View {
    @Bindable var session: EditorSession
    @ObservedObject var players: PlayerSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            Text("Players").font(Appearance.title)
            HStack(alignment: .top,spacing: 12) {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(players.players) { player in
                            Button { players.choose(player.id) } label: {
                                VStack(alignment: .leading,spacing: 2) {
                                    Text(player.name).font(Appearance.note).fixedSize(horizontal: false,vertical: true)
                                    Text(ObjectNames.display(player.dimension)).font(Appearance.note).foregroundStyle(Appearance.muted)
                                }.frame(maxWidth: .infinity,alignment: .leading).padding(4).background(players.chosen == player.id ? Appearance.highlight : Appearance.paper).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(width: 170)
                ScrollView {
                    if let player = players.selected {
                        VStack(alignment: .leading,spacing: 8) {
                            Text(player.name).font(Appearance.body).textSelection(.enabled)
                            Button("Open full editor") { session.openPlayerDataEditor() }
                            if let point = player.position {
                                Text(String(format: "XYZ: %.1f %.1f %.1f",point.x,point.y,point.z)).font(Appearance.note)
                                Button("Go to player") { session.goToPlayer(player) }
                            }
                            DisclosureGroup("Inventory…") {
                                InventoryGridPanel(text: $players.text,dataVersion: player.dataVersion,key: "Inventory",materials: session.editing?.exportMaterials,acceptance: "Save player to accept.")
                            }
                            NBTTreePanel(text: $players.text,expanded: true,player: true)
                            DisclosureGroup("Raw NBT…") {
                                TextEditor(text: $players.text).font(.system(size: 11,design: .monospaced)).frame(height: 160)
                            }
                            Button("Save player") { Task { await players.save() } }
                            PanelNote("Save player writes this player's data separately and keeps a backup.")
                        }
                    } else { PanelNote("No saved player data was found in this world.") }
                }.frame(maxWidth: .infinity)
            }.frame(height: 450).disabled(players.busy)
            HStack {
                Text(players.status).font(Appearance.note).fixedSize(horizontal: false,vertical: true)
                Spacer()
                Button("Reload") { Task { await players.reload() } }.disabled(players.busy)
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(16).frame(width: 600).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
            .disclosureGroupStyle(PixelDisclosureStyle()).task { await players.reload() }
    }
}
