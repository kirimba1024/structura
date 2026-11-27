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
import WorldModel

enum IndividualPlacementTarget { case current, world, structure }

@Observable @MainActor final class IndividualSession {
    private(set) var kind = IndividualKind.block
    var catalogKind = IndividualKind.block
    var editorShown = false
    var editorTab = DataEditorTab.properties
    private(set) var draft: IndividualInput?
    private(set) var source = "Catalog"
    private(set) var identifier = ""
    private(set) var name = "Choose an individual"
    private(set) var busy = false
    var message = ""
    private let work = LatestTask()

    var hasContent: Bool { draft != nil }
    var modifiedDrafts: [IndividualInput] { draft.map { $0.isModified ? [$0] : [] } ?? [] }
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
        draft?.cancel()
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
        let version = editing.structure?.clipboard.dataVersion ?? editing.worldDataVersion ?? MinecraftTarget.dataVersion
        let materials = editing.exportMaterials
        let guide = materials?.guide
        work.start { [self] ticket in
            defer { if work.accepts(ticket) { busy = false } }
            do {
                let value = try await worker.run {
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
                let draft = IndividualInput(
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

    private func show(_ draft: IndividualInput, in session: DocumentSession) {
        guard self.draft === draft || canReplaceTemplate else { return }
        self.draft = draft
        kind = draft.value.kind
        source = draft.source
        name = draft.name
        identifier = draft.identifier
        message = draft.message
        draft.clearPreview()
        if !draft.count.hasChanges, !draft.hasPendingFields { refresh(in: session) }
    }

    func resume(_ draft: IndividualInput, in session: DocumentSession) {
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
        let input = draft.snapshot
        let materials = editing.exportMaterials
        let navigation = session.workspaceRevision
        busy = true
        work.start { [self] ticket in
            defer { if work.accepts(ticket) { busy = false } }
            var expected = input
            do {
                guard
                    let prepared = try await prepare(
                        draft, in: session, editing: editing, ticket: ticket, catalog: materials?.blockCatalog,
                        expected: &expected)
                else { return }
                let value = expected.value
                guard work.accepts(ticket), self.draft === draft, draft.matches(expected), !draft.hasPendingFields, session.editing === editing,
                    session.templateFieldsShown,
                    session.workspaceRevision == navigation, editing.exportMaterials?.identity == materials?.identity
                else { return }
                guard draft.accept(prepared, previewing: true) else { return }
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
                guard work.accepts(ticket), self.draft === draft, draft.matches(expected),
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
        _ draft: IndividualInput, in session: DocumentSession, editing: EditingSession, ticket: LatestTask.Ticket,
        catalog: Result<BlockCatalog, Error>?, expected: inout IndividualInput.Snapshot
    ) async throws -> IndividualInput.Prepared? {
        try await draft.prepare(worker: editing.files, catalog: catalog, expected: &expected) {
            self.work.accepts(ticket) && self.draft === draft && session.editing === editing && session.templateFieldsShown
        }
    }

    @discardableResult func editItemCopy(_ copy: InventoryItemCopy, source: String, in session: DocumentSession) -> Bool {
        guard !busy, session.canChangeEditorMode, canReplaceTemplate else { return false }
        cancel()
        session.openTemplateFields()
        catalogKind = .item
        let name = session.editing?.exportMaterials?.guide?.entry(copy.identifier)?.name ?? ObjectNames.display(copy.identifier)
        show(IndividualInput(value: copy.template, source: "Copy · " + source + " · " + copy.pathText, name: name, identifier: copy.identifier), in: session)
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
        let input = draft.snapshot
        let navigation = session.workspaceRevision
        let targetNavigation = target.workspaceRevision
        let activeEditor = root.workshop.activeEditor
        let materials = editing.exportMaterials
        busy = true
        work.start { [self] ticket in
            defer { if work.accepts(ticket) { busy = false } }
            var expected = input
            do {
                guard
                    let prepared = try await prepare(
                        draft, in: session, editing: editing, ticket: ticket, catalog: materials?.blockCatalog,
                        expected: &expected)
                else { return }
                guard work.accepts(ticket), self.draft === draft, draft.matches(expected), !draft.hasPendingFields, session.editing === editing,
                    target.editing === destination,
                    session.templateFieldsShown, session.canNavigateWorkspace, session.sheet == nil, target.canNavigateWorkspace, target.sheet == nil,
                    session.workspaceRevision == navigation, target.workspaceRevision == targetNavigation, root.workshop.activeEditor === activeEditor,
                    editing.exportMaterials?.identity == materials?.identity
                else { return }
                guard !destination.busy, !destination.fileBusy, destination.preview == nil, !destination.brushModel.strokeActive,
                    !target.entityTransform.hasPlayerPreview
                else { throw WorldError.invalid("Apply or cancel the destination preview before placing an individual") }
                try target.placeCopy(prepared.clipboard, blocks: !prepared.clipboard.isEntityOnly, creatures: prepared.clipboard.isEntityOnly)
                guard draft.accept(prepared) else { return }
                if target !== session {
                    session.releaseInput(preservingPreview: true)
                    if target === root { root.workshop.resume(root) } else { root.workshop.resumeIsolation(from: session) }
                }
                draft.failure = nil
                session.templateFieldsShown = false
                target.startSelecting()
            } catch {
                if work.accepts(ticket), self.draft === draft, draft.matches(expected),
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
