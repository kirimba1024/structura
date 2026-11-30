import Document
import Formats
import Foundation
import Voxel
import WorldModel

extension EditingSession {
    package var selectedGroup: EntitySelection? { selectionModel.selected.group }
    package var displayedGroup: EntitySelection? {
        if case .entityGroup(let plan) = presentedPreview?.proposal { return plan.after ?? plan.before }
        if presentedPreview?.proposal.isPlacement == true { return nil }
        return selectedGroup
    }

    package var groupMoveUnavailable: String? {
        if busy || fileBusy { return "Wait for the current operation to finish" }
        guard let group = selectedGroup else { return "Select an entity group to move" }
        guard let preview else { return nil }
        if case .entityGroup(let plan) = preview, plan.isMove, plan.before == group { return nil }
        return "Apply or cancel the current preview first"
    }

    package func selectEntities(_ entities: [WorldEntity], current: @MainActor () -> Bool = { true }) async throws {
        guard !retired, !busy, !fileBusy, preview == nil, !brushModel.strokeActive else {
            throw WorldError.invalid("Finish the current operation before selecting entities")
        }
        let version = selectionModel.targetVersion
        let group = try await document.captureEntities(entities)
        try Task.checkCancellation()
        guard !retired, !busy, !fileBusy, preview == nil, !brushModel.strokeActive,
            version == selectionModel.targetVersion, current()
        else { throw CancellationError() }
        selectionModel.picking.cancel()
        blockTransform.cancel()
        placement.freezeStamping()
        placement.freezePlacement()
        selectionModel.region = nil
        resetBlockInspection()
        selectionModel.selected = EditingSelectionState(group: group)
        statusModel.message = "Selected \(group.entities.count) entities · Move or Delete affects only these objects"
    }

    package func moveEntityGroup(to position: BlockPosition) {
        guard !retired, !busy, !fileBusy, let group = selectedGroup else { return }
        if let reason = groupMoveUnavailable {
            statusModel.message = reason
            return
        }
        guard position != groupMovePosition else { return }
        let version = selectionModel.targetVersion
        let revision = documentRevision
        let pool = previewPool
        preparingGroupMove = true
        groupMovePosition = position
        groupMoveFinish?.cancel()
        groupMoveFinish = nil
        groupMoveWork.start { [self] ticket in
            defer { if groupMoveWork.accepts(ticket) { preparingGroupMove = false } }
            do {
                let plan = try await pool.runCancellable { check -> EntityGroupEdit? in
                    try check()
                    try BlockSelection(position, position).validateRange()
                    let delta = SIMD3(position.x - group.bounds.lower.x, position.y - group.bounds.lower.y, position.z - group.bounds.lower.z)
                    if delta == .zero { return nil }
                    let plan = try EntityGroupEdit(before: group, after: group.moved(by: delta))
                    _ = try EditProposal.entityGroup(plan).validatedEdits()
                    return plan
                }
                guard groupMoveWork.accepts(ticket), !retired, groupMoveUnavailable == nil, version == selectionModel.targetVersion,
                    revision == documentRevision, selectedGroup == group
                else { return }
                replacePreview(plan.map(EditProposal.entityGroup), accepting: previewDataInput)
                statusModel.message = plan.map { $0.label + " · Apply or Cancel" } ?? "Entity group is unchanged"
            } catch is CancellationError {} catch {
                guard groupMoveWork.accepts(ticket), !retired, groupMoveUnavailable == nil, version == selectionModel.targetVersion,
                    revision == documentRevision, selectedGroup == group
                else { return }
                groupMovePosition = nil
                fail(error, "Move selected entities", selection: group.bounds)
            }
        }
    }

    package func finishEntityGroupMove() {
        guard !retired, groupMoveUnavailable == nil, brushModel.applyImmediately else { return }
        let generation = groupMoveWork.generation
        let version = selectionModel.targetVersion
        let revision = documentRevision
        groupMoveFinish?.cancel()
        groupMoveFinish = Task { [self] in
            defer { if !Task.isCancelled { groupMoveFinish = nil } }
            await groupMoveWork.wait()
            guard !Task.isCancelled, !retired, generation == groupMoveWork.generation, version == selectionModel.targetVersion,
                revision == documentRevision, groupMoveUnavailable == nil, let groupMovePosition,
                case .entityGroup(let plan) = preview, plan.after?.bounds.lower == groupMovePosition
            else { return }
            submitPreview(immediately: true)
        }
    }

    package func cancelGroupMovement() {
        preparingGroupMove = false
        groupMovePosition = nil
        groupMoveWork.cancel()
        groupMoveFinish?.cancel()
        groupMoveFinish = nil
    }

    package func toggleEntitySelection(_ entity: WorldEntity, current: @MainActor () -> Bool = { true }) async throws {
        var entities = selectedGroup?.entities ?? selectedEntity.map { [$0] } ?? []
        guard let identity = EntityIdentity(entity.data) else { throw WorldError.invalid("Group selection needs an entity UUID") }
        if let index = entities.firstIndex(where: { EntityIdentity($0.data) == identity }) { entities.remove(at: index) } else { entities.append(entity) }
        if entities.isEmpty {
            if current() { clear() }
            return
        }
        try await selectEntities(entities, current: current)
    }
}
