import SwiftUI

enum DataEditorTab: String,CaseIterable { case fields = "Fields",inventory = "Inventory",nbt = "NBT" }

struct DataEditorContext {
    enum Target { case block,entities,player }
    let target: Target
    let title: String
    var playerID: String? = nil
    var focusPath: [NBTPath.Component]? = nil
    var tab: DataEditorTab = .fields
    var inventoryKey = "Inventory"
}

extension EditorSession {
    func openDataEditor(entities: Bool = false,focusPath: [NBTPath.Component]? = nil) {
        guard WorkspaceCommand.editEntities.enabled(in: self),let editing else { return }
        let creatures = editing.selectedEntity != nil || entities
        showWorkspace(.data(DataEditorContext(target: creatures ? .entities : .block,title: editing.selectionName,focusPath: focusPath)))
        if creatures { editing.inspectEntities(reload: false) }
        else { editing.inspectBlock(reload: false) }
    }

    func openPlayerDataEditor(focusPath: [NBTPath.Component]? = nil,tab: DataEditorTab = .fields,inventoryKey: String = "Inventory") {
        guard canNavigateWorkspace,let player = players.selected,!players.busy else { return }
        showWorkspace(.data(DataEditorContext(target: .player,title: player.name,playerID: player.id,focusPath: focusPath,tab: tab,inventoryKey: inventoryKey)))
    }

    func closeDataEditor() {
        guard canNavigateWorkspace else { return }
        if editing?.busy == true { editing?.cancel() }
        showWorkspace(.scene)
    }
}

struct DataWorkspace: View {
    @Bindable var session: EditorSession
    @Bindable var editing: EditingSession
    @ObservedObject var players: PlayerSession
    let context: DataEditorContext
    @State private var tab: DataEditorTab
    @State private var inventoryKey = InventoryTab.inventory
    private enum InventoryTab: String,CaseIterable { case inventory = "Inventory",ender = "EnderItems" }
    init(session: EditorSession,editing: EditingSession,players: PlayerSession,context: DataEditorContext) {
        self.session = session; self.editing = editing; self.players = players; self.context = context
        _tab = State(initialValue: context.tab)
        _inventoryKey = State(initialValue: context.inventoryKey == "EnderItems" ? .ender : .inventory)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("Back") { session.closeDataEditor() }.frame(width: 80)
                Text(context.title).font(Appearance.body).lineLimit(1).textSelection(.enabled)
                Spacer(minLength: 8)
                ForEach(DataEditorTab.allCases,id: \.self) { choice in
                    Button(choice.rawValue) { tab = choice }.buttonStyle(PixelButtonStyle(selected: tab == choice))
                }
            }.padding(8).frame(height: 48)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            Group {
                switch tab {
                case .fields: NBTTreePanel(text: text,expanded: true,fillsSpace: true,focusPath: context.focusPath,player: context.target == .player)
                case .inventory:
                    ScrollView {
                        VStack(alignment: .leading,spacing: 8) {
                            if context.target == .player {
                                PixelPicker(title: "Inventory",selection: $inventoryKey,values: InventoryTab.allCases).frame(width: 220)
                            }
                            InventoryGridPanel(text: inventoryText,dataVersion: dataVersion,key: context.target == .player ? inventoryKey.rawValue : "Items",materials: editing.exportMaterials,
                                acceptance: context.target == .player ? "Save player to accept." : "Preview NBT, then Apply to accept.")
                        }.frame(maxWidth: 720,alignment: .leading).frame(maxWidth: .infinity,alignment: .leading)
                    }
                case .nbt: TextEditor(text: text).font(.system(size: 14,design: .monospaced))
                }
            }.padding(12).frame(maxWidth: .infinity,maxHeight: .infinity,alignment: .topLeading)
                .disabled(busy || editing.preview != nil)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            HStack(spacing: 8) {
                if context.target == .player {
                    Button("Save player") { Task { await players.save() } }.disabled(busy || players.chosen != context.playerID)
                    Text(players.status).font(Appearance.note).lineLimit(2)
                } else {
                    Button("Reload") { reload() }.disabled(busy || editing.preview != nil)
                    Button("Preview NBT") { preview() }.disabled(busy || editing.preview != nil || text.wrappedValue.isEmpty)
                    Button("Apply") { EditorCommand.apply.perform(in: editing) }.disabled(busy || !EditorCommand.apply.enabled(in: editing))
                    Button("Cancel preview") { EditorCommand.cancel.perform(in: editing) }.disabled(busy || !EditorCommand.cancel.enabled(in: editing))
                    Button("Show in scene") { session.closeDataEditor() }.disabled(editing.preview == nil)
                    Text(editing.previewDetail.isEmpty ? editing.statusModel.message : editing.previewDetail).font(Appearance.note).lineLimit(2)
                }
                Spacer(minLength: 0)
            }.padding(8).frame(height: 56)
        }.background(Appearance.paper).frame(maxWidth: .infinity,maxHeight: .infinity)
            .onChange(of: editing.documentRevision) { _,_ in
                if context.target != .player,editing.preview == nil { reload() }
            }
    }

    private var busy: Bool { context.target == .player ? players.busy : editing.busy || editing.fileBusy }
    private var dataVersion: Int { context.target == .player ? players.selected?.dataVersion ?? 3955 : editing.objectModel.inspectedDataVersion }
    private var text: Binding<String> {
        switch context.target {
        case .block: return $editing[dynamicMember: \.objectModel.objectNBT]
        case .entities: return $editing[dynamicMember: \.objectModel.entitiesNBT]
        case .player: return $players.text
        }
    }
    private var inventoryText: Binding<String> {
        guard context.target == .entities else { return text }
        let path = NBTPath(components: [.key("Entities"),.index(0)])
        return Binding(get: {
            guard let root = try? SNBT.decode(editing.objectModel.entitiesNBT),let entity = path.value(in: root) else { return "{}" }
            return (try? SNBT.encode(entity)) ?? "{}"
        },set: { value in
            do {
                let root = try SNBT.decode(editing.objectModel.entitiesNBT)
                editing.objectModel.entitiesNBT = try SNBT.encode(path.replacing(in: root,with: SNBT.decode(value)))
            } catch { editing.statusModel.fileMessage = error.localizedDescription }
        })
    }
    private func reload() {
        if context.target == .entities { editing.inspectEntities() }
        else { editing.inspectBlock() }
    }
    private func preview() {
        if context.target == .entities { editing.proposeEntities() }
        else { editing.proposeNBT() }
    }
}
