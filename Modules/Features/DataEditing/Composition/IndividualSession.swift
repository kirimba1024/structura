import Editing
import DataEditing
import DataUI
import Voxel
import Meshing
import MapsCore
import Minecraft
import Formats
import Document
import WorldFiles
import Concurrency
import WorldModel
import Foundation
import Observation

enum IndividualPlacementTarget { case current,world,structure }

@Observable @MainActor final class IndividualDraft {
    let id = UUID()
    var value: IndividualTemplate
    let source: String
    var name: String
    var identifier: String
    var message = ""
    var count: IndividualCountInput
    let inventory = InventoryInputSession()
    let properties = NBTPropertiesInputSession()
    private let initialText: String
    private let initialState: BlockState
    private var previewedText: String?
    private var previewedState: BlockState?
    var isModified: Bool { value.text != initialText || value.state != initialState || count.hasChanges || inventory.hasChanges || properties.hasChanges }
    var previewIsCurrent: Bool { previewedText == value.text && previewedState == value.state && !count.hasChanges && !inventory.hasChanges && !properties.hasChanges }
    var previewStatus: String { previewIsCurrent ? "Template · Preview up to date" : previewedText == nil ? "Template · No preview yet" : "Template · Preview needs updating" }
    func matches(_ snapshot: IndividualTemplate) -> Bool { value.text == snapshot.text && value.state == snapshot.state }
    func clearPreview() { previewedText = nil; previewedState = nil }
    func acceptPreview(_ snapshot: IndividualTemplate) { previewedText = snapshot.text; previewedState = snapshot.state }
    init(value: IndividualTemplate,source: String,name: String,identifier: String) {
        self.value = value; self.source = source; self.name = name; self.identifier = identifier
        initialText = value.text; initialState = value.state
        let stack = value.baseline?["Item"] ?? value.baseline?["item"]
        count = IndividualCountInput(ItemStackSchema.countTag(in: stack)?.integer ?? 1)
    }
}

@Observable @MainActor final class IndividualSession {
    private(set) var kind = IndividualKind.block
    var catalogKind = IndividualKind.block
    var entityGroup = IndividualEntityGroup.all
    var search = ""
    var editorShown = false
    var editorTab = DataEditorTab.properties
    private(set) var draft: IndividualDraft?
    private(set) var context: DataEditorContext?
    private(set) var instance: InspectedInstance?
    private(set) var source = "Catalog"
    private(set) var identifier = ""
    private(set) var name = "Choose an individual"
    private(set) var busy = false
    var message = ""
    private weak var owner: EditingSession?
    private let work = LatestTask()
    private var playerPreviewText: String?

    var hasContent: Bool { draft != nil || context != nil }
    var modifiedDrafts: [IndividualDraft] { draft.map { $0.isModified ? [$0] : [] } ?? [] }
    func identity(in session: DocumentSession) -> SelectionIdentity? {
        if let context,isLive(in: session) { return context.identity(in: session) }
        guard let draft else { return nil }
        let kind: String
        switch draft.value.kind {
        case .block: kind = "Block template"
        case .entity: kind = EntityEffect.supports(identifier) ? "Effect template" : "Entity template"
        case .item: kind = "Item template"
        case .player: kind = "Player"
        }
        let entry = session.editing?.exportMaterials?.guide?.entry(identifier)
        let description = entry.flatMap { $0.description.isEmpty ? $0.groupDescription : $0.description } ?? "A separate object template. Placing it creates a copy; the source stays unchanged."
        return SelectionIdentity(title: identifier.hasPrefix("minecraft:") ? name : identifier,kind: kind,detail: description)
    }
    func isLive(in session: DocumentSession) -> Bool { context != nil && owner === session.editing }
    func waitUntilIdle() async { while let task = work.task { await task.value } }
    func cancel() { work.cancel(); draft?.inventory.cancel(); busy = false }
    func playerPreviewStatus(in session: DocumentSession) -> String {
        let current = context?.playerID.flatMap { session.players.draftText(for: $0) }
        if let current,current == playerPreviewText { return "Saved profile · Preview up to date" }
        return playerPreviewText == nil ? "Saved profile · No preview yet" : "Saved profile · Preview needs updating"
    }

    func setCount(_ count: Int,in session: DocumentSession) {
        mutate(in: session,count: count) { try $0.settingCount(count) }
    }

    func addBlockData(in session: DocumentSession) {
        mutate(in: session) { value in
            var copy = value
            copy.text = try SNBT.encode(.compound(["id":.string(BlockEntityType.id(for: value.state))]))
            return copy
        }
    }

    private func mutate(in session: DocumentSession,count: Int? = nil,change: @escaping @Sendable (IndividualTemplate) throws -> IndividualTemplate) {
        guard let draft,!busy,session.toolWorkspace == .individual,let editing = session.editing else { return }
        let value = draft.value,worker = editing.files,inputRevision = draft.count.revision
        busy = true
        work.start { [self] ticket in
            defer { if work.accepts(ticket) { busy = false } }
            do {
                let updated = try await worker.run { try change(value) }
                guard work.accepts(ticket),self.draft === draft,draft.matches(value),draft.count.revision == inputRevision,session.editing === editing,session.toolWorkspace == .individual else { return }
                draft.value = updated
                if let count { draft.count.accept(count) }
                refresh(in: session)
            } catch { if work.accepts(ticket),self.draft === draft,draft.matches(value),draft.count.revision == inputRevision { message = error.localizedDescription } }
        }
    }

    func browse(in session: DocumentSession) {
        editorShown = false
        cancel(); context = nil; owner = nil; instance = nil
        if let draft { show(draft,in: session) }
        else { source = "Catalog"; identifier = ""; name = "Choose an individual"; session.editing?.projections.update(nil) }
    }

    func inspect(in session: DocumentSession) {
        guard let editing = session.editing,!editing.busy,!editing.fileBusy,editing.preview == nil else { return }
        guard canReplaceTemplate else { return }
        cancel()
        editorShown = false
        owner = editing; draft = nil
        instance = InspectedInstance(in: session)
        message = ""
        source = session.documentContextTitle
        if let player = session.scenePlayer.selected {
            selectPlayer(player.id,in: session)
        } else if let entity = editing.selectedEntity {
            kind = entity.id == "minecraft:item" ? .item : .entity
            identifier = entity.referenceIdentifier; name = ObjectNames.label(entity)
            context = DataEditorContext(target: .entities,title: name)
            editing.inspectEntities(reload: false); editing.projections.showEntity(entity)
        } else if editing.selection?.volume == 1 {
            kind = .block; identifier = editing.selectionModel.selectionState?.name ?? ""; name = editing.selectionName
            context = DataEditorContext(target: .block,title: name)
            editing.inspectBlock(reload: false); editing.projections.update(editing.selectionRequest)
            let request = editing.selectionRequest
            work.start { [self] ticket in
                busy = true
                defer { if work.accepts(ticket) { busy = false } }
                await editing.waitForAction()
                await editing.selectionModel.information.wait()
                guard work.accepts(ticket),session.editing === editing,editing.selectionRequest == request,isLive(in: session) else { return }
                identifier = editing.selectionModel.selectionState?.name ?? (try? BlockState(identifier: editing.objectModel.inspectedState))?.name ?? ""
                name = editing.selectionName
            }
        } else { browse(in: session) }
        catalogKind = kind
    }

    func choose(_ identifier: String,kind: IndividualKind,in session: DocumentSession) {
        guard session.canNavigateWorkspace,session.toolWorkspace == .individual,let editing = session.editing,!editing.busy,!editing.fileBusy,editing.preview == nil else { return }
        let sameTemplate = draft?.value.kind == kind && draft?.identifier == identifier
        guard sameTemplate || canReplaceTemplate else { return }
        cancel(); catalogKind = kind
        busy = true; message = "Preparing individual…"
        let worker = editing.files
        let version = editing.structure?.clipboard.dataVersion,world = session.players.world
        let guide = editing.exportMaterials?.guide
        work.start { [self] ticket in
            defer { if work.accepts(ticket) { busy = false } }
            do {
                let value = try await worker.run {
                    let version = try version ?? world.map { try WorldMetadata.read($0.appendingPathComponent("level.dat"))["Data"]?["DataVersion"]?.integer ?? MinecraftTarget.dataVersion } ?? MinecraftTarget.dataVersion
                    let value = try IndividualTemplate.create(kind: kind,identifier: identifier,dataVersion: version)
                    _ = try value.clipboard()
                    return value
                }
                guard work.accepts(ticket),session.editing === editing,session.toolWorkspace == .individual else { return }
                if let draft,draft.value.kind == kind,draft.identifier == identifier,draft.value.dataVersion == value.dataVersion { show(draft,in: session); return }
                let draft = IndividualDraft(value: value,source: "Catalog",name: guide?.entry(identifier)?.name ?? ObjectNames.display(identifier),identifier: identifier)
                show(draft,in: session)
            } catch { if work.accepts(ticket) { message = error.localizedDescription } }
        }
    }

    private func show(_ draft: IndividualDraft,in session: DocumentSession) {
        guard self.draft === draft || canReplaceTemplate else { return }
        self.draft = draft; context = nil; owner = nil; instance = nil
        kind = draft.value.kind; source = draft.source; name = draft.name; identifier = draft.identifier; message = draft.message
        draft.clearPreview()
        session.editing?.projections.update(nil)
        if !draft.count.hasChanges,!draft.inventory.hasChanges,!draft.properties.hasChanges { refresh(in: session) }
    }

    func resume(_ draft: IndividualDraft,in session: DocumentSession) {
        guard session.canNavigateWorkspace,session.toolWorkspace == .individual,let editing = session.editing,!editing.busy,!editing.fileBusy,editing.preview == nil else { return }
        guard self.draft === draft else { return }
        cancel()
        catalogKind = draft.value.kind
        show(draft,in: session)
    }

    private var canReplaceTemplate: Bool {
        guard draft?.isModified != true else {
            message = "The current template has changes. Keep editing it or discard the template before choosing another object."
            return false
        }
        return true
    }

    func discardTemplate(in session: DocumentSession) {
        guard !busy,session.toolWorkspace == .individual else { return }
        cancel(); draft = nil; context = nil; owner = nil; instance = nil
        source = "Catalog"; identifier = ""; name = "Choose an individual"; message = "Template discarded"
        session.editing?.projections.update(nil)
    }

    func refresh(in session: DocumentSession) {
        guard let draft,let editing = session.editing else { return }
        let value = draft.value,worker = editing.files,count = draft.count
        busy = true
        work.start { [self] ticket in
            defer { if work.accepts(ticket) { busy = false } }
            var expected = value
            do {
                guard work.accepts(ticket),self.draft === draft,draft.matches(value),draft.count.revision == count.revision,session.editing === editing,session.toolWorkspace == .individual else { return }
                try await draft.properties.acceptAll(current: { self.draft === draft && session.editing === editing ? draft.value.text : "" },accept: { draft.value.text = $0 })
                try await draft.inventory.acceptAll(current: { self.draft === draft && session.editing === editing ? draft.value.text : "" },accept: { draft.value.text = $0 })
                guard work.accepts(ticket),self.draft === draft,draft.value.state == value.state,draft.count.revision == count.revision,session.editing === editing,session.toolWorkspace == .individual else { return }
                expected = draft.value
                let value = expected
                let prepared = try await worker.run {
                    let updated = try count.preparing(value)
                    var accepted = count
                    try accepted.accept(updated)
                    return (updated,try updated.clipboard(),accepted)
                }
                guard work.accepts(ticket),self.draft === draft,draft.matches(value),draft.count.revision == count.revision,!draft.inventory.hasChanges,!draft.properties.hasChanges,session.editing === editing,session.toolWorkspace == .individual else { return }
                draft.value = prepared.0
                draft.count = prepared.2
                editing.projections.showVirtual(prepared.1)
                draft.acceptPreview(prepared.0)
                let id = value.kind == .block ? value.state.name : (try WorldEntity.read(.list(type: 10,prepared.1.entities ?? [])).first?.referenceIdentifier ?? draft.identifier)
                identifier = id; draft.identifier = id
                name = editing.exportMaterials?.guide?.entry(id)?.name ?? ObjectNames.display(id); draft.name = name
                message = "Preview updated"
                draft.message = message
            } catch {
                guard work.accepts(ticket),self.draft === draft,draft.matches(expected),draft.count.revision == count.revision else { return }
                message = error is CancellationError ? "Preview update cancelled. Your input is kept." : error.localizedDescription
                draft.message = message
                if !(error is CancellationError) { session.issues.report("Update preview · "+draft.name+": "+message,code: "individual.preview",operation: nil) }
            }
        }
    }

    func canEditCopy(in session: DocumentSession) -> Bool {
        isLive(in: session) && kind != .player && (kind != .block || session.editing?.objectModel.inspectedObject == true)
    }

    func useSelectedBlock(in session: DocumentSession) {
        guard isLive(in: session),kind == .block,let editing = session.editing,let state = editing.selectionModel.selectionState else { return }
        session.choosePaletteTab(.blocks)
        editing.chooseMaterial(state.identifier)
        editing.brushModel.placeBlocks = true
        session.choosePointerTool(.paint)
    }

    func editCopy(in session: DocumentSession) {
        guard canEditCopy(in: session),let editing = session.editing,let request = editing.selectionRequest,
              !editing.busy,!editing.fileBusy,editing.preview == nil else { return }
        cancel(); busy = true
        let worker = editing.files
        let point = request.selection.lower
        let kind = kind,source = source+" · \(point.x), \(point.y), \(point.z)",name = name,identifier = identifier
        let text = kind == .block ? editing.objectModel.objectNBT : editing.objectModel.entitiesNBT
        work.start { [self] ticket in
            defer { if work.accepts(ticket) { busy = false } }
            do {
                guard work.accepts(ticket),session.editing === editing,session.toolWorkspace == .individual else { return }
                guard kind == .block ? editing.objectModel.objectNBT == text : editing.objectModel.entitiesNBT == text else {
                    message = "The source data changed. Use Edit a copy again to include the latest edits."
                    return
                }
                let input = try await editing.acceptInventoryInput(for: kind == .block ? .block(point) : .entities(request))
                let captured = try await editing.document.readSelection(request)
                let value = try await worker.run {
                    var value = try IndividualTemplate.copy(kind == .block ? captured.value.withoutEntities : captured.value,kind: kind)
                    if kind == .block { value.text = input.text }
                    else if let root = try SNBT.decode(input.text)["Entities"]?.items.first { value.text = try SNBT.encode(root) }
                    return value
                }
                guard work.accepts(ticket),session.editing === editing,editing.selectionRequest == request,session.toolWorkspace == .individual else { return }
                guard kind == .block ? editing.objectModel.objectNBT == input.text : editing.objectModel.entitiesNBT == input.text else {
                    message = "The source data changed. Use Edit a copy again to include the latest edits."
                    return
                }
                show(IndividualDraft(value: value,source: "Copy · "+source,name: name,identifier: identifier),in: session)
            } catch { if work.accepts(ticket) { message = error.localizedDescription } }
        }
    }

    @discardableResult func editItemCopy(_ copy: InventoryItemCopy,source: String,in session: DocumentSession) -> Bool {
        guard !busy,WorkspaceCommand.individual.enabled(in: session),canReplaceTemplate else { return false }
        cancel()
        if session.toolWorkspace != .individual { session.showWorkspace(.tools(.individual)) }
        catalogKind = .item
        let name = session.editing?.exportMaterials?.guide?.entry(copy.identifier)?.name ?? ObjectNames.display(copy.identifier)
        show(IndividualDraft(value: copy.template,source: "Copy · "+source+" · "+copy.pathText,name: name,identifier: copy.identifier),in: session)
        return true
    }

    func selectPlayer(_ id: String,in session: DocumentSession) {
        guard session.canNavigateWorkspace,session.toolWorkspace == .individual,let editing = session.editing,!editing.busy,!editing.fileBusy,editing.preview == nil else { return }
        guard canReplaceTemplate else { return }
        cancel(); catalogKind = .player; busy = true
        message = "Reading saved profile…"
        work.start { [self] ticket in
            defer { if work.accepts(ticket) { busy = false } }
            await session.players.loadIfNeeded()
            guard work.accepts(ticket),session.editing === editing,session.toolWorkspace == .individual else { return }
            let selected = await session.players.choose(id)
            guard work.accepts(ticket),session.editing === editing,session.toolWorkspace == .individual else { return }
            guard selected,let player = session.players.selected else {
                message = session.players.status
                return
            }
            draft = nil; kind = .player; owner = editing
            instance = InspectedInstance(in: session,player: player)
            name = player.name; identifier = "minecraft:player"
            source = "World · "+player.world.lastPathComponent+" · "+player.file.lastPathComponent
            context = DataEditorContext(target: .player,title: name,playerID: id)
            message = "Profile loaded"
            playerPreviewText = nil
            editing.projections.update(nil)
            refreshPlayer(in: session)
        }
    }

    func refreshPlayer(in session: DocumentSession) {
        guard session.toolWorkspace == .individual,isLive(in: session),let context,let id = context.playerID,
              session.players.chosen == id,let text = session.players.draftText(for: id),let editing = session.editing else { return }
        let worker = editing.files
        busy = true
        work.start { [self] ticket in
            defer { if work.accepts(ticket) { busy = false } }
            do {
                guard work.accepts(ticket),self.context?.id == context.id,session.editing === editing,session.players.draftText(for: id) == text else { return }
                try await session.players.acceptInventoryInput(for: id)
                guard work.accepts(ticket),self.context?.id == context.id,session.editing === editing,let text = session.players.draftText(for: id) else { return }
                let entity = try await worker.run {
                    guard case .compound(var fields) = try SNBT.decode(text) else { throw WorldError.invalid("Player data must be a compound") }
                    fields["id"] = .string("minecraft:player")
                    return try WorldEntity.read(.list(type: 10,[.compound(fields)])).first
                }
                guard work.accepts(ticket),self.context?.id == context.id,session.editing === editing,
                      session.players.chosen == id,session.players.draftText(for: id) == text,let entity else { return }
                editing.projections.showEntity(entity)
                playerPreviewText = text
                message = "Preview updated"
            } catch { if work.accepts(ticket),self.context?.id == context.id,session.players.draftText(for: id) == text { message = error.localizedDescription } }
        }
    }

    private func placementEditor(in session: DocumentSession,target: IndividualPlacementTarget) -> DocumentSession? {
        switch target {
        case .current: return session
        case .world:
            guard let editing = session.applicationRoot.editing,editing.structure == nil else { return nil }
            return session.applicationRoot
        case .structure: return session.editing?.structure != nil ? session : session.applicationRoot.workshop.editor
        }
    }

    func canPlace(in session: DocumentSession,target: IndividualPlacementTarget = .current) -> Bool {
        guard draft != nil,!busy,session.canNavigateWorkspace,session.sheet == nil,session.toolWorkspace == .individual,
              let editing = session.editing,!editing.busy,!editing.fileBusy,editing.preview == nil,
              let target = placementEditor(in: session,target: target),target.canNavigateWorkspace,target.sheet == nil,
              let destination = target.editing,!destination.busy,!destination.fileBusy,destination.preview == nil,
              !destination.brushModel.strokeActive,!target.entityTransform.hasPlayerPreview else { return false }
        return true
    }

    func place(in session: DocumentSession,target placementTarget: IndividualPlacementTarget = .current) {
        guard canPlace(in: session,target: placementTarget) else { return }
        guard let draft,!busy,let editing = session.editing,!editing.busy,!editing.fileBusy,editing.preview == nil else { return }
        let root = session.applicationRoot
        let target = placementEditor(in: session,target: placementTarget)
        guard let target,let destination = target.editing,!destination.busy,!destination.fileBusy,destination.preview == nil else { return }
        let value = draft.value,worker = editing.files,count = draft.count
        let navigation = session.workspaceRevision,targetNavigation = target.workspaceRevision,activeEditor = root.workshop.activeEditor
        busy = true
        work.start { [self] ticket in
            defer { if work.accepts(ticket) { busy = false } }
            var expected = value
            do {
                guard work.accepts(ticket),self.draft === draft,draft.matches(value),draft.count.revision == count.revision,session.editing === editing,session.toolWorkspace == .individual else { return }
                try await draft.properties.acceptAll(current: { self.draft === draft && session.editing === editing ? draft.value.text : "" },accept: { draft.value.text = $0 })
                try await draft.inventory.acceptAll(current: { self.draft === draft && session.editing === editing ? draft.value.text : "" },accept: { draft.value.text = $0 })
                guard work.accepts(ticket),self.draft === draft,draft.value.state == value.state,draft.count.revision == count.revision,session.editing === editing,session.toolWorkspace == .individual else { return }
                expected = draft.value
                let value = expected
                let prepared = try await worker.run {
                    let updated = try count.preparing(value)
                    var accepted = count
                    try accepted.accept(updated)
                    return (updated,try updated.clipboard(),accepted)
                }
                guard work.accepts(ticket),self.draft === draft,draft.matches(value),draft.count.revision == count.revision,!draft.inventory.hasChanges,!draft.properties.hasChanges,session.editing === editing,target.editing === destination,
                      session.toolWorkspace == .individual,session.canNavigateWorkspace,session.sheet == nil,target.canNavigateWorkspace,target.sheet == nil,
                      session.workspaceRevision == navigation,target.workspaceRevision == targetNavigation,root.workshop.activeEditor === activeEditor else { return }
                guard !destination.busy,!destination.fileBusy,destination.preview == nil,!destination.brushModel.strokeActive,
                      !target.entityTransform.hasPlayerPreview else { throw WorldError.invalid("Apply or cancel the destination preview before placing an individual") }
                try target.placeCopy(prepared.1,blocks: !prepared.1.isEntityOnly,creatures: prepared.1.isEntityOnly)
                draft.value = prepared.0
                draft.count = prepared.2
                if target !== session { session.releaseInput(); root.workshop.active = target !== root }
                target.startSelecting()
            } catch { if work.accepts(ticket),self.draft === draft,draft.matches(expected),draft.count.revision == count.revision { message = error.localizedDescription } }
        }
    }
}
