import Concurrency
import Document
import Editing
import Formats
import Foundation
import MapsCore
import Meshing
import Minecraft
import Rendering
import Voxel
import WorldModel
import simd

@MainActor final class EntityDragSession {
    private enum MoveOutcome { case moved, missedSurface, rejected }

    private struct EntityGrab {
        let feet: SIMD3<Double>
        let point: SIMD3<Double>
        let facing: SIMD3<Double>

        init?(entity: WorldEntity, ray: BlockRay, distance: Double) {
            guard EntityAttachment.kind(for: entity.id) == nil else { return nil }
            feet = entity.position
            point = ray.origin + simd_normalize(ray.direction) * distance
            facing = ray.placementLook ?? ray.direction
        }

        func position(along ray: BlockRay) -> SIMD3<Double>? {
            ConstraintDrag.intersection(origin: ray.origin, direction: ray.direction, point: point, normal: facing).map { feet + ($0 - point) }
        }
    }

    private let work = LatestTask()
    private let input = InputQueue<BlockRay?>()
    private var plan: PlacementPlan?
    private var blockSource: BlockPosition?
    private var blockAnchor = BlockPosition.zero
    private var entitySource = false
    private var entityTarget: WorldEntity?
    private var entityGrab: EntityGrab?
    private var previewSource = false
    private var pendingStart: BlockRay?
    private var moving = false
    private var released = false
    private var lastMove: MoveOutcome = .rejected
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
            if placed.isEntityOnly {
                grabPreviewEntity(ray, distance: distance, editing: editing)
            } else {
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
            guard let box = previewBox(editing), let distance = ray.distance(to: box.lower, box.upper) else {
                cancel()
                return
            }
            entitySource = true
            grabPreviewEntity(ray, distance: distance, editing: editing)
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
                let hit = try await ray.targetDetails { try await editing.document.buildingColumn($0) }
                guard work.accepts(ticket) else { return }
                if case .block(let hit)? = hit?.target, session != nil {
                    if editing.playerPreview {
                        editing.statusModel.message = "Apply or cancel the current preview first"
                        cancel()
                        return
                    }
                    blockSource = hit.position
                    return
                }
                guard let hit, case .entity(let entity) = hit.target else {
                    cancel()
                    return
                }
                entitySource = true
                if session != nil {
                    entityTarget = entity
                    entityGrab = EntityGrab(entity: entity, ray: ray, distance: hit.distance)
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
        if let shape = editing.sceneEntityShape { return OutlineBox(lower: shape.lower, upper: shape.upper) }
        guard let entity = editing.preview?.displayedEntity, let bounds = EntityBounds.box(entity) else { return nil }
        return OutlineBox(lower: bounds.lower, upper: bounds.upper)
    }

    private func grabPreviewEntity(_ ray: BlockRay, distance: Double, editing: EditingSession) {
        guard let entity = editing.sceneEntity else { return }
        let exact = editing.sceneEntityShape?.intersection(origin: ray.origin, direction: ray.direction)
        entityGrab = EntityGrab(entity: entity, ray: ray, distance: exact ?? distance)
    }

    func move(_ ray: BlockRay) {
        guard let editing, editing.brushModel.pointerTool == .select, !editing.busy, !released else { return }
        if let initial = pendingStart {
            pendingStart = nil
            prepareSource(initial, editing: editing, session: session)
        }
        moving = true
        queueMove(ray)
    }

    private func queueMove(_ ray: BlockRay?) {
        input.send(ray) { [self] ray, _, ticket in
            await work.wait()
            guard input.accepts(ticket) else { return }
            let outcome = if let ray { await update(ray, ticket: ticket) } else { MoveOutcome.missedSurface }
            if input.accepts(ticket) { lastMove = outcome }
        } finished: { [self] _ in
            if released { finish() }
        }
    }

    func release(_ ray: BlockRay?) {
        if moving, !released { queueMove(ray) }
        release()
    }

    func release() {
        guard !released else { return }
        immediate = editing?.brushModel.applyImmediately ?? false
        released = true
        if !moving {
            cancel()
            return
        }
        if !input.running, !work.running { finish() }
    }

    private func update(_ ray: BlockRay, ticket: InputQueue<BlockRay?>.Ticket) async -> MoveOutcome {
        guard let editing, editing.brushModel.pointerTool == .select, !editing.busy, !editing.retired else { return .rejected }
        do {
            if entitySource || plan?.isEntityOnly == true {
                let support = try await entitySupport(along: ray, editing: editing)
                guard acceptsMove(ticket, editing: editing) else { return .rejected }
                guard let support else { return .missedSurface }
                return try await updateEntity(at: support, editing: editing)
            }
            let hit = try await ray.hit { try await editing.document.buildingColumn($0) }
            guard acceptsMove(ticket, editing: editing) else { return .rejected }
            guard let hit else { return .missedSurface }
            if previewSource {
                guard editing.movePreview(to: hit.position + hit.normal - blockAnchor) else { return .rejected }
                await editing.previewWork.wait()
                return editing.previewFailure == nil ? .moved : .rejected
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
                return .moved
            }
            return .rejected
        } catch {
            guard acceptsMove(ticket, editing: editing), self.editing === editing, !(error is CancellationError) else { return .rejected }
            if let session, session.editing !== editing || session.closing { return .rejected }
            editing.fail(error, "Unable to move selection")
            return .rejected
        }
    }

    private func acceptsMove(_ ticket: InputQueue<BlockRay?>.Ticket, editing: EditingSession) -> Bool {
        input.accepts(ticket) && editing.brushModel.pointerTool == .select && !editing.busy && !editing.retired
    }

    private func entitySupport(along ray: BlockRay, editing: EditingSession) async throws -> BlockRay.CollisionContact? {
        guard let entityGrab else { return try await editing.placement.entitySupport(ray, dataVersion: editing.worldDataVersion) }
        guard let feet = entityGrab.position(along: ray) else { return nil }
        if simd_length_squared(feet - entityGrab.feet) <= 1e-12 {
            return BlockRay.CollisionContact(point: entityGrab.feet, normal: SIMD3(0, 1, 0))
        }
        let clearance = max(1, entityGrab.point.y - entityGrab.feet.y) + 0.001
        let height = min(Double(WorldLimits.height.upperBound) - 0.001, feet.y + clearance)
        var downward = BlockRay(origin: SIMD3(feet.x, height, feet.z), direction: SIMD3(0, -1, 0))
        downward.bounds = ray.bounds
        downward.visible = ray.visible
        downward.maximumDistance = ray.maximumDistance
        return try await editing.placement.entitySupport(downward, dataVersion: editing.worldDataVersion)
    }

    private func updateEntity(at support: BlockRay.CollisionContact, editing: EditingSession) async throws -> MoveOutcome {
        if previewSource {
            guard editing.moveEntityPreview(to: support.point) else { return .rejected }
            await editing.previewWork.wait()
            return editing.previewFailure == nil ? .moved : .rejected
        }
        if let session {
            if let entityTarget {
                guard session.entityTransform.activate(in: session, entity: entityTarget) else { return .rejected }
                self.entityTarget = nil
            }
            guard var pose = session.entityTransform.pose(in: session) else { return .rejected }
            let normal = SIMD3<Double>(support.normal)
            pose.position = support.point + SIMD3(normal.x * 0.5, normal.y < 0 ? -1.8 : 0, normal.z * 0.5)
            guard session.entityTransform.update(pose, in: session, continuousMove: true) else { return .rejected }
            await editing.previewWork.wait()
            await session.entityTransform.waitUntilIdle()
            return .moved
        }
        guard let initial = plan else { return .rejected }
        let offset = initial.position - initial.origin.vector
        let point = SIMD3(floor(support.point.x) + offset.x, support.point.y, floor(support.point.z) + offset.z)
        let proposal = EditProposal.placement(try initial.movingEntity(to: point))
        _ = try proposal.validatedEdits()
        if editing.preview == nil, let entity = initial.source?.entity { editing.select(entity) }
        editing.placement.freezePlacement()
        editing.replacePreview(proposal, accepting: editing.previewDataInput)
        editing.statusModel.message = "Move entity · Release to place · Esc to cancel"
        return .moved
    }

    private func finish() {
        defer { cancel() }
        guard moving, let editing, editing.brushModel.pointerTool == .select, !editing.retired, !editing.busy else { return }
        guard lastMove == .moved else {
            if entitySource { editing.finishEntityMotion() }
            if lastMove == .missedSurface { editing.fail(WorldError.invalid("No surface at the release point"), "Unable to move selection") }
            return
        }
        if previewSource {
            editing.statusModel.message = "Move preview · Apply or Cancel"
            editing.submitPreview(immediately: immediate)
            return
        }
        if entitySource, let session, session.entityTransform.pose(in: session) != nil {
            editing.statusModel.message = "Move preview · Apply or Cancel"
            session.entityTransform.finishGesture(in: session, immediately: immediate)
            return
        }
        if blockSource != nil {
            editing.blockTransform.finish(in: editing, immediately: immediate)
            return
        }
        guard editing.preview?.placement?.source?.entity != nil else { return }
        editing.statusModel.message = "Move entity preview · Apply or Cancel"
        editing.submitPreview(immediately: immediate)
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
        entityGrab = nil
        previewSource = false
        pendingStart = nil
        blockAnchor = .zero
        moving = false
        released = false
        lastMove = .rejected
        immediate = false
        editing = nil
        session = nil
    }

    func waitUntilIdle() async {
        await work.wait()
        await input.waitUntilIdle()
    }
}
