import Concurrency
import Document
import Editing
import Formats
import Foundation
import MapsCore
import Meshing
import Rendering
import Voxel
import WorldModel
import simd

@MainActor final class EntityDragSession {
    private let work = LatestTask()
    private let input = InputQueue<BlockRay>()
    private var plan: PlacementPlan?
    private var blockSource: BlockPosition?
    private var blockAnchor = BlockPosition.zero
    private var entitySource = false
    private var entityTarget: WorldEntity?
    private var previewSource = false
    private var pendingStart: BlockRay?
    private var moving = false
    private var released = false
    var isDragging: Bool { moving || released }
    var isActive: Bool { isDragging || work.running || plan != nil || blockSource != nil || entitySource || previewSource || pendingStart != nil }
    private var restore: (() -> Void)?
    private var immediate = false
    private weak var session: DocumentSession?
    private weak var editing: EditingSession?

    func begin(_ ray: BlockRay, editing: EditingSession, session: DocumentSession? = nil) {
        cancel()
        guard editing.brushModel.pointerTool == .select, !editing.busy else { return }
        self.editing = editing
        self.session = session
        let preview = editing.previewHistoryState
        let checkpoint = session.map { session in session.entityTransform.checkpoint(in: session) }
        restore = { [weak editing] in
            guard let editing else { return }
            checkpoint?()
            editing.restorePreviewHistory(preview)
        }
        if let placed = editing.preview?.placement {
            let bounds = placed.selection
            let box = previewBox(editing) ?? OutlineBox(bounds)
            guard let distance = ray.distance(to: box.lower, box.upper) else {
                cancel()
                return
            }
            plan = placed
            previewSource = true
            if !placed.clipboard.isEntityOnly {
                let point = ray.origin + simd_normalize(ray.direction) * (distance + 0.00001)
                let cell = BlockPosition(
                    x: min(bounds.upper.x, max(bounds.lower.x, Int(floor(point.x)))),
                    y: min(bounds.upper.y, max(bounds.lower.y, Int(floor(point.y)))), z: min(bounds.upper.z, max(bounds.lower.z, Int(floor(point.z)))))
                blockAnchor = cell - bounds.lower
            }
            editing.placement.freezePlacement()
            return
        }
        if case .entity? = editing.preview, let session, session.entityTransform.pose(in: session) != nil {
            guard let box = previewBox(editing), ray.distance(to: box.lower, box.upper) != nil else {
                cancel()
                return
            }
            entitySource = true
            session.entityTransform.freeze()
            return
        }
        guard editing.preview == nil else {
            cancel()
            return
        }
        pendingStart = ray
    }

    private func prepareSource(_ ray: BlockRay, editing: EditingSession, session: DocumentSession?) {
        work.start { [self] ticket in
            do {
                let target = try await ray.target { try await editing.document.buildingColumn($0) }
                guard work.accepts(ticket) else { return }
                if case .block(let hit) = target, session != nil {
                    blockSource = hit.position
                    return
                }
                guard case .entity(let entity) = target else {
                    cancel()
                    return
                }
                entitySource = true
                if session != nil {
                    entityTarget = entity
                    return
                }
                guard entity.id != "minecraft:player" else {
                    cancel()
                    return
                }
                let point = try EntityTree.block(entity.data)
                let request = SelectionRequest(selection: BlockSelection(point, point), entity: entity)
                let captured = try await editing.document.readSelection(request)
                guard work.accepts(ticket), editing.brushModel.pointerTool == .select, !editing.busy else { return }
                plan = PlacementPlan(clipboard: captured.value, origin: point, source: captured, blocks: false, creatures: true)
            } catch {
                guard work.accepts(ticket), self.editing === editing else { return }
                let report =
                    !editing.retired && !editing.busy && editing.brushModel.pointerTool == .select && !(error is CancellationError)
                    && (session == nil || session?.editing === editing && session?.closing == false)
                cancel()
                if report { editing.fail(error, "Unable to start moving selection") }
            }
        }
    }

    private func previewBox(_ editing: EditingSession) -> OutlineBox? {
        if let shape = editing.previewShape { return OutlineBox(lower: shape.lower, upper: shape.upper) }
        guard let entity = editing.preview?.displayedEntity, let bounds = EntityBounds.box(entity) else { return nil }
        return OutlineBox(lower: bounds.lower, upper: bounds.upper)
    }

    func move(_ ray: BlockRay) {
        guard let editing, editing.brushModel.pointerTool == .select, !editing.busy, !released else { return }
        if let initial = pendingStart {
            pendingStart = nil
            prepareSource(initial, editing: editing, session: session)
        }
        moving = true
        input.send(ray) { [self] ray, _, ticket in
            await work.wait()
            guard input.accepts(ticket) else { return }
            await update(ray, ticket: ticket)
        } finished: { [self] _ in
            if released { finish() }
        }
    }

    func release(_ ray: BlockRay? = nil) {
        guard !released else { return }
        immediate = editing?.brushModel.applyImmediately ?? false
        if moving, let ray { move(ray) }
        released = true
        if !moving {
            cancel()
            return
        }
        if !input.running, !work.running { finish() }
    }

    private func update(_ ray: BlockRay, ticket: InputQueue<BlockRay>.Ticket) async {
        guard let editing, editing.brushModel.pointerTool == .select, !editing.busy else { return }
        do {
            let hit = try await ray.hit { try await editing.document.buildingColumn($0) }
            guard input.accepts(ticket), editing.brushModel.pointerTool == .select, !editing.busy, let hit else { return }
            if previewSource, let plan {
                if plan.clipboard.isEntityOnly {
                    _ = editing.moveEntityPreview(to: ray.surfacePoint(hit))
                } else {
                    _ = editing.movePreview(to: hit.position + hit.normal - blockAnchor)
                }
                await editing.previewWork.wait()
                return
            }
            if entitySource, let session {
                if let entityTarget {
                    session.entityTransform.activate(.move, in: session, entity: entityTarget)
                    self.entityTarget = nil
                }
                guard let current = session.entityTransform.pose(in: session) else { return }
                var pose = current
                let point = ray.surfacePoint(hit)
                let normal = SIMD3<Double>(hit.normal)
                pose.position = point + SIMD3(normal.x * 0.5, normal.y < 0 ? -1.8 : 0, normal.z * 0.5)
                session.entityTransform.update(pose, in: session)
                await session.entityTransform.waitUntilIdle()
                return
            }
            if session != nil, let source = blockSource {
                if editing.preview == nil {
                    session?.scenePlayer.clear()
                    session?.entityTransform.reset()
                    if editing.selectedEntity != nil || editing.selection?.contains(source) != true { editing.choose(source, extending: false) }
                    blockAnchor = source - (editing.selection?.lower ?? source)
                }
                editing.blockTransform.move(hit.position + hit.normal - blockAnchor, in: editing)
                await editing.blockTransform.waitUntilIdle()
                return
            }
            guard let initial = plan else { return }
            var placed = initial
            placed.origin = hit.position + hit.normal
            let proposal = EditProposal.placement(placed)
            _ = try proposal.validatedEdits()
            if editing.preview == nil, let entity = initial.source?.entity { editing.select(entity) }
            editing.placement.freezePlacement()
            editing.replacePreview(proposal, accepting: editing.pendingNBTDraft)
            editing.statusModel.message = "Move entity · Release to place · Esc to cancel"
        } catch {
            guard input.accepts(ticket), self.editing === editing, !editing.retired, !editing.busy,
                editing.brushModel.pointerTool == .select, !(error is CancellationError)
            else { return }
            if let session, session.editing !== editing || session.closing { return }
            editing.fail(error, "Unable to move selection")
        }
    }

    private func finish() {
        if moving, previewSource, let editing {
            editing.statusModel.message = "Move preview · Apply or Cancel"
            editing.submitPreview(immediately: immediate)
            cancel()
            return
        }
        if moving, entitySource, let session, let editing, session.entityTransform.pose(in: session) != nil {
            editing.statusModel.message = "Move preview · Apply or Cancel"
            session.entityTransform.finishGesture(in: session, immediately: immediate)
            cancel()
            return
        }
        if moving, blockSource != nil, let editing {
            editing.blockTransform.finish(in: editing, immediately: immediate)
            cancel()
            return
        }
        guard moving, let editing, editing.brushModel.pointerTool == .select, editing.preview?.placement?.source?.entity != nil else {
            cancel()
            return
        }
        editing.statusModel.message = "Move entity preview · Apply or Cancel"
        editing.submitPreview(immediately: immediate)
        cancel()
    }

    func cancel(restoring: Bool = false) {
        if restoring { restore?() }
        restore = nil
        work.cancel()
        input.cancel()
        plan = nil
        blockSource = nil
        entitySource = false
        entityTarget = nil
        previewSource = false
        pendingStart = nil
        blockAnchor = .zero
        moving = false
        released = false
        immediate = false
        editing = nil
        session = nil
    }

    func waitUntilIdle() async {
        await work.wait()
        await input.waitUntilIdle()
    }
}
