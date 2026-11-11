import Document
import Editing
import Formats
import Voxel
import WorldModel

@MainActor struct InspectedInstance {
    private(set) weak var owner: DocumentSession?
    private(set) weak var editing: EditingSession?
    let dimension: String
    let request: SelectionRequest?
    let state: BlockState?
    let player: PlayerData?

    init?(in session: DocumentSession, player: PlayerData? = nil) {
        guard let editing = session.editing, editing.virtualStructure == nil else { return nil }
        let player = player ?? session.scenePlayer.selected
        let request = editing.selectionRequest ?? editing.structure.flatMap { _ in editing.documentBounds.map { SelectionRequest(selection: $0) } }
        guard request != nil || player != nil else { return nil }
        owner = session
        self.editing = editing
        dimension = session.dimensionID
        self.request = player == nil ? request : nil
        state = editing.selectionModel.selectionState
        self.player = player
    }

    var unavailable: String? {
        guard let owner, let editing, !owner.closing, !editing.retired, owner.editing === editing, owner.dimensionID == dimension else {
            return "The source document is no longer open."
        }
        if editing.busy || editing.fileBusy || owner.workshop.busy { return "Wait for the current operation to finish." }
        if owner.sheet != nil { return "Close the current dialog before selecting the source instance." }
        if editing.preview != nil || editing.brushModel.strokeActive || owner.entityTransform.hasPlayerPreview {
            return "Apply or cancel the current preview first."
        }
        return nil
    }
}

extension DocumentSession {
    @discardableResult func activateInstance(_ instance: InspectedInstance, frame: Bool) -> Task<Void, Never>? {
        if let reason = instance.unavailable {
            reportInstanceUnavailable(reason)
            return nil
        }
        guard sheet == nil else {
            reportInstanceUnavailable("Close the current dialog before selecting the source instance.")
            return nil
        }
        guard canNavigateWorkspace, let owner = instance.owner, let editing = instance.editing, owner.canNavigateWorkspace,
            application === owner.application
        else { return nil }
        let navigation = workspaceRevision
        let sourceNavigation = owner.workspaceRevision
        let input = sceneInputRevision
        let sourceInput = owner.sceneInputRevision
        let sourceCamera = owner.cameraPresentation
        let active = workshop.activeEditor
        let selection = editing.selectionModel.targetVersion
        var playerRevision = owner.scenePlayer.revision
        let initialCamera = cameraPresentation
        framing.cancel()
        owner.framing.cancel()
        framingMessage = nil
        instanceNavigation.start { [weak self, weak owner, weak editing] ticket in
            guard let self, let owner, let editing else { return }
            @MainActor func current() -> Bool {
                instanceNavigation.accepts(ticket) && workspaceRevision == navigation && owner.workspaceRevision == sourceNavigation
                    && sceneInputRevision == input && cameraPresentation == initialCamera && editing.selectionModel.targetVersion == selection
                    && owner.sceneInputRevision == sourceInput && owner.cameraPresentation == sourceCamera && workshop.activeEditor === active
                    && owner.scenePlayer.revision == playerRevision && instance.unavailable == nil && canNavigateWorkspace && owner.canNavigateWorkspace
            }
            do {
                let revision = await editing.document.revision
                var entity: WorldEntity?
                if let request = instance.request, let expected = request.entity {
                    guard let column = try await editing.document.column(try EntityTree.block(expected.data).column) else {
                        if current() { reportInstanceUnavailable("The source entity data is unavailable. Load the area and try again.") }
                        return
                    }
                    entity = column.entities.first { candidate in
                        EntityIdentity(expected.data).map { EntityIdentity(candidate.data) == $0 } ?? (candidate == expected)
                    }
                    guard entity != nil else {
                        if current() { reportInstanceUnavailable("This instance is no longer in its source document.") }
                        return
                    }
                } else if let request = instance.request, request.selection.volume == 1 {
                    let point = request.selection.lower
                    let column = try await editing.document.column(point.column)
                    let state = column.flatMap {
                        $0.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15) ?? ($0.isFullyGenerated ? .air : nil)
                    }
                    guard let state else {
                        if current() { reportInstanceUnavailable("The source block is unavailable. Load the area and try again.") }
                        return
                    }
                    guard instance.state == nil || instance.state == state else {
                        if current() { reportInstanceUnavailable("The source block has changed. Select it again.") }
                        return
                    }
                }
                let latest = await editing.document.revision
                guard current(), latest == revision else { return }
                if let player = instance.player, player.dimension != owner.dimensionID {
                    guard frame else {
                        reportInstanceUnavailable("Double-click to open this player's saved dimension.")
                        return
                    }
                    guard showInstanceSource(owner) else {
                        reportInstanceUnavailable("The source document is unavailable.")
                        return
                    }
                    await owner.goToPlayer(player, select: true)?.value
                    return
                }
                if let player = instance.player, owner.scenePlayer.displayed?.id != player.id {
                    owner.showPlayer(player)
                    await owner.waitForPlayerGeometry()
                    guard owner.scenePlayer.displayed?.id == player.id else {
                        if current() { reportInstanceUnavailable("This saved player's model is unavailable.") }
                        return
                    }
                    playerRevision = owner.scenePlayer.revision
                    guard current() else { return }
                }
                guard showInstanceSource(owner) else {
                    reportInstanceUnavailable("The source document is unavailable.")
                    return
                }
                if let player = instance.player {
                    guard owner.scenePlayer.displayed?.id == player.id else {
                        reportInstanceUnavailable("Show this saved player in the scene before selecting it.")
                        return
                    }
                    owner.scenePlayer.selectDisplayed(editing: editing)
                } else if let request = instance.request {
                    owner.scenePlayer.clear()
                    if let entity {
                        if editing.selectedEntity != entity { editing.select(entity) }
                    } else if editing.selectionRequest != request {
                        editing.select(request.selection)
                        editing.selectionModel.shape = request.shape
                        editing.selectionModel.thickness = request.thickness
                        editing.selectionModel.selected.cells = request.cells
                    }
                }
                if frame {
                    if let player = instance.player {
                        await owner.goToPlayer(player, select: true)?.value
                    } else {
                        owner.frameSelection()
                        await owner.waitForFraming()
                    }
                }
            } catch is CancellationError {
            } catch {
                guard current() else { return }
                framingMessage = error.localizedDescription
                editing.fail(error, "Unable to select the source instance")
            }
        }
        return instanceNavigation.task
    }

    private func reportInstanceUnavailable(_ reason: String) {
        framingMessage = reason
    }

    private func showInstanceSource(_ owner: DocumentSession) -> Bool {
        if owner.isWorkshop {
            workshop.resume(owner)
        } else {
            for _ in application.documentSessions where workshop.activeEditor != nil { workshop.returnToDocument() }
        }
        guard (workshop.activeEditor ?? applicationRoot) === owner else { return false }
        owner.framingMessage = nil
        owner.showScene(tool: .select)
        owner.startSelecting()
        return true
    }
}
