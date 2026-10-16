import Editing
import DataEditing
import DataUI
import PixelUI
import Voxel
import Meshing
import Minecraft
import WorldModel
import SwiftUI

enum DataEditorTab: String,CaseIterable { case properties = "Properties",fields = "Fields",inventory = "Inventory",nbt = "NBT" }

struct DataEditorContext {
    let id = UUID()
    enum Target { case block,entities,player }
    let target: Target
    let title: String
    var playerID: String? = nil
    var focusPath: [NBTPath.Component]? = nil
    var tab: DataEditorTab = .properties
    var inventoryKey = "Inventory"
}

extension DocumentSession {
    func openDataEditor(entities: Bool = false,focusPath: [NBTPath.Component]? = nil,tab: DataEditorTab = .properties) {
        guard WorkspaceCommand.editEntities.enabled(in: self),let editing else { return }
        let creatures = editing.selectedEntity != nil || entities
        showWorkspace(.data(DataEditorContext(target: creatures ? .entities : .block,title: editing.selectionName,focusPath: focusPath,tab: tab)))
        if creatures { editing.inspectEntities(reload: false) }
        else { editing.inspectBlock(reload: false) }
    }

    func openPlayerDataEditor(focusPath: [NBTPath.Component]? = nil,tab: DataEditorTab = .properties,inventoryKey: String = "Inventory") {
        guard canNavigateWorkspace,let player = players.selected,!players.busy else { return }
        showWorkspace(.data(DataEditorContext(target: .player,title: player.name,playerID: player.id,focusPath: focusPath,tab: tab,inventoryKey: inventoryKey)))
    }

    var activeDataContext: DataEditorContext? {
        if let dataEditor { return dataEditor }
        if toolWorkspace == .individual,individual.editorShown,individual.isLive(in: self) { return individual.context }
        return nil
    }

    func acceptDataEditorChanges(_ context: DataEditorContext,saving: Bool) {
        guard dataAcceptanceID == nil,activeDataContext?.id == context.id,let editing,!editing.retired else { return }
        let playerSave: Task<Void,Never>?
        if context.target == .player {
            guard players.chosen == context.playerID,let save = requestPlayerSaveData() else { return }
            playerSave = save
        } else {
            guard !editing.busy,!editing.fileBusy,editing.preview == nil else { return }
            playerSave = nil
        }
        let ticket = UUID()
        dataAcceptanceID = ticket
        dataAcceptanceTask = Task { [weak self] in
            guard let self else { return }
            defer { if dataAcceptanceID == ticket { dataAcceptanceID = nil; dataAcceptanceTask = nil } }
            if let playerSave { await playerSave.value; return }
            do {
                try await editing.acceptObjectData(entities: context.target == .entities)
                guard self.editing === editing,!editing.retired,activeDataContext?.id == context.id else { return }
                if saving { editing.save(); await editing.waitForDataChange() }
            } catch is CancellationError {}
            catch { editing.statusModel.fileMessage = error.localizedDescription; issues.report(error.localizedDescription) }
        }
    }

    func waitForDataAcceptance() async { await dataAcceptanceTask?.value }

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
        _localTab = State(initialValue: context.focusPath == nil ? context.tab : .fields)
        sharedTab = tab
        _inventoryKey = State(initialValue: context.inventoryKey == "EnderItems" ? .ender : .inventory)
    }

    var body: some View {
        VStack(spacing: 0) {
            if !embedded {
                HStack(spacing: 8) {
                    Button("Back") { session.closeDataEditor() }.frame(width: 80)
                    VStack(alignment: .leading,spacing: 2) {
                        Text(context.title).font(Appearance.body).lineLimit(1).textSelection(.enabled)
                        Text((editing.structure == nil ? "World · " : "Structure · ")+(session.documentName ?? "Untitled")).font(Appearance.note).lineLimit(1)
                    }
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
                case .properties:
                    VStack(spacing: 8) {
                    if context.target == .block,!embedded { IndividualLiveBlockPanel(editing: editing) }
                    if let input = propertyInput {
                        NBTPropertiesPanel(text: text,input: input,entities: context.target == .entities,player: context.target == .player,dataVersion: dataVersion).id(ObjectIdentifier(input))
                    } else { PanelNote("Reading object properties…") }
                    }
                case .fields:
                    NBTTreePanel(text: text,expanded: true,fillsSpace: true,focusPath: context.focusPath,player: context.target == .player,paths: sections.sections.first { $0.id == section }?.paths,worker: context.target == .player ? players.worker : editing.files).id(section)
                case .inventory:
                    ScrollView {
                        VStack(alignment: .leading,spacing: 8) {
                            if context.target == .player {
                                PixelPicker(title: "Inventory",selection: $inventoryKey,values: InventoryTab.allCases,label: { $0 == .ender ? "Ender chest" : "Inventory" }).frame(width: 240)
                                if inventoryKey == .inventory,let equipment = sections.sections.first(where: { $0.kind == .equipment && $0.paths.contains([.key("equipment")]) }) {
                                    HStack(spacing: 8) {
                                        Button("Edit equipment") { section = equipment.id; tab.wrappedValue = .fields }
                                        PanelNote("Armor and held items have their own equipment section.")
                                    }
                                }
                            }
                            if context.target == .player {
                                InventoryGridPanel(text: text,dataVersion: dataVersion,key: inventoryKey.rawValue,player: true,materials: editing.exportMaterials,acceptance: "Save player saves these items.",copyBaseline: itemCopyBaseline,copyItem: copyItem,input: inventoryInput,properties: propertyInput)
                            } else {
                                InventoryWorkspace(text: text,entities: context.target == .entities,dataVersion: dataVersion,materials: editing.exportMaterials,worker: editing.files,copyBaseline: itemCopyBaseline,copyItem: copyItem,input: inventoryInput,acceptance: "Save changes saves these items.",properties: propertyInput)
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
                Button("Save changes") { acceptChanges(saving: true) }.disabled(busy || editing.preview != nil || !editing.canSaveToSource)
                if editing.preview == nil {
                    Button("Apply changes") { acceptChanges(saving: false) }.disabled(busy || text.wrappedValue.isEmpty)
                    Menu("More") {
                        Button("Preview changes") { preview() }
                        Button("Reload saved values") { reload() }
                    }.disabled(busy)
                } else {
                    Button("Apply preview") { EditorCommand.apply.perform(in: session) }.disabled(busy || !EditorCommand.apply.enabled(in: session))
                    Button("Cancel preview") { EditorCommand.cancel.perform(in: session) }.disabled(busy || !EditorCommand.cancel.enabled(in: session))
                    if !embedded { Button("Show in scene") { session.closeDataEditor() } }
                }
            }
        }
    }

    private var feedbackView: some View {
        ScrollView { Text(context.target == .player ? players.status : feedback).font(Appearance.note).fixedSize(horizontal: false,vertical: true).frame(maxWidth: .infinity,alignment: .leading) }.frame(maxWidth: .infinity,maxHeight: 40)
    }

    private var busy: Bool { session.dataAcceptanceID != nil || editing.busy || (context.target == .player ? players.busy || context.playerID != nil && players.chosen != context.playerID : editing.fileBusy) }
    private var dataVersion: Int { context.target == .player ? players.selected?.dataVersion ?? MinecraftTarget.dataVersion : editing.objectModel.inspectedDataVersion }
    private var propertyInput: NBTPropertiesInputSession? {
        switch context.target {
        case .player: players.propertyInput(for: context.playerID ?? players.chosen)
        case .block: editing.cornerA.flatMap { editing.objectModel.drafts.current(.block($0))?.properties }
        case .entities: editing.selectionRequest.flatMap { editing.objectModel.drafts.current(.entities($0))?.properties }
        }
    }

    private func acceptChanges(saving: Bool) { session.acceptDataEditorChanges(context,saving: saving) }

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
        let draft = editing.objectModel.drafts.isDirty ? "Unsaved object changes · Save changes to finish. " : ""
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
        session.acceptDataEditorChanges(context,saving: true)
        Task {
            await session.waitForDataAcceptance()
            guard embedded,session.editing === editing,session.individual.context?.id == context.id else { return }
            session.individual.refreshPlayer(in: session)
        }
    }
}
