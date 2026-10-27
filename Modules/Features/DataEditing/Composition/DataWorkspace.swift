import Editing
import DataEditing
import DataUI
import PixelUI
import Voxel
import Meshing
import Minecraft
import WorldModel
import SwiftUI

enum DataEditorTab: String,CaseIterable { case properties = "Properties",inventory = "Inventory",fields = "Fields",nbt = "NBT" }

struct DataEditorContext {
    let id = UUID()
    enum Target { case block,entities,player }
    let target: Target
    let title: String
    var playerID: String? = nil
    var focusPath: [NBTPath.Component]? = nil
    var tab: DataEditorTab = .properties
    var inventoryKey = "Inventory"

    @MainActor func identity(in session: DocumentSession) -> SelectionIdentity {
        if target == .player {
            let name = session.players.selected.flatMap { $0.id == playerID ? $0.name : nil } ?? title
            return SelectionIdentity(title: name,kind: "Player",detail: "A saved player profile. Save player writes this profile, including its inventory and equipment.")
        }
        guard let editing = session.editing else { return SelectionIdentity(title: title,kind: "Object",detail: "This object's saved data.") }
        if target == .entities {
            if editing.selectedEntity != nil,let identity = editing.selectionIdentity { return identity }
            return SelectionIdentity(title: "Entities in selection",kind: "Entity group",detail: "Edit the entities inside the selected region, including items and effects. Terrain blocks stay unchanged.")
        }
        guard let point = editing.cornerA else { return SelectionIdentity(title: title,kind: "Block",detail: "The block's saved properties and NBT data.") }
        let inspected = editing.blockInspection?.point == point && editing.blockInspection?.revision == editing.documentRevision
        let state = inspected ? try? BlockState(identifier: editing.objectModel.inspectedState) : editing.selectionModel.selectionState
        let identity = editing.blockIdentity(state: state,at: point,unavailable: editing.selectionModel.informationUnavailable || !inspected && !editing.busy)
        if (editing.selection?.volume ?? 0) > 1 {
            return SelectionIdentity(title: identity.title,kind: "Corner A block",detail: "Only the block at X \(point.x), Y \(point.y), Z \(point.z) is edited here. Other blocks in the region stay unchanged.")
        }
        return SelectionIdentity(title: identity.title,kind: identity.kind,detail: "X \(point.x) · Y \(point.y) · Z \(point.z)\n"+identity.detail)
    }

    @MainActor func source(in session: DocumentSession) -> String {
        if target == .player { return "World · "+(session.players.world?.lastPathComponent ?? "Untitled")+" · Profile "+(playerID ?? title) }
        return session.documentContextTitle
    }

    @MainActor func draft(in editing: EditingSession) -> NBTDraftSession.Draft? {
        switch target {
        case .block: editing.cornerA.flatMap { editing.objectModel.drafts.current(.block($0)) }
        case .entities: editing.selectionRequest.flatMap { editing.objectModel.drafts.current(.entities($0)) }
        case .player: nil
        }
    }
}

extension DocumentSession {
    func openDataEditor(entities: Bool = false,focusPath: [NBTPath.Component]? = nil,tab: DataEditorTab = .properties) {
        guard WorkspaceCommand.editEntities.enabled(in: self),let editing else { return }
        let creatures = editing.selectedEntity != nil || entities
        showWorkspace(.data(DataEditorContext(target: creatures ? .entities : .block,title: editing.selectionIdentity?.title ?? editing.selectionName,focusPath: focusPath,tab: tab)))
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

    func applyDataEditorChanges(_ context: DataEditorContext) {
        guard dataAcceptanceID == nil,activeDataContext?.id == context.id,context.target != .player,let editing,
              !editing.retired,!editing.busy,!editing.fileBusy,editing.preview == nil else { return }
        let ticket = UUID()
        dataAcceptanceID = ticket
        dataAcceptanceTask = Task { [weak self] in
            guard let self else { return }
            defer { if dataAcceptanceID == ticket { dataAcceptanceID = nil; dataAcceptanceTask = nil } }
            guard self.editing === editing,!closing,activeDataContext?.id == context.id else { return }
            do {
                try await editing.acceptObjectData(entities: context.target == .entities)
            } catch is CancellationError {}
            catch { editing.statusModel.showDataError(error.localizedDescription); issues.report(error.localizedDescription) }
        }
    }

    func waitForDataAcceptance() async { await dataAcceptanceTask?.value }

    func previewDataRemoval(_ context: DataEditorContext) {
        guard canNavigateWorkspace,sheet == nil,activeDataContext?.id == context.id,context.target != .player,dataAcceptanceID == nil,
              let editing,!editing.retired,!editing.busy,!editing.fileBusy,editing.preview == nil else { return }
        if context.target == .entities { editing.proposeEntities(remove: true) }
        else { editing.proposeNBT(remove: true) }
    }

    func rejectDataEditorChanges(_ context: DataEditorContext) {
        guard dataAcceptanceID == nil,activeDataContext?.id == context.id,context.target != .player,let editing,!editing.retired else { return }
        let ticket = UUID(),navigation = workspaceRevision,draft = context.draft(in: editing)
        dataAcceptanceID = ticket
        dataAcceptanceTask = Task { [weak self] in
            guard let self else { return }
            defer { if dataAcceptanceID == ticket { dataAcceptanceID = nil; dataAcceptanceTask = nil } }
            guard dataAcceptanceID == ticket,!Task.isCancelled,self.editing === editing,!editing.retired,!closing,
                  workspaceRevision == navigation,activeDataContext?.id == context.id else { return }
            editing.cancel()
            await editing.waitForDataChange()
            guard dataAcceptanceID == ticket,!Task.isCancelled,self.editing === editing,!closing,!editing.busy,
                  workspaceRevision == navigation,activeDataContext?.id == context.id else { return }
            if let draft {
                guard let current = context.draft(in: editing),current.id == draft.id else { return }
                if current.isDirty,!editing.objectModel.drafts.discard(draft) {
                    let message = "New input arrived. Review it and choose Reject again."
                    editing.statusModel.showDataError(message); issues.report(message)
                    return
                }
            } else if context.draft(in: editing) != nil { return }
            if editing.preview != nil { editing.cancel() }
            editing.statusModel.clearDataError()
            if context.target == .entities { editing.inspectEntities(reload: true) }
            else { editing.inspectBlock(reload: true) }
            await editing.waitForDataChange()
        }
    }

    func closeDataEditor() {
        guard canNavigateWorkspace else { return }
        if editing?.busy == true { editing?.cancel() }
        showScene()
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
    private struct PreviewRequest: Equatable { let revision: UInt64; let ready: Bool }
    @State private var inventoryKey = InventoryTab.inventory
    @State private var expanded = false
    @State private var headerHeight: CGFloat = 88
    @State private var refreshedRevision: UInt64
    private enum InventoryTab: String,CaseIterable { case inventory = "Inventory",ender = "EnderItems" }
    init(session: DocumentSession,editing: EditingSession,players: PlayerSession,context: DataEditorContext,embedded: Bool = false,tab: Binding<DataEditorTab>? = nil) {
        self.session = session; self.editing = editing; self.players = players; self.context = context
        self.embedded = embedded
        _localTab = State(initialValue: context.focusPath == nil ? context.tab : .fields)
        sharedTab = tab
        _inventoryKey = State(initialValue: context.inventoryKey == "EnderItems" ? .ender : .inventory)
        _refreshedRevision = State(initialValue: editing.documentRevision)
    }

    var body: some View {
        Group {
            if embedded {
                panel(maximumHeight: nil)
            } else {
                GeometryReader { geometry in
                    let large = expanded && (tab.wrappedValue == .fields || tab.wrappedValue == .nbt)
                    let width = min(max(1, geometry.size.width - 24), large ? geometry.size.width : tab.wrappedValue == .properties ? 512 : 640)
                    let availableHeight = max(1, geometry.size.height - 24 - headerHeight - 82)
                    let maximumHeight = !large && (tab.wrappedValue == .fields || tab.wrappedValue == .nbt) ? min(360, availableHeight) : availableHeight
                    panel(maximumHeight: maximumHeight)
                        .frame(width: width)
                        .fixedSize(horizontal: false, vertical: true)
                        .border(Appearance.muted, width: 1)
                        .compositingGroup()
                        .shadow(color: .black.opacity(0.2), radius: 8, x: 0, y: 4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(12)
                }
            }
        }.task(id: PreviewRequest(revision: editing.objectModel.drafts.revision,ready: !busy)) {
            let requested = text.wrappedValue
            if context.target == .player {
                await sections.refresh(requested,entities: false,worker: players.worker)
                return
            }
            guard session.activeDataContext?.id == context.id,!busy else { return }
            if editing.preview != nil,editing.canApplyPreview { return }
            if editing.preview != nil { editing.cancel() }
            guard context.draft(in: editing)?.isDirty == true else { return }
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            guard !Task.isCancelled,session.activeDataContext?.id == context.id,!busy,text.wrappedValue == requested else { return }
            preview()
            await editing.previewWork.wait()
            guard !Task.isCancelled,text.wrappedValue == requested else { return }
        }
        .onChange(of: editing.documentRevision) { _, _ in refreshAcceptedValues() }
        .onChange(of: editing.busy) { _, _ in refreshAcceptedValues() }
        .onChange(of: editing.fileBusy) { _, _ in refreshAcceptedValues() }
    }

    private func panel(maximumHeight: CGFloat?) -> some View {
        VStack(spacing: 0) {
            header.background {
                GeometryReader { geometry in
                    Color.clear.onChange(of: geometry.size.height, initial: true) { _, height in headerHeight = height }
                }
            }
            Rectangle().fill(Appearance.muted).frame(height: 1)
            Group {
                switch tab.wrappedValue {
                case .properties:
                    ContentSizedScrollView(maximumHeight: maximumHeight) {
                        VStack(spacing: 8) {
                            if context.target == .player, let id = context.playerID {
                                PlayerSupportPanel(session: session, players: players, id: id).id(id)
                            }
                            if context.target == .block, !embedded,editing.selection?.volume == 1 { IndividualLiveBlockPanel(editing: editing) }
                            if let input = propertyInput {
                                NBTPropertiesPanel(
                                    text: text, input: input, entities: context.target == .entities, player: context.target == .player,
                                    dataVersion: dataVersion, scrolls: false
                                )
                                .id(ObjectIdentifier(input))
                            } else {
                                PanelNote(busy ? "Reading object properties…" : "Object properties are unavailable. Check Issues for the reason; unavailable data has not been treated as empty.")
                            }
                        }
                    }
                case .fields:
                    NBTTreePanel(
                        text: text, expanded: true, fillsSpace: true, showsHeader: false, focusPath: context.focusPath, player: context.target == .player,
                        paths: nil, worker: context.target == .player ? players.worker : editing.files
                    )
                    .frame(height: maximumHeight)
                case .inventory:
                    ContentSizedScrollView(maximumHeight: maximumHeight) {
                        inventoryContent
                    }
                case .nbt:
                    TextEditor(text: text).font(.system(size: 14, design: .monospaced)).modifier(PixelTextEditorAppearance()).frame(height: maximumHeight)
                }
            }.padding(8).frame(maxWidth: .infinity, maxHeight: embedded ? .infinity : nil, alignment: .topLeading)
                .disabled(reason: busy ? "Wait for the current edit or file operation to finish" : nil)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            actions.padding(8).frame(height: 44)
            feedbackView.padding(.horizontal,8).frame(height: 20,alignment: .topLeading)
        }.background(Appearance.paper).frame(maxWidth: .infinity, maxHeight: embedded ? .infinity : nil)
    }

    private var header: some View {
        let identifier: String? = switch context.target {
        case .player: nil
        case .entities: editing.selectedEntity?.referenceIdentifier
        case .block: editing.selectionModel.selectionState?.name
        }
        return VStack(spacing: 0) {
            HStack(alignment: .top,spacing: 0) {
                if !embedded || session.toolWorkspace != .individual {
                    ObjectIdentityHeader(identity: context.identity(in: session),source: context.source(in: session),compact: true,identifier: identifier,materials: editing.exportMaterials,entity: context.target == .entities ? editing.selectedEntity : nil)
                        .padding(Appearance.panelPadding)
                }
                if !embedded {
                    VStack(spacing: 4) {
                        Button { session.closeDataEditor() } label: { Image(systemName: "xmark") }
                            .frame(width: 28).hoverHint("Back to scene · Esc\nClose this editor and keep its pending input. Apply changes accepts the fields; Save writes the document.").accessibilityLabel("Back to scene")
                        if tab.wrappedValue == .fields || tab.wrappedValue == .nbt {
                            Button { expanded.toggle() } label: {
                                Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            }.frame(width: 28).hoverHint(expanded ? "Compact editor\nReturn the fields to a smaller panel. Your input is kept." : "Expand editor\nUse more space for long fields and Raw NBT. Your input is kept.")
                                .accessibilityLabel(expanded ? "Compact editor" : "Expand editor")
                        }
                    }.padding(8)
                }
            }
            NBTDataNavigation(tab: tab, section: $section, sections: sections.sections, details: context.target == .entities ? coordinateNote : "")
                .frame(maxWidth: .infinity, alignment: .trailing)
            if context.target == .player, let message = playerSaveRestriction(for: players.selected) { SaveRestrictionNotice(message: message) }
        }
    }

    private var inventoryContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if context.target == .player {
                HStack(spacing: 8) {
                    ForEach(InventoryTab.allCases,id: \.self) { key in
                        Button(key == .ender ? "Ender chest" : "Inventory") { inventoryKey = key }
                            .buttonStyle(PixelButtonStyle(selected: inventoryKey == key))
                            .hoverHint(key == .ender ? "Ender chest\nEdit the items saved in this player's personal Ender chest." : "Inventory\nEdit this player's carried items, hotbar and legacy equipment slots.")
                    }
                    if inventoryKey == .inventory,
                        let equipment = sections.sections.first(where: { $0.kind == .equipment && $0.paths.contains([.key("equipment")]) })
                    {
                        IconActionButton("tshirt",title: "Equipment",detail: "Open this profile's armor and held item fields. Changes stay in this profile until Save player.") {
                            session.openPlayerDataEditor(focusPath: [.key("equipment")],tab: .fields)
                        }.frame(width: Appearance.controlHeight)
                    }
                    Spacer(minLength: 0)
                }.font(Appearance.note).frame(height: 28)
                InventoryGridPanel(
                    text: text, dataVersion: dataVersion, key: inventoryKey.rawValue, player: true, materials: editing.exportMaterials,
                    acceptance: "Save player saves these items.", copyBaseline: itemCopyBaseline, copyItem: copyItem, input: inventoryInput,
                    properties: propertyInput)
                IconActionButton("clock.arrow.circlepath",title: inventoryKey == .ender ? "Restore Ender chest from backup" : "Restore inventory from backup",
                                 detail: "Choose a saved profile, world folder or ZIP with the same DataVersion. Replace these items in this profile's draft; Save player writes them.",enabled: players.selected?.canSave == true) {
                    if let id = context.playerID { session.restorePlayerInventory(id: id, enderChest: inventoryKey == .ender) }
                }.frame(width: Appearance.controlHeight)
            } else {
                InventoryWorkspace(
                    text: text, entities: context.target == .entities, dataVersion: dataVersion, materials: editing.exportMaterials,
                    worker: editing.files, copyBaseline: itemCopyBaseline, copyItem: copyItem, input: inventoryInput, properties: propertyInput)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actions: some View {
        HStack(spacing: 4) {
            if context.target == .player {
                IconActionButton("square.and.arrow.down",hint: EditorCommand.save.hint(in: session),
                                 disabledReason: busy ? "Wait for the current edit or file operation to finish" : EditorCommand.save.disabledReason(in: session),action: savePlayer).frame(width: Appearance.controlHeight)
                if embedded, session.individual.context?.id == context.id {
                    IconActionButton("arrow.trianglehead.2.clockwise",title: "Update player preview",detail: "Show the current profile draft in the model. This does not save the profile.",enabled: !busy && !session.individual.busy) { session.individual.refreshPlayer(in: session) }.frame(width: 28)
                }
            } else {
                let ready = editing.canApplyPreview
                IconActionButton("checkmark",title: "Apply",detail: "Accept the displayed data change as one undoable edit. Save writes accepted changes to the document.",
                    selected: ready,disabledReason: busy ? "Wait for the current operation to finish" : !ready ? "Edit the fields and wait for a valid preview" : EditorCommand.apply.disabledReason(in: session)) {
                    EditorCommand.apply.perform(in: session)
                }
                IconActionButton("xmark",title: "Reject changes · Esc",detail: "Discard pending fields and preview, restoring this object's accepted values.",
                    disabledReason: session.dataAcceptanceID != nil || editing.fileBusy && !editing.canCancel ? "Wait for the current operation to finish" : nil) {
                    session.rejectDataEditorChanges(context)
                }
            }
            Spacer(minLength: 0)
        }.font(Appearance.note)
    }

    private var feedbackView: some View {
        let message = context.target == .player ? players.status : feedback
        return Text(message).font(Appearance.note).lineLimit(1).truncationMode(.tail).hoverHint(message)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var busy: Bool { session.dataAcceptanceID != nil || editing.busy || (context.target == .player ? players.busy || context.playerID != nil && players.chosen != context.playerID : editing.fileBusy) }
    private var inputUnavailable: String? {
        if busy { return "Wait for the current edit or file operation to finish" }
        return text.wrappedValue.isEmpty ? "This object has no stored NBT data to accept" : nil
    }
    private var dataVersion: Int { context.target == .player ? players.selected?.dataVersion ?? MinecraftTarget.dataVersion : editing.objectModel.inspectedDataVersion }
    private var propertyInput: NBTPropertiesInputSession? {
        switch context.target {
        case .player: players.propertyInput(for: context.playerID ?? players.chosen)
        case .block: editing.cornerA.flatMap { editing.objectModel.drafts.current(.block($0))?.properties }
        case .entities: editing.selectionRequest.flatMap { editing.objectModel.drafts.current(.entities($0))?.properties }
        }
    }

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
        if let error = editing.statusModel.actionError { return error }
        let fields = editing.preview != nil ? "Preview · Not applied" : context.draft(in: editing)?.isDirty == true ? "Fields not applied" : ""
        let owner = editing.structure == nil ? "World" : "Structure"
        let document = editing.statusModel.isDirty || editing.isNewStructure ? owner+" unsaved" : owner+" saved"
        let relevant = editing.busy || session.issues.issues.contains { $0.text == editing.statusModel.message }
        let message: String
        if !editing.previewDetail.isEmpty {
            message = editing.previewDetail
        } else if !editing.statusModel.fileMessage.isEmpty,editing.statusModel.savedMessage == nil || fields.isEmpty {
            message = editing.statusModel.fileMessage
        } else {
            message = relevant ? editing.statusModel.message : ""
        }
        return [fields,document,message].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    private var coordinateNote: String {
        let origin = editing.selection.map { "\($0.lower.x), \($0.lower.y), \($0.lower.z)" } ?? ""
        return editing.selectedEntity == nil ? "Positions are relative to selection origin (\(origin))." : "Positions use document coordinates."
    }
    private func reload(discard: Bool = true) {
        if context.target == .entities { editing.inspectEntities(reload: discard) }
        else { editing.inspectBlock(reload: discard) }
    }
    private func refreshAcceptedValues() {
        guard context.target != .player,!editing.busy,!editing.fileBusy,editing.preview == nil,refreshedRevision != editing.documentRevision else { return }
        refreshedRevision = editing.documentRevision
        reload(discard: false)
    }
    private func preview() {
        if context.target == .entities { editing.proposeEntities() }
        else { editing.proposeNBT() }
    }
    private func savePlayer() {
        guard !busy,session.editing === editing,players.chosen == context.playerID else { return }
        EditorCommand.save.perform(in: session)
        Task {
            await session.waitForDataAcceptance()
            guard embedded,session.editing === editing,session.individual.context?.id == context.id else { return }
            session.individual.refreshPlayer(in: session)
        }
    }
}
