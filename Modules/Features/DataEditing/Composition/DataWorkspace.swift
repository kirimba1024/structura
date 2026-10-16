import Editing
import DataEditing
import DataUI
import PixelUI
import Voxel
import Meshing
import Minecraft
import WorldModel
import SwiftUI

enum DataEditorTab: String,CaseIterable { case fields = "Fields",inventory = "Inventory",nbt = "NBT" }

struct DataEditorContext {
    let id = UUID()
    enum Target { case block,entities,player }
    let target: Target
    let title: String
    var playerID: String? = nil
    var focusPath: [NBTPath.Component]? = nil
    var tab: DataEditorTab = .fields
    var inventoryKey = "Inventory"
}

extension DocumentSession {
    func openDataEditor(entities: Bool = false,focusPath: [NBTPath.Component]? = nil,tab: DataEditorTab = .fields) {
        guard WorkspaceCommand.editEntities.enabled(in: self),let editing else { return }
        let creatures = editing.selectedEntity != nil || entities
        showWorkspace(.data(DataEditorContext(target: creatures ? .entities : .block,title: editing.selectionName,focusPath: focusPath,tab: tab)))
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
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    @ObservedObject var players: PlayerSession
    let context: DataEditorContext
    var embedded = false
    @State private var localTab: DataEditorTab
    private var sharedTab: Binding<DataEditorTab>?
    private var tab: Binding<DataEditorTab> { sharedTab ?? $localTab }
    @State private var sections = NBTSectionSession()
    @State private var section = ""
    @State private var inventoryKey = InventoryTab.inventory
    private enum InventoryTab: String,CaseIterable { case inventory = "Inventory",ender = "EnderItems" }
    init(session: DocumentSession,editing: EditingSession,players: PlayerSession,context: DataEditorContext,embedded: Bool = false,tab: Binding<DataEditorTab>? = nil) {
        self.session = session; self.editing = editing; self.players = players; self.context = context
        self.embedded = embedded
        _localTab = State(initialValue: context.tab)
        sharedTab = tab
        _inventoryKey = State(initialValue: context.inventoryKey == "EnderItems" ? .ender : .inventory)
    }

    var body: some View {
        VStack(spacing: 0) {
            if !embedded {
                HStack(spacing: 8) {
                    Button("Back") { session.closeDataEditor() }.frame(width: 80)
                    Text(context.title).font(Appearance.body).lineLimit(1).textSelection(.enabled)
                    Spacer(minLength: 0)
                }.padding(8).frame(height: 48)
            }
            NBTDataNavigation(tab: tab,section: $section,sections: sections.sections)
            if context.target == .player,let message = playerSaveRestriction(for: players.selected) { SaveRestrictionNotice(message: message) }
            Rectangle().fill(Appearance.muted).frame(height: 1)
            if context.target == .entities {
                Text(coordinateNote).font(Appearance.note).textSelection(.enabled).padding(.horizontal,12).frame(height: 28,alignment: .leading).frame(maxWidth: .infinity,alignment: .leading)
            }
            Group {
                switch tab.wrappedValue {
                case .fields:
                    NBTTreePanel(text: text,expanded: true,fillsSpace: true,focusPath: context.focusPath,player: context.target == .player,paths: sections.sections.first { $0.id == section }?.paths,worker: context.target == .player ? players.worker : editing.files).id(section)
                case .inventory:
                    ScrollView {
                        VStack(alignment: .leading,spacing: 8) {
                            if context.target == .player {
                                PixelPicker(title: "NBT list",selection: $inventoryKey,values: InventoryTab.allCases).frame(width: 240)
                                Text("NBT › "+inventoryKey.rawValue).font(Appearance.note).textSelection(.enabled)
                                if inventoryKey == .inventory,let equipment = sections.sections.first(where: { $0.kind == .equipment && $0.paths.contains([.key("equipment")]) }) {
                                    HStack(spacing: 8) {
                                        Button("Edit equipment") { section = equipment.id; tab.wrappedValue = .fields }
                                        PanelNote("Armor and offhand are stored in NBT › equipment.")
                                    }
                                }
                            }
                            if context.target == .player {
                                InventoryGridPanel(text: text,dataVersion: dataVersion,key: inventoryKey.rawValue,player: true,materials: editing.exportMaterials,acceptance: "Save player to accept.",copyBaseline: itemCopyBaseline,copyItem: copyItem,input: inventoryInput)
                            } else {
                                InventoryWorkspace(text: text,entities: context.target == .entities,dataVersion: dataVersion,materials: editing.exportMaterials,worker: editing.files,copyBaseline: itemCopyBaseline,copyItem: copyItem,input: inventoryInput)
                            }
                        }.frame(maxWidth: 720,alignment: .leading).frame(maxWidth: .infinity,alignment: .leading)
                    }
                case .nbt: TextEditor(text: text).font(.system(size: 14,design: .monospaced))
                }
            }.padding(12).frame(maxWidth: .infinity,maxHeight: .infinity,alignment: .topLeading)
                .disabled(busy || editing.preview != nil)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            if embedded {
                VStack(alignment: .leading,spacing: 4) {
                    actions.fixedSize(horizontal: true,vertical: false)
                    feedbackView.frame(height: 32)
                }.padding(8).frame(height: 76)
            } else {
                HStack(spacing: 8) { actions; feedbackView; Spacer(minLength: 0) }.padding(8).frame(height: 56)
            }
        }.background(Appearance.paper).frame(maxWidth: .infinity,maxHeight: .infinity)
            .task(id: text.wrappedValue) { await sections.refresh(text.wrappedValue,entities: context.target == .entities,worker: context.target == .player ? players.worker : editing.files) }
            .onChange(of: editing.documentRevision) { _,_ in
                if context.target != .player,editing.preview == nil { reload(discard: false) }
            }
            .onChange(of: editing.busy) { _,busy in
                if !busy,context.target != .player,editing.preview == nil { reload(discard: false) }
            }
    }

    private var actions: some View {
        HStack(spacing: 4) {
            if context.target == .player {
                if embedded,session.individual.context?.id == context.id {
                    Button("Update preview") { session.individual.refreshPlayer(in: session) }.disabled(busy || session.individual.busy)
                }
                Button("Save player",action: savePlayer).disabled(busy || players.chosen != context.playerID || players.selected?.canSave != true)
            } else {
                Button("Reload") { reload() }.disabled(busy || editing.preview != nil)
                Button("Preview NBT") { preview() }.disabled(busy || editing.preview != nil || text.wrappedValue.isEmpty)
                Button("Apply") { EditorCommand.apply.perform(in: session) }.disabled(busy || !EditorCommand.apply.enabled(in: session))
                Button(embedded ? "Cancel" : "Cancel preview") { EditorCommand.cancel.perform(in: session) }.disabled(busy || !EditorCommand.cancel.enabled(in: session))
                if !embedded { Button("Show in scene") { session.closeDataEditor() }.disabled(editing.preview == nil) }
            }
        }
    }

    private var feedbackView: some View {
        ScrollView { Text(context.target == .player ? players.status : feedback).font(Appearance.note).fixedSize(horizontal: false,vertical: true).frame(maxWidth: .infinity,alignment: .leading) }.frame(maxWidth: .infinity,maxHeight: 40)
    }

    private var busy: Bool { editing.busy || (context.target == .player ? players.busy || context.playerID != nil && players.chosen != context.playerID : editing.fileBusy) }
    private var dataVersion: Int { context.target == .player ? players.selected?.dataVersion ?? MinecraftTarget.dataVersion : editing.objectModel.inspectedDataVersion }
    private var inventoryInput: InventoryInputSession? {
        switch context.target {
        case .player: players.inventoryInput(for: context.playerID ?? players.chosen)
        case .block: editing.cornerA.flatMap { editing.objectModel.drafts.current(.block($0))?.inventory }
        case .entities: editing.selectionRequest.flatMap { editing.objectModel.drafts.current(.entities($0))?.inventory }
        }
    }
    var text: Binding<String> {
        switch context.target {
        case .block: return $editing[dynamicMember: \.objectModel.objectNBT]
        case .entities: return $editing[dynamicMember: \.objectModel.entitiesNBT]
        case .player:
            let id = context.playerID ?? players.chosen
            return Binding(get: { id.flatMap { players.draftText(for: $0) } ?? "" },set: { value in
                guard session.editing === editing,players.chosen == id else { return }
                players.text = value
            })
        }
    }
    private var feedback: String {
        let draft = editing.objectModel.drafts.isDirty ? "Unapplied NBT draft · Preview NBT, then Apply. " : ""
        let message = !editing.statusModel.fileMessage.isEmpty ? editing.statusModel.fileMessage : editing.previewDetail.isEmpty ? editing.statusModel.message : editing.previewDetail
        return draft+message
    }
    private var coordinateNote: String {
        let origin = editing.selection.map { "\($0.lower.x), \($0.lower.y), \($0.lower.z)" } ?? ""
        return editing.selectedEntity == nil ? "Positions are relative to selection origin (\(origin))." : "Positions use document coordinates."
    }
    private func reload(discard: Bool = true) {
        if context.target == .entities { editing.inspectEntities(reload: discard) }
        else { editing.inspectBlock(reload: discard) }
    }
    private func preview() {
        if context.target == .entities { editing.proposeEntities() }
        else { editing.proposeNBT() }
    }
    private func savePlayer() {
        guard !busy,session.editing === editing,players.chosen == context.playerID else { return }
        guard let save = session.requestPlayerSaveData() else { return }
        Task {
            await save.value
            guard embedded,session.editing === editing,session.individual.context?.id == context.id else { return }
            session.individual.refreshPlayer(in: session)
        }
    }
}
