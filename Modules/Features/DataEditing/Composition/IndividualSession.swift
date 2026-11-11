import Concurrency
import DataEditing
import DataUI
import Document
import Editing
import Formats
import Foundation
import MapsCore
import Meshing
import Minecraft
import Observation
import Voxel
import WorldFiles
import WorldModel

enum IndividualPlacementTarget { case current, world, structure }

@Observable @MainActor final class IndividualDraft {
    let id = UUID()
    var value: IndividualTemplate
    let source: String
    var name: String
    var identifier: String
    var message = ""
    var failure: String?
    var count: IndividualCountInput
    let inventory: InventoryInputSession
    let properties: NBTPropertiesInputSession
    let tree: NBTTreeInput
    private let initialText: String
    private let initialState: BlockState
    private var previewedText: String?
    private var previewedState: BlockState?
    var isModified: Bool {
        !value.text.utf8.elementsEqual(initialText.utf8) || value.state != initialState || count.hasChanges || inventory.hasChanges || properties.hasChanges
            || tree.hasChanges
    }
    var previewIsCurrent: Bool {
        previewedText?.utf8.elementsEqual(value.text.utf8) == true && previewedState == value.state && !count.hasChanges && !inventory.hasChanges
            && !properties.hasChanges && !tree.hasChanges
    }
    var previewStatus: String {
        previewIsCurrent ? "Template · Preview up to date" : previewedText == nil ? "Template · No preview yet" : "Template · Preview needs updating"
    }
    func matches(_ snapshot: IndividualTemplate) -> Bool { value.text.utf8.elementsEqual(snapshot.text.utf8) && value.state == snapshot.state }
    func clearPreview() {
        previewedText = nil
        previewedState = nil
    }
    func acceptPreview(_ snapshot: IndividualTemplate) {
        previewedText = snapshot.text
        previewedState = snapshot.state
    }
    init(value: IndividualTemplate, source: String, name: String, identifier: String) {
        self.value = value
        self.source = source
        self.name = name
        self.identifier = identifier
        initialText = value.text
        initialState = value.state
        let roots = NBTRootSession()
        inventory = InventoryInputSession(roots: roots)
        properties = NBTPropertiesInputSession(roots: roots)
        tree = NBTTreeInput(roots: roots)
        let stack = value.baseline?["Item"] ?? value.baseline?["item"]
        count = IndividualCountInput(ItemStackSchema.countTag(in: stack)?.integer ?? 1)
    }
}

@Observable @MainActor final class IndividualSession {
    private(set) var kind = IndividualKind.block
    var catalogKind = IndividualKind.block
    var editorShown = false
    var editorTab = DataEditorTab.properties
    private(set) var draft: IndividualDraft?
    private(set) var source = "Catalog"
    private(set) var identifier = ""
    private(set) var name = "Choose an individual"
    private(set) var busy = false
    var message = ""
    private let work = LatestTask()

    var hasContent: Bool { draft != nil }
    var modifiedDrafts: [IndividualDraft] { draft.map { $0.isModified ? [$0] : [] } ?? [] }
    func identity(in session: DocumentSession) -> SelectionIdentity? {
        guard let draft else { return nil }
        let kind: String
        switch draft.value.kind {
        case .block: kind = "Block template"
        case .entity: kind = EntityEffect.supports(identifier) ? "Effect template" : "Entity template"
        case .item: kind = "Item template"
        case .player: kind = "Player"
        }
        let entry = session.editing?.exportMaterials?.guide?.entry(identifier)
        let description =
            entry.flatMap { $0.description.isEmpty ? $0.groupDescription : $0.description }
            ?? "A separate object template. Placing it creates a copy; the source stays unchanged."
        return SelectionIdentity(title: identifier.hasPrefix("minecraft:") ? name : identifier, kind: kind, detail: description)
    }
    func waitUntilIdle() async { while let task = work.task { await task.value } }
    func cancel() {
        work.cancel()
        draft?.inventory.cancel()
        draft?.tree.cancel()
        busy = false
    }

    func addBlockData(in session: DocumentSession) {
        mutate(in: session) { value in
            var copy = value
            copy.text = try SNBT.encode(.compound(["id": .string(BlockEntityType.id(for: value.state))]))
            return copy
        }
    }

    private func mutate(in session: DocumentSession, change: @escaping @Sendable (IndividualTemplate) throws -> IndividualTemplate) {
        guard let draft, !busy, session.templateFieldsShown, let editing = session.editing else { return }
        let value = draft.value
        let worker = editing.files
        let inputRevision = draft.count.revision
        busy = true
        work.start { [self] ticket in
            defer { if work.accepts(ticket) { busy = false } }
            do {
                let updated = try await worker.run { try change(value) }
                guard work.accepts(ticket), self.draft === draft, draft.matches(value), draft.count.revision == inputRevision, session.editing === editing,
                    session.templateFieldsShown
                else { return }
                draft.value = updated
                refresh(in: session)
            } catch {
                if work.accepts(ticket), self.draft === draft, draft.matches(value), draft.count.revision == inputRevision {
                    message = error.localizedDescription
                }
            }
        }
    }

    func choose(_ identifier: String, kind: IndividualKind, in session: DocumentSession) {
        guard session.canNavigateWorkspace, session.templateFieldsShown, let editing = session.editing, !editing.busy, !editing.fileBusy, editing.preview == nil
        else { return }
        let sameTemplate = draft?.value.kind == kind && draft?.identifier == identifier
        guard sameTemplate || canReplaceTemplate else { return }
        cancel()
        catalogKind = kind
        busy = true
        message = "Preparing individual…"
        let worker = editing.files
        let navigation = session.workspaceRevision
        let version = editing.structure?.clipboard.dataVersion
        let world = session.players.world
        let materials = editing.exportMaterials
        let guide = materials?.guide
        work.start { [self] ticket in
            defer { if work.accepts(ticket) { busy = false } }
            do {
                let value = try await worker.run {
                    let version =
                        try version ?? world.map {
                            try WorldMetadata.read($0.appendingPathComponent("level.dat"))["Data"]?["DataVersion"]?.integer ?? MinecraftTarget.dataVersion
                        } ?? MinecraftTarget.dataVersion
                    let catalog = materials?.blockCatalog
                    let value = try IndividualTemplate.create(kind: kind, identifier: identifier, dataVersion: version, catalog: catalog)
                    _ = try value.clipboard(catalog: catalog)
                    return value
                }
                guard work.accepts(ticket), session.editing === editing, session.templateFieldsShown,
                    session.canNavigateWorkspace, session.workspaceRevision == navigation, editing.exportMaterials?.identity == materials?.identity
                else { return }
                if let draft, draft.value.kind == kind, draft.identifier == identifier, draft.value.dataVersion == value.dataVersion {
                    show(draft, in: session)
                    return
                }
                let draft = IndividualDraft(
                    value: value, source: "Catalog", name: guide?.entry(identifier)?.name ?? ObjectNames.display(identifier), identifier: identifier)
                show(draft, in: session)
            } catch is CancellationError {} catch {
                if work.accepts(ticket), session.editing === editing, session.templateFieldsShown, session.canNavigateWorkspace,
                    session.workspaceRevision == navigation, editing.exportMaterials?.identity == materials?.identity
                {
                    message = error.localizedDescription
                    session.issues.report("Choose individual · " + identifier + ": " + message, code: "individual.choose", operation: nil)
                }
            }
        }
    }

    private func show(_ draft: IndividualDraft, in session: DocumentSession) {
        guard self.draft === draft || canReplaceTemplate else { return }
        self.draft = draft
        kind = draft.value.kind
        source = draft.source
        name = draft.name
        identifier = draft.identifier
        message = draft.message
        draft.clearPreview()
        if !draft.count.hasChanges, !draft.inventory.hasChanges, !draft.properties.hasChanges, !draft.tree.hasChanges { refresh(in: session) }
    }

    func resume(_ draft: IndividualDraft, in session: DocumentSession) {
        guard session.canNavigateWorkspace, session.templateFieldsShown, let editing = session.editing, !editing.busy, !editing.fileBusy, editing.preview == nil
        else { return }
        guard self.draft === draft else { return }
        cancel()
        catalogKind = draft.value.kind
        show(draft, in: session)
    }

    private var canReplaceTemplate: Bool {
        guard draft?.isModified != true else {
            message = "The current template has changes. Keep editing it or discard the template before choosing another object."
            return false
        }
        return true
    }

    func discardTemplate(in session: DocumentSession) {
        guard !busy, session.templateFieldsShown else { return }
        cancel()
        draft = nil
        source = "Catalog"
        identifier = ""
        name = "Choose an individual"
        message = "Template discarded"
    }

    func refresh(in session: DocumentSession) {
        guard let draft, let editing = session.editing else { return }
        let value = draft.value
        let count = draft.count
        let materials = editing.exportMaterials
        let navigation = session.workspaceRevision
        busy = true
        work.start { [self] ticket in
            defer { if work.accepts(ticket) { busy = false } }
            var expected = value
            do {
                guard
                    let prepared = try await prepare(
                        draft, in: session, editing: editing, ticket: ticket, count: count, catalog: materials?.blockCatalog,
                        expected: &expected)
                else { return }
                let value = expected
                guard work.accepts(ticket), self.draft === draft, draft.matches(value), draft.count.revision == count.revision, !draft.inventory.hasChanges,
                    !draft.properties.hasChanges, !draft.tree.hasChanges, session.editing === editing, session.templateFieldsShown,
                    session.workspaceRevision == navigation, editing.exportMaterials?.identity == materials?.identity
                else { return }
                if let root = prepared.root, !prepared.value.text.utf8.elementsEqual(value.text.utf8) {
                    draft.properties.roots.remember(root, text: prepared.value.text, replacing: value.text)
                }
                draft.value = prepared.value
                draft.count = prepared.count
                draft.acceptPreview(prepared.value)
                let id =
                    value.kind == .block
                    ? value.state.name
                    : (try WorldEntity.read(.list(type: 10, prepared.clipboard.entities ?? [])).first?.referenceIdentifier ?? draft.identifier)
                identifier = id
                draft.identifier = id
                name = editing.exportMaterials?.guide?.entry(id)?.name ?? ObjectNames.display(id)
                draft.name = name
                message = "Copy validated"
                draft.message = message
                draft.failure = nil
            } catch {
                guard work.accepts(ticket), self.draft === draft, draft.matches(expected), draft.count.revision == count.revision,
                    session.editing === editing, session.templateFieldsShown, session.workspaceRevision == navigation,
                    editing.exportMaterials?.identity == materials?.identity
                else { return }
                message = error is CancellationError ? "Preview update cancelled. Your input is kept." : error.localizedDescription
                draft.message = message
                draft.failure = error is CancellationError ? nil : message
                if !(error is CancellationError) {
                    draft.clearPreview()
                    session.issues.report("Update preview · " + draft.name + ": " + message, code: "individual.preview", operation: nil)
                }
            }
        }
    }

    private func prepare(
        _ draft: IndividualDraft, in session: DocumentSession, editing: EditingSession, ticket: LatestTask.Ticket, count: IndividualCountInput,
        catalog: Result<BlockCatalog, Error>?, expected: inout IndividualTemplate
    ) async throws -> (value: IndividualTemplate, clipboard: BlockClipboard, count: IndividualCountInput, root: NBT?)? {
        guard work.accepts(ticket), self.draft === draft, draft.matches(expected), draft.count.revision == count.revision, session.editing === editing,
            session.templateFieldsShown
        else { return nil }
        try await draft.tree.acceptAll(
            worker: editing.files,
            current: { self.draft === draft && session.editing === editing ? draft.value.text : "" }, accept: { draft.value.text = $0 })
        try await draft.properties.acceptAll(
            current: { self.draft === draft && session.editing === editing ? draft.value.text : "" }, accept: { draft.value.text = $0 })
        try await draft.inventory.acceptAll(
            current: { self.draft === draft && session.editing === editing ? draft.value.text : "" }, accept: { draft.value.text = $0 })
        guard work.accepts(ticket), self.draft === draft, draft.value.state == expected.state, draft.count.revision == count.revision,
            session.editing === editing, session.templateFieldsShown
        else { return nil }
        expected = draft.value
        let value = expected
        if value.kind != .item {
            return try await editing.files.run {
                (value, try value.clipboard(catalog: catalog), count, nil)
            }
        }
        if count.hasChanges, let problem = count.problem(dataVersion: value.dataVersion) {
            return try await editing.files.run { throw WorldError.invalid(problem) }
        }
        let root = try await draft.properties.roots.read(value.text, worker: editing.files)
        return try await editing.files.run {
            let updated = try count.preparing(value, root: root)
            var accepted = count
            if let amount = IndividualCountInput.amount(in: updated.root) { accepted.accept(amount) }
            return (updated.value, try updated.value.clipboard(root: updated.root, catalog: catalog), accepted, updated.root)
        }
    }

    @discardableResult func editItemCopy(_ copy: InventoryItemCopy, source: String, in session: DocumentSession) -> Bool {
        guard !busy, session.canChangeEditorMode, canReplaceTemplate else { return false }
        cancel()
        session.openTemplateFields()
        catalogKind = .item
        let name = session.editing?.exportMaterials?.guide?.entry(copy.identifier)?.name ?? ObjectNames.display(copy.identifier)
        show(IndividualDraft(value: copy.template, source: "Copy · " + source + " · " + copy.pathText, name: name, identifier: copy.identifier), in: session)
        return true
    }

    private func placementEditor(in session: DocumentSession, target: IndividualPlacementTarget) -> DocumentSession? {
        switch target {
        case .current: return session
        case .world:
            guard let editing = session.applicationRoot.editing, editing.structure == nil else { return nil }
            return session.applicationRoot
        case .structure: return session.isIsolatedWorkspace ? session : session.applicationRoot.isolatedDocument
        }
    }

    func canPlace(in session: DocumentSession, target: IndividualPlacementTarget = .current) -> Bool {
        guard draft != nil, !busy, session.canNavigateWorkspace, session.sheet == nil, session.templateFieldsShown,
            let editing = session.editing, !editing.busy, !editing.fileBusy,
            let target = placementEditor(in: session, target: target), target.canNavigateWorkspace, target.sheet == nil,
            let destination = target.editing, !destination.busy, !destination.fileBusy, destination.preview == nil,
            !destination.brushModel.strokeActive, !target.entityTransform.hasPlayerPreview
        else { return false }
        return true
    }

    func place(in session: DocumentSession, target placementTarget: IndividualPlacementTarget = .current) {
        guard canPlace(in: session, target: placementTarget) else { return }
        guard let draft, !busy, let editing = session.editing, !editing.busy, !editing.fileBusy else { return }
        let root = session.applicationRoot
        let target = placementEditor(in: session, target: placementTarget)
        guard let target, let destination = target.editing, !destination.busy, !destination.fileBusy, destination.preview == nil else { return }
        let value = draft.value
        let count = draft.count
        let navigation = session.workspaceRevision
        let targetNavigation = target.workspaceRevision
        let activeEditor = root.workshop.activeEditor
        let materials = editing.exportMaterials
        busy = true
        work.start { [self] ticket in
            defer { if work.accepts(ticket) { busy = false } }
            var expected = value
            do {
                guard
                    let prepared = try await prepare(
                        draft, in: session, editing: editing, ticket: ticket, count: count, catalog: materials?.blockCatalog,
                        expected: &expected)
                else { return }
                let value = expected
                guard work.accepts(ticket), self.draft === draft, draft.matches(value), draft.count.revision == count.revision, !draft.inventory.hasChanges,
                    !draft.properties.hasChanges, !draft.tree.hasChanges, session.editing === editing, target.editing === destination,
                    session.templateFieldsShown, session.canNavigateWorkspace, session.sheet == nil, target.canNavigateWorkspace, target.sheet == nil,
                    session.workspaceRevision == navigation, target.workspaceRevision == targetNavigation, root.workshop.activeEditor === activeEditor,
                    editing.exportMaterials?.identity == materials?.identity
                else { return }
                guard !destination.busy, !destination.fileBusy, destination.preview == nil, !destination.brushModel.strokeActive,
                    !target.entityTransform.hasPlayerPreview
                else { throw WorldError.invalid("Apply or cancel the destination preview before placing an individual") }
                try target.placeCopy(prepared.clipboard, blocks: !prepared.clipboard.isEntityOnly, creatures: prepared.clipboard.isEntityOnly)
                if let root = prepared.root, !prepared.value.text.utf8.elementsEqual(value.text.utf8) {
                    draft.properties.roots.remember(root, text: prepared.value.text, replacing: value.text)
                }
                draft.value = prepared.value
                draft.count = prepared.count
                if target !== session {
                    session.releaseInput(preservingPreview: true)
                    if target === root { root.workshop.resume(root) } else { root.workshop.resumeIsolation(from: session) }
                }
                draft.failure = nil
                session.templateFieldsShown = false
                target.startSelecting()
            } catch {
                if work.accepts(ticket), self.draft === draft, draft.matches(expected), draft.count.revision == count.revision,
                    session.editing === editing, target.editing === destination, session.templateFieldsShown,
                    session.workspaceRevision == navigation, target.workspaceRevision == targetNavigation, root.workshop.activeEditor === activeEditor,
                    editing.exportMaterials?.identity == materials?.identity
                {
                    message = error.localizedDescription
                    draft.failure = error is CancellationError ? nil : message
                    if !(error is CancellationError) {
                        draft.clearPreview()
                        session.issues.report("Place copy · " + draft.name + ": " + message, code: "individual.place", operation: nil)
                    }
                }
            }
        }
    }
}
