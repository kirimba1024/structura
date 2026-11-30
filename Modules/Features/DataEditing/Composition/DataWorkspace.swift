import DataEditing
import DataUI
import Document
import Editing
import Meshing
import Minecraft
import PixelUI
import SwiftUI
import Voxel
import WorldModel

enum DataEditorTab: String, CaseIterable {
    case properties = "Properties"
    case inventory = "Inventory"
    case fields = "Fields"
    case nbt = "NBT"

    var fitsContent: Bool { self == .properties || self == .inventory }
}

struct DataEditorContext: Equatable {
    let id = UUID()
    enum Target: Hashable { case block, entities, player }
    let target: Target
    let title: String
    var playerID: String? = nil
    var focusPath: [NBTPath.Component]? = nil
    var tab: DataEditorTab = .properties
    var inventoryKey = "Inventory"
    let request: SelectionRequest?
    let editor: ObjectIdentifier?
    let selectionVersion: UInt64?
    let sourceRevision: UInt64?
    @MainActor init(
        target: Target, title: String, playerID: String? = nil, focusPath: [NBTPath.Component]? = nil, tab: DataEditorTab = .properties,
        inventoryKey: String = "Inventory", editing: EditingSession? = nil
    ) {
        self.target = target
        self.title = title
        self.playerID = playerID
        self.focusPath = focusPath
        self.tab = focusPath == nil ? tab : .fields
        self.inventoryKey = inventoryKey
        request = target == .entities ? editing?.entityDataRequest : editing?.selectionRequest
        editor = editing.map(ObjectIdentifier.init)
        selectionVersion = editing?.selectionModel.targetVersion
        sourceRevision = editing?.documentRevision
    }

    var bulkBlocks: Bool { target == .block && (request?.selection.volume ?? 0) > 1 }
    var offersBatchNBT: Bool { bulkBlocks || target == .entities && request?.entity == nil }
    var offersDataScope: Bool { target != .player && request?.isEntityTarget == false && (request?.selection.volume ?? 0) > 1 }
    var bulkEntities: Bool { target == .entities && request?.entity == nil && request?.group?.entities.count != 1 }

    @MainActor func matches(in editing: EditingSession) -> Bool {
        (editor == nil || editor == ObjectIdentifier(editing))
            && (target == .player || selectionVersion == nil || selectionVersion == editing.selectionModel.targetVersion)
    }

    @MainActor func sameSelection(in editing: EditingSession) -> Bool {
        guard let request else { return true }
        let current = target == .entities ? editing.entityDataRequest : editing.selectionRequest
        guard let current else { return false }
        if let group = request.group, let next = current.group {
            return Set(group.entities.compactMap { EntityIdentity($0.data) }) == Set(next.entities.compactMap { EntityIdentity($0.data) })
        }
        if let entity = request.entity, let next = current.entity {
            return EntityIdentity(entity.data).map { $0 == EntityIdentity(next.data) } ?? (entity == next)
        }
        return !current.isEntityTarget && !request.isEntityTarget && request == current
    }

    @MainActor func identity(in session: DocumentSession) -> SelectionIdentity {
        if target == .player {
            let name = session.players.selected.flatMap { $0.id == playerID ? $0.name : nil } ?? title
            return SelectionIdentity(
                title: name, kind: "Player", detail: "A saved player profile. Save player writes this profile, including its inventory and equipment.")
        }
        guard let editing = session.editing else { return SelectionIdentity(title: title, kind: "Object", detail: "This object's saved data.") }
        if target == .entities {
            if let entity = request?.entity ?? (request == nil ? editing.selectedEntity : nil) {
                return SelectionIdentity(
                    title: ObjectNames.label(entity), kind: entity.id == "minecraft:item" ? "Dropped item" : "Entity",
                    detail: "Only this selected entity’s data is edited here.")
            }
            return SelectionIdentity(
                title: (request?.group ?? (request == nil ? editing.selectedGroup : nil)).map { "\($0.entities.count) selected entities" }
                    ?? "Entities in selection", kind: "Entity group",
                detail: "Edit the entities inside the selected region, including items and effects. Terrain blocks stay unchanged.")
        }
        if bulkBlocks {
            return SelectionIdentity(
                title: "Blocks in selection", kind: "Block region",
                detail:
                    "Change existing block-entity fields in Fields. Select one block in the scene for its individual properties, inventory or full NBT. Entities stay unchanged."
            )
        }
        guard let point = request?.selection.lower ?? editing.cornerA else {
            return SelectionIdentity(title: title, kind: "Block", detail: "The block's saved properties and NBT data.")
        }
        let inspected = editing.blockInspection?.point == point && editing.blockInspection?.revision == editing.documentRevision
        let state = inspected ? try? BlockState(identifier: editing.objectModel.inspectedState) : editing.selectionModel.selectionState
        let identity = editing.blockIdentity(state: state, at: point, unavailable: editing.selectionModel.informationUnavailable || !inspected && !editing.busy)
        return SelectionIdentity(title: identity.title, kind: identity.kind, detail: "X \(point.x) · Y \(point.y) · Z \(point.z)\n" + identity.detail)
    }

    @MainActor func source(in session: DocumentSession) -> String {
        if target == .player { return "World · " + (session.players.world?.lastPathComponent ?? "Untitled") + " · Profile " + (playerID ?? title) }
        return session.documentContextTitle
    }

    @MainActor func draft(in editing: EditingSession) -> NBTEditInput.Value? {
        switch target {
        case .block: bulkBlocks ? nil : (request?.selection.lower ?? editing.cornerA).flatMap { editing.objectModel.dataInput.current(.block($0)) }
        case .entities: (request ?? editing.entityDataRequest).flatMap { editing.objectModel.dataInput.current(.entities($0)) }
        case .player: nil
        }
    }
}

extension DocumentSession {
    func openDataEditor(entities: Bool = false, focusPath: [NBTPath.Component]? = nil, tab: DataEditorTab = .properties) {
        guard WorkspaceCommand.editData.enabled(in: self), let editing else { return }
        let creatures = editing.selectedEntity != nil || editing.selectedGroup != nil || entities
        showWorkspace(
            .data(
                DataEditorContext(
                    target: creatures ? .entities : .block, title: editing.selectionIdentity?.title ?? editing.selectionName, focusPath: focusPath, tab: tab,
                    editing: editing)))
        if creatures { editing.inspectEntities(reload: false) } else if (editing.selection?.volume ?? 0) == 1 { editing.inspectBlock(reload: false) }
    }

    func changeDataScope(_ target: DataEditorContext.Target, from context: DataEditorContext) {
        guard context.offersDataScope, target != .player, target != context.target,
            activeDataContext?.id == context.id, let editing, context.matches(in: editing), context.sameSelection(in: editing),
            !editing.busy, !editing.fileBusy, !dataWork.accepting, editing.preview == nil
        else { return }
        showWorkspace(.data(DataEditorContext(target: target, title: context.title, tab: context.tab, editing: editing)))
        if target == .entities { editing.inspectEntities(reload: false) }
    }

    func openPlayerDataEditor(focusPath: [NBTPath.Component]? = nil, tab: DataEditorTab = .properties, inventoryKey: String = "Inventory") {
        guard canNavigateWorkspace, let player = players.selected, !players.busy else { return }
        showWorkspace(
            .data(
                DataEditorContext(
                    target: .player, title: player.name, playerID: player.id, focusPath: focusPath, tab: tab, inventoryKey: inventoryKey, editing: editing)))
    }

    @discardableResult func openPlayerProperties(_ id: String) async -> Bool {
        guard canNavigateWorkspace, sheet == .players, let editing, !players.busy else { return false }
        if let context = activeDataContext, context.target == .player, context.playerID == id,
            context.matches(in: editing), players.chosen == id
        {
            sheet = nil
            return true
        }
        let scope = players.scopeID
        let navigation = workspaceRevision
        let current: @MainActor () -> Bool = { [weak self] in
            guard let self else { return false }
            return self.editing === editing && self.players.scopeID == scope && self.workspaceRevision == navigation
                && self.sheet == .players && self.canNavigateWorkspace
        }
        guard await players.choose(id, accepting: current), current() else { return false }
        openPlayerDataEditor()
        return activeDataContext?.playerID == id && players.chosen == id
    }

    var activeDataContext: DataEditorContext? {
        if let dataEditor { return dataEditor }
        return nil
    }

    func cancelDataPreview() {
        dataWork.preview.cancel()
    }

    func refreshDataPreview(_ context: DataEditorContext) {
        guard !templateFieldsShown, !dataWork.accepting, !workshop.capturingIsolation,
            activeDataContext?.id == context.id, context.target != .player, let editing, context.matches(in: editing),
            !editing.retired, !editing.busy, !editing.fileBusy
        else { return }
        cancelDataPreview()
        let draft = context.draft(in: editing)?.snapshot()
        let updatingOwnPreview =
            draft?.isDirty == true && draft?.id == editing.previewDataInput?.id && draft?.target == editing.previewDataInput?.target
        if editing.preview != nil, editing.canApplyPreview, !updatingOwnPreview { return }
        if editing.preview != nil, !updatingOwnPreview { editing.cancel() }
        guard let draft, draft.isDirty else { return }
        let navigation = workspaceRevision
        let revision = editing.objectModel.dataInput.revision
        dataWork.preview.start { [weak self, weak editing] ticket in
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            guard let self, let editing else { return }
            guard dataWork.acceptsPreview(ticket), self.editing === editing, !closing, !editing.retired, context.matches(in: editing),
                workspaceRevision == navigation, activeDataContext?.id == context.id, !editing.busy, !editing.fileBusy,
                editing.objectModel.dataInput.revision == revision, context.draft(in: editing)?.id == draft.id
            else { return }
            let accepts: @MainActor () -> Bool = { [weak self, weak editing] in
                guard let self, let editing else { return false }
                return self.dataWork.acceptsPreview(ticket) && self.editing === editing && !self.closing && self.workspaceRevision == navigation
                    && self.activeDataContext?.id == context.id && context.matches(in: editing)
            }
            if context.target == .entities {
                editing.proposeEntities(acceptPreview: accepts)
            } else {
                editing.proposeNBT(immediately: false, acceptPreview: accepts)
            }
            await editing.waitForDataChange()
            await editing.previewWork.wait()
        }
    }

    func waitForDataPreview() async { await dataWork.preview.wait() }

    func previewSelectedNBTChanges(_ context: DataEditorContext) {
        guard canNavigateWorkspace, sheet == nil, activeDataContext?.id == context.id, context.target != .player,
            let editing, context.matches(in: editing), context.sameSelection(in: editing), !editing.retired,
            !editing.busy, !editing.fileBusy, editing.preview == nil, !dataWork.accepting,
            context.draft(in: editing)?.isDirty != true
        else { return }
        cancelDataPreview()
        let navigation = workspaceRevision
        editing.proposeNBTBatch(scope: context.target == .entities ? .entities : .blocks) { [weak self, weak editing] in
            guard let self, let editing else { return false }
            return self.editing === editing && !self.closing && self.workspaceRevision == navigation
                && self.activeDataContext?.id == context.id && context.matches(in: editing) && context.sameSelection(in: editing)
        }
    }

    func applyDataEditorChanges(_ context: DataEditorContext) {
        guard !dataWork.accepting, activeDataContext?.id == context.id, context.target != .player, !context.bulkBlocks, let editing,
            context.matches(in: editing),
            !editing.retired, !editing.busy, !editing.fileBusy, editing.preview == nil
        else { return }
        cancelDataPreview()
        let navigation = workspaceRevision
        dataWork.accept { [weak self] ticket in
            guard let self else { return }
            guard dataWork.acceptsAcceptance(ticket), self.editing === editing, !closing, !editing.retired, context.matches(in: editing),
                workspaceRevision == navigation, activeDataContext?.id == context.id
            else { return }
            do {
                try await editing.acceptObjectData(entities: context.target == .entities)
            } catch is CancellationError {} catch {
                guard dataWork.acceptsAcceptance(ticket), self.editing === editing, !closing, !editing.retired, context.matches(in: editing),
                    workspaceRevision == navigation, activeDataContext?.id == context.id
                else { return }
                editing.statusModel.showDataError(error.localizedDescription)
                issues.report(error.localizedDescription)
            }
        }
    }

    func waitForDataAcceptance() async { await dataWork.waitForAcceptance() }

    func previewDataRemoval(_ context: DataEditorContext) {
        guard canNavigateWorkspace, sheet == nil, activeDataContext?.id == context.id, context.target != .player, !context.bulkBlocks, !dataWork.accepting,
            let editing, context.matches(in: editing), !editing.retired, !editing.busy, !editing.fileBusy, editing.preview == nil
        else { return }
        cancelDataPreview()
        if context.target == .entities { editing.proposeEntities(remove: true) } else { editing.proposeNBT(remove: true) }
    }

    func rejectDataEditorChanges(_ context: DataEditorContext) {
        guard !dataWork.accepting, activeDataContext?.id == context.id, context.target != .player, let editing, context.matches(in: editing), !editing.retired
        else { return }
        cancelDataPreview()
        if context.offersBatchNBT, editing.preview == nil, context.draft(in: editing)?.isDirty != true,
            editing.objectModel.clearBatchNBTInput()
        {
            return
        }
        let navigation = workspaceRevision
        let draft = context.draft(in: editing)?.snapshot()
        dataWork.accept { [weak self] ticket in
            guard let self else { return }
            guard dataWork.acceptsAcceptance(ticket), self.editing === editing, !editing.retired, !closing, context.matches(in: editing),
                workspaceRevision == navigation, activeDataContext?.id == context.id
            else { return }
            editing.cancel()
            await editing.waitForDataChange()
            guard dataWork.acceptsAcceptance(ticket), self.editing === editing, !closing, !editing.busy, context.matches(in: editing),
                workspaceRevision == navigation, activeDataContext?.id == context.id
            else { return }
            if let draft {
                guard let current = context.draft(in: editing), current.id == draft.id else { return }
                if current.isDirty, !editing.objectModel.dataInput.discard(draft) {
                    let message = "New input arrived. Review it and choose Reject again."
                    editing.statusModel.showDataError(message)
                    issues.report(message)
                    return
                }
            } else if context.draft(in: editing) != nil {
                return
            }
            if editing.preview != nil { editing.cancel() }
            editing.statusModel.clearDataError()
            if context.target == .entities { editing.inspectEntities(reload: true) } else if !context.bulkBlocks { editing.inspectBlock(reload: true) }
            await editing.waitForDataChange()
        }
    }

    func replaceDataContext(_ context: DataEditorContext, editing: EditingSession) {
        guard dataEditor?.id == context.id, self.editing === editing else { return }
        showWorkspace(
            .data(
                DataEditorContext(
                    target: context.target, title: context.title, playerID: context.playerID, focusPath: context.focusPath, tab: context.tab,
                    inventoryKey: context.inventoryKey, editing: editing)))
        if context.target == .entities {
            editing.inspectEntities(reload: false)
        } else if context.target == .block, !context.bulkBlocks {
            editing.inspectBlock(reload: false)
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
    let maximumHeight: CGFloat
    private var sharedTab: Binding<DataEditorTab>?
    private var tab: Binding<DataEditorTab> {
        sharedTab ?? Binding(get: { session.dataEditor?.tab ?? context.tab }, set: { session.updateDataContext(tab: $0) })
    }
    @State private var sections = NBTSectionSession()
    @State private var batchExpanded = true
    @State private var playerMove = PlayerMoveInput()
    @State private var headerHeight: CGFloat = 0
    private struct PreviewRequest: Equatable {
        let revision: UInt64
        let ready: Bool
    }
    private var inventoryKey: InventoryTab { InventoryTab(rawValue: session.dataEditor?.inventoryKey ?? context.inventoryKey) ?? .inventory }
    @State private var refreshedRevision: UInt64
    private enum InventoryTab: String, CaseIterable {
        case inventory = "Inventory"
        case ender = "EnderItems"
    }
    init(
        session: DocumentSession, editing: EditingSession, players: PlayerSession, context: DataEditorContext, tab: Binding<DataEditorTab>? = nil,
        maximumHeight: CGFloat = 440
    ) {
        self.session = session
        self.editing = editing
        self.players = players
        self.context = context
        self.maximumHeight = maximumHeight
        sharedTab = tab
        _refreshedRevision = State(initialValue: editing.documentRevision)
    }

    var body: some View {
        panel.task(id: PreviewRequest(revision: editing.objectModel.dataInput.revision, ready: !busy)) {
            guard context.matches(in: editing) else { return }
            let requested = text.wrappedValue
            if context.target == .player {
                await sections.refresh(requested, entities: false, worker: players.worker, roots: players.treeInput(for: context.playerID).roots)
                return
            }
            session.refreshDataPreview(context)
        }
        .onChange(of: editing.documentRevision) { _, _ in reconcileSelection() }
        .onChange(of: editing.selectionModel.targetVersion) { _, _ in reconcileSelection() }
        .onChange(of: editing.busy) { _, _ in reconcileSelection() }
        .onChange(of: editing.fileBusy) { _, _ in reconcileSelection() }
        .onChange(of: session.dataWork.accepting) { _, _ in reconcileSelection() }
    }

    private var fitsContent: Bool { tab.wrappedValue.fitsContent }

    private var contentHeight: CGFloat {
        let footer = context.target == .player ? Appearance.controlHeight + Appearance.panelPadding * 2 + 1 : 0
        return max(0, maximumHeight - headerHeight - 1 - Appearance.panelPadding * 2 - footer - feedbackHeight)
    }

    private var panel: some View {
        VStack(spacing: 0) {
            header.fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { headerHeight = $0 }
            Rectangle().fill(Appearance.muted).frame(height: 1)
            Group {
                switch tab.wrappedValue {
                case .properties:
                    ContentSizedScrollView(maximumHeight: contentHeight) {
                        VStack(spacing: 8) {
                            if context.bulkBlocks {
                                PanelNote(
                                    "Change existing block-entity fields across this region in Fields. Select one block in the scene to edit its individual properties or inventory."
                                )
                                TextActionButton("Edit block fields", detail: "Open NBT path changes for the selected blocks. Entities stay unchanged.") {
                                    session.updateDataContext(tab: .fields)
                                }
                            } else if context.target == .block {
                                SelectedBlockStatePanel(editing: editing)
                            }
                            if context.target == .player, let id = context.playerID {
                                PlayerSupportPanel(session: session, players: players, id: id, input: playerMove).id(id)
                            }
                            if !context.bulkBlocks, context.target == .block, text.wrappedValue.isEmpty {
                                PanelNote("This block has no block-entity data.")
                            } else if !context.bulkBlocks, let input = propertyInput {
                                if context.bulkEntities {
                                    PanelNote(
                                        "Shared actions apply to the selected root entities. Mixed values stay unchanged until you choose On or Off. Passenger data stays in Fields / Raw NBT."
                                    )
                                }
                                NBTPropertiesPanel(
                                    text: text, input: input, entities: context.target == .entities, player: context.target == .player,
                                    dataVersion: dataVersion, scrolls: false, sharedEntities: context.bulkEntities
                                )
                                .id(ObjectIdentifier(input))
                            } else if !context.bulkBlocks {
                                PanelNote(
                                    busy
                                        ? "Reading object properties…"
                                        : "Object properties are unavailable. Check Issues for the reason; unavailable data has not been treated as empty.")
                            }
                        }
                    }
                case .fields:
                    VStack(alignment: .leading, spacing: Appearance.grid * 2) {
                        if context.offersBatchNBT {
                            SelectedNBTChangesPanel(session: session, editing: editing, context: context, expanded: $batchExpanded)
                        }
                        if !context.bulkBlocks {
                            NBTTreePanel(
                                text: text, expanded: true, fillsSpace: true, showsHeader: false, focusPath: context.focusPath,
                                player: context.target == .player,
                                paths: nil, worker: context.target == .player ? players.worker : editing.files, input: treeInput,
                                properties: propertyInput, inventory: inventoryInput
                            )
                            .id(treeInput.map(ObjectIdentifier.init))
                        }
                    }
                case .inventory:
                    ContentSizedScrollView(maximumHeight: contentHeight) {
                        inventoryContent
                    }
                case .nbt:
                    if context.bulkBlocks {
                        PanelNote("Select one block in the scene to edit its complete NBT. Fields changes an existing path across the selected block data.")
                    } else {
                        TextEditor(text: text).font(.system(size: 14, design: .monospaced)).modifier(PixelTextEditorAppearance())
                    }
                }
            }.padding(8).frame(maxWidth: .infinity, maxHeight: fitsContent ? nil : .infinity, alignment: .topLeading)
                .disabled(
                    reason: context.target == .player
                        ? playerSaveRestriction(for: players.selected) ?? (busy ? "Wait for the current edit to finish" : nil)
                        : busy ? "Wait for the current edit or file operation to finish" : nil)
            if context.target == .player {
                Rectangle().fill(Appearance.muted).frame(height: 1)
                playerPreviewButton.padding(8).fixedSize(horizontal: false, vertical: true)
            }
            feedbackView
        }.background(Appearance.paper).frame(maxWidth: .infinity)
            .frame(height: fitsContent ? nil : maximumHeight, alignment: .top)
            .frame(maxHeight: maximumHeight, alignment: .top).clipped()
    }

    private var header: some View {
        let identifier: String? =
            switch context.target {
            case .player: nil
            case .entities: editing.selectedEntity?.referenceIdentifier
            case .block: context.bulkBlocks ? nil : editing.selectionModel.selectionState?.name
            }
        return VStack(spacing: 0) {
            if session.crashReport.returnContext == context.id {
                TextActionButton("Back to report", detail: "Return to the same crash report and cancel this object's unapplied operation.") {
                    session.openTools(.diagnostics)
                }.padding(Appearance.panelPadding)
            }
            ObjectIdentityHeader(
                identity: context.identity(in: session), source: context.source(in: session), compact: true, identifier: identifier,
                materials: editing.exportMaterials, entity: context.target == .entities ? editing.selectedEntity : nil
            )
            .padding(Appearance.panelPadding)
            if context.offersDataScope {
                PixelSegmentedPicker(
                    title: "Data scope", selection: Binding(get: { context.target }, set: { session.changeDataScope($0, from: context) }),
                    values: [DataEditorContext.Target.block, .entities], label: { $0 == .block ? "Blocks" : "Entities" }
                )
                .disabled(reason: busy || editing.preview != nil ? "Finish the current operation before changing data scope" : nil)
                .padding(.horizontal, Appearance.panelPadding).padding(.bottom, Appearance.grid)
            }
            NBTDataNavigation(tab: tab, details: context.target == .entities ? coordinateNote : "")
                .frame(maxWidth: .infinity, alignment: .trailing)
            if context.target == .player, let message = playerSaveRestriction(for: players.selected) { SaveRestrictionNotice(message: message) }
        }
    }

    private var inventoryContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if context.target == .player {
                PixelActionGroup {
                    PixelChoiceToggle<InventoryTab>(
                        selection: Binding<InventoryTab>(get: { inventoryKey }, set: { session.updateDataContext(inventoryKey: $0.rawValue) }),
                        values: (InventoryTab.inventory, .ender), symbol: { $0 == .ender ? "shippingbox.fill" : "shippingbox" },
                        title: { $0 == .ender ? "Ender chest" : "Inventory" },
                        detail: {
                            $0 == .ender
                                ? "Edit the items saved in this player's personal Ender chest."
                                : "Edit this player's carried items, hotbar and legacy equipment slots."
                        })
                    IconActionButton(
                        "tshirt", title: "Equipment",
                        detail: "Open this profile's armor and held item fields. Changes stay in this profile until Save player.",
                        disabledReason: inventoryKey != .inventory
                            ? "Choose Inventory to see equipment"
                            : sections.sections.contains(where: { $0.kind == .equipment && $0.paths.contains([.key("equipment")]) })
                                ? nil : "Separate equipment fields are unavailable for this profile"
                    ) {
                        session.openPlayerDataEditor(focusPath: [.key("equipment")], tab: .fields)
                    }.frame(width: Appearance.controlHeight)
                    IconActionButton(
                        "clock.arrow.circlepath", title: inventoryKey == .ender ? "Restore Ender chest from backup" : "Restore inventory from backup",
                        detail:
                            "Choose a saved profile, world folder or ZIP with the same DataVersion. Replace these items in the current profile. Save player writes them.",
                        enabled: players.selected?.canSave == true
                    ) {
                        if let id = context.playerID { session.restorePlayerInventory(id: id, enderChest: inventoryKey == .ender) }
                    }.frame(width: Appearance.controlHeight)
                }.font(Appearance.note)
                InventoryGridPanel(
                    text: text, dataVersion: dataVersion, gameVersion: gameVersion, key: inventoryKey.rawValue, player: true,
                    materials: editing.exportMaterials,
                    acceptance: "Save player saves these items.", copyBaseline: itemCopyBaseline, copyItem: copyItem, input: inventoryInput,
                    properties: propertyInput, tree: treeInput)
            } else if context.bulkBlocks {
                PanelNote("Select one block in the scene to edit its inventory. A region never substitutes its first container.")
            } else if context.bulkEntities {
                PanelNote("Select one entity in the scene to edit its inventory. Properties, Fields and Raw NBT keep the same selected set.")
            } else if inventoryInput == nil {
                PanelNote(busy ? "Reading inventory…" : "Inventory is unavailable. Check Issues for details.")
            } else if context.target == .block, text.wrappedValue.isEmpty {
                PanelNote("This block has no supported inventory.")
            } else {
                InventoryWorkspace(
                    text: text, entities: context.target == .entities, dataVersion: dataVersion, gameVersion: gameVersion, materials: editing.exportMaterials,
                    worker: editing.files, copyBaseline: itemCopyBaseline, copyItem: copyItem, input: inventoryInput, properties: propertyInput,
                    tree: treeInput, selectedObject: true
                )
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var playerPreviewButton: some View {
        IconActionButton(
            "arrow.trianglehead.2.clockwise", title: "Update player preview",
            detail: "Show the current player data in the model. Save player writes the profile.", enabled: !busy && !session.playerData.running
        ) { session.refreshPlayerDataPreview(context) }.frame(width: 28).font(Appearance.note)
    }

    private var feedbackMessage: String { context.target == .player ? players.status : feedback }
    @State private var feedbackHeight: CGFloat = 0

    @ViewBuilder private var feedbackView: some View {
        let message = feedbackMessage
        if !message.isEmpty {
            ContentSizedScrollView(maximumHeight: min(96, maximumHeight / 4)) {
                Text(message).font(Appearance.note).textSelection(.enabled).hoverHint(message)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.vertical, 4)
            }.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { feedbackHeight = $0 }
        } else {
            Color.clear.frame(height: 0).onAppear { feedbackHeight = 0 }
        }
    }

    private var busy: Bool {
        session.application.resourcesChanging || !context.matches(in: editing) || session.templateFieldsShown || session.dataWork.accepting
            || session.workshop.capturingIsolation || editing.busy
            || (context.target == .player
                ? players.busy || players.selected?.canSave != true || context.playerID != nil && players.chosen != context.playerID : editing.fileBusy)
    }
    private var gameVersion: Int {
        if context.target == .player {
            guard players.world != nil, editing.structure == nil else { return 0 }
            return editing.worldDataVersion ?? 0
        }
        return editing.structure?.clipboard.dataVersion ?? editing.worldDataVersion ?? 0
    }
    private var dataVersion: Int {
        context.target == .player ? players.selected?.dataVersion ?? MinecraftTarget.dataVersion : editing.objectModel.inspectedDataVersion
    }
    private var propertyInput: NBTPropertiesInputSession? {
        switch context.target {
        case .player: players.propertyInput(for: context.playerID ?? players.chosen)
        case .block, .entities: context.draft(in: editing)?.properties
        }
    }

    private var inventoryInput: InventoryInputSession? {
        switch context.target {
        case .player: players.inventoryInput(for: context.playerID ?? players.chosen)
        case .block, .entities: context.draft(in: editing)?.inventory
        }
    }
    private var treeInput: NBTTreeInput? {
        switch context.target {
        case .player: players.treeInput(for: context.playerID ?? players.chosen)
        case .block, .entities: context.draft(in: editing)?.tree
        }
    }
    var text: Binding<String> {
        switch context.target {
        case .block, .entities:
            let draft = context.draft(in: editing)
            return Binding(
                get: { draft.flatMap { editing.objectModel.dataInput.current($0.target)?.text } ?? "" },
                set: { value in
                    guard session.editing === editing, session.activeDataContext?.id == context.id, context.matches(in: editing),
                        let draft, editing.objectModel.dataInput.current(draft.target)?.id == draft.id
                    else { return }
                    editing.objectModel.dataInput.update(draft.target, to: value)
                })
        case .player:
            let id = context.playerID ?? players.chosen
            return Binding(
                get: { id.flatMap { players.documentText(for: $0) } ?? "" },
                set: { value in
                    guard session.editing === editing, session.activeDataContext?.id == context.id, context.matches(in: editing), players.chosen == id,
                        players.selected?.canSave == true
                    else {
                        return
                    }
                    players.text = value
                })
        }
    }
    private var feedback: String {
        if let error = editing.statusModel.actionError { return error }
        let fields = editing.preview != nil ? "Preview · Not applied" : context.draft(in: editing)?.isDirty == true ? "Fields not applied" : ""
        let owner = editing.structure == nil ? "World" : "Structure"
        let document = editing.hasUnsavedChanges ? owner + " unsaved" : editing.isNewStructure ? "New structure in memory" : owner + " saved"
        let relevant = editing.busy || session.issues.issues.contains { $0.text == editing.statusModel.message }
        let message: String
        if !editing.previewDetail.isEmpty {
            message = editing.previewDetail
        } else if !editing.statusModel.fileMessage.isEmpty, editing.statusModel.savedMessage == nil || fields.isEmpty {
            message = editing.statusModel.fileMessage
        } else {
            message = relevant ? editing.statusModel.message : ""
        }
        return [fields, document, message].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    private var coordinateNote: String {
        let origin = editing.selection.map { "\($0.lower.x), \($0.lower.y), \($0.lower.z)" } ?? ""
        return context.request?.isEntityTarget == true ? "Positions use document coordinates." : "Positions are relative to selection origin (\(origin))."
    }
    private func reload(discard: Bool = true) {
        if context.target == .entities { editing.inspectEntities(reload: discard) } else if !context.bulkBlocks { editing.inspectBlock(reload: discard) }
    }
    private func reconcileSelection() {
        guard session.dataEditor?.id == context.id, !editing.busy, !editing.fileBusy, !session.dataWork.accepting else { return }
        if !context.matches(in: editing) {
            if context.sourceRevision != editing.documentRevision, context.sameSelection(in: editing) {
                session.replaceDataContext(context, editing: editing)
            } else {
                session.closeDataEditor()
            }
            return
        }
        refreshAcceptedValues()
    }

    private func refreshAcceptedValues() {
        guard context.target != .player, !editing.busy, !editing.fileBusy, editing.preview == nil, refreshedRevision != editing.documentRevision else { return }
        refreshedRevision = editing.documentRevision
        reload(discard: false)
    }
}
