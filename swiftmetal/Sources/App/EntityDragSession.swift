import Foundation

@MainActor final class EntityDragSession {
    private let work = LatestTask()
    private let input = InputQueue<BlockRay>()
    private var plan: PlacementPlan?
    private var moving = false
    private var released = false
    private weak var session: EditorSession?
    private weak var editing: EditingSession?

    func begin(_ ray: BlockRay,editing: EditingSession,session: EditorSession? = nil) {
        cancel()
        guard editing.brushModel.pointerTool == .select,editing.preview == nil,!editing.busy else { return }
        self.editing = editing; self.session = session
        work.start { [self] ticket in
            do {
                let target = try await ray.target { try await editing.document.column($0) }
                guard work.accepts(ticket),case .entity(let entity) = target else { return }
                if let session {
                    session.entityTransform.activate(.move,in: session,entity: entity)
                    return
                }
                guard entity.id != "minecraft:player" else { return }
                let point = try EntityTree.block(entity.data)
                let request = SelectionRequest(selection: BlockSelection(point,point),entity: entity)
                let captured = try await editing.document.readSelection(request)
                guard work.accepts(ticket),editing.brushModel.pointerTool == .select,!editing.busy else { return }
                plan = PlacementPlan(clipboard: captured.value,origin: point,source: request,blocks: false,creatures: true)
            } catch { if work.accepts(ticket),!(error is CancellationError) { editing.statusModel.message = error.localizedDescription } }
        }
    }

    func move(_ ray: BlockRay) {
        guard let editing,editing.brushModel.pointerTool == .select,!editing.busy,!released else { return }
        moving = true
        input.send(ray) { [self] ray,_,ticket in
            await work.wait()
            guard input.accepts(ticket) else { return }
            await update(ray,ticket: ticket)
        } finished: { [self] _ in
            if released { finish() }
        }
    }

    func release() {
        released = true
        if !moving { cancel(); return }
        if !input.running,!work.running { finish() }
    }

    private func update(_ ray: BlockRay,ticket: InputQueue<BlockRay>.Ticket) async {
        guard let editing,editing.brushModel.pointerTool == .select,!editing.busy else { return }
        do {
            let hit = try await ray.hit { try await editing.document.column($0) }
            guard input.accepts(ticket),editing.brushModel.pointerTool == .select,!editing.busy,let hit else { return }
            if let session,let current = session.entityTransform.pose(in: session) {
                var pose = current
                let point = ray.surfacePoint(hit)
                let normal = SIMD3<Double>(hit.normal)
                pose.position = point+SIMD3(normal.x*0.5,normal.y < 0 ? -1.8 : 0,normal.z*0.5)
                if session.entityTransform.snap { pose.position = SIMD3(pose.position.x.rounded(),pose.position.y.rounded(),pose.position.z.rounded()) }
                session.entityTransform.update(pose,in: session)
                await session.entityTransform.waitUntilIdle()
                return
            }
            guard let initial = plan else { return }
            var placed = initial
            placed.origin = hit.position+hit.normal
            let proposal = EditProposal.placement(placed)
            _ = try proposal.validatedEdits()
            if editing.preview == nil,let entity = initial.source?.entity { editing.select(entity) }
            editing.placement.freezePlacement()
            editing.preview = proposal
            editing.statusModel.message = "Move entity · Release to place · Esc to cancel"
        } catch { if input.accepts(ticket),!(error is CancellationError) { editing.statusModel.message = error.localizedDescription } }
    }

    private func finish() {
        if moving,let session,let editing,session.entityTransform.pose(in: session) != nil {
            editing.statusModel.message = "Move preview · Apply or Cancel"
            if editing.brushModel.applyImmediately {
                if session.entityTransform.hasPlayerPreview { Task { await session.entityTransform.applyPlayer(in: session) } }
                else { editing.apply() }
            }
            cancel()
            return
        }
        guard moving,let editing,editing.brushModel.pointerTool == .select,editing.preview?.placement?.source?.entity != nil else { cancel(); return }
        editing.statusModel.message = "Move entity preview · Apply or Cancel"
        if let preview = editing.preview { editing.submit(preview,immediately: editing.brushModel.applyImmediately) }
        cancel()
    }

    func cancel() {
        work.cancel(); input.cancel(); plan = nil; moving = false; released = false; editing = nil; session = nil
    }

    func waitUntilIdle() async { await work.wait(); await input.waitUntilIdle() }
}
