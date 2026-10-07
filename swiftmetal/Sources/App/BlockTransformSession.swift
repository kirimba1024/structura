import Foundation

@MainActor final class BlockTransformSession {
    private enum Motion { case move(BlockPosition),rotate(Int) }
    private let input = InputQueue<Motion>()
    private var original: PlacementPlan?
    private var candidate: PlacementPlan?
    private var revision: UInt64?
    private(set) var turns = 0
    private var released = false
    private var finishing: Task<Void,Never>?

    func move(_ position: BlockPosition,in editing: EditingSession) { update(.move(position),in: editing) }
    func rotate(_ turns: Int,in editing: EditingSession) { update(.rotate(turns),in: editing) }

    private func update(_ motion: Motion,in editing: EditingSession) {
        guard !editing.busy,!editing.retired,editing.selectedEntity == nil,!released,editing.preview == nil || editing.preview?.isPlacement == true else { return }
        input.send(motion) { [self,weak editing] motion,_,ticket in
            guard let editing,!editing.busy,!editing.retired else { return }
            do {
                let currentRevision = await editing.document.status().revision
                guard input.accepts(ticket) else { return }
                if editing.preview == nil || currentRevision != revision { original = nil; candidate = nil; turns = 0 }
                if original == nil,let placed = editing.preview?.placement {
                    original = placed; candidate = placed; revision = currentRevision
                }
                if original == nil {
                    guard let request = editing.selectionRequest,request.entity == nil else { return }
                    let captured = try await editing.document.readSelection(request)
                    guard input.accepts(ticket),captured.revision == currentRevision,editing.selectionRequest == request,!editing.retired else { return }
                    original = PlacementPlan(clipboard: captured.value,origin: request.selection.lower,source: request,
                        blocks: editing.placement.blocks,creatures: editing.placement.creatures)
                    candidate = original; revision = currentRevision
                }
                guard let original,var placed = candidate else { return }
                switch motion {
                case .move(let point): placed.origin = point
                case .rotate(let value):
                    let count = (value%4+4)%4
                    let clipboard = try await editing.previewPool.runCancellable { check in
                        var clipboard = original.clipboard
                        for _ in 0..<count {
                            try check()
                            clipboard = try clipboard.transformed(BlockTransform(axis: .y,mirror: false))
                        }
                        return clipboard
                    }
                    placed.clipboard = clipboard; turns = value
                }
                let proposal = EditProposal.placement(placed)
                _ = try proposal.validatedEdits()
                guard input.accepts(ticket),!editing.retired,!editing.busy else { return }
                candidate = placed
                editing.placement.freezePlacement()
                editing.preview = proposal
                editing.statusModel.message = "Move or rotate blocks · Release to finish"
            } catch {
                if input.accepts(ticket),!(error is CancellationError) { editing.statusModel.message = error.localizedDescription }
            }
        }
    }

    func finish(in editing: EditingSession) {
        if !input.running { accept(in: editing); return }
        released = true
        finishing = Task { [weak editing] in
            await input.waitUntilIdle()
            guard !Task.isCancelled,let editing,!editing.retired else { cancel(); return }
            accept(in: editing)
            finishing = nil
        }
    }

    private func accept(in editing: EditingSession) {
        released = false
        if original?.source != nil,candidate?.origin == original?.origin,turns%4 == 0 { editing.preview = nil; cancel(); return }
        if editing.brushModel.applyImmediately,editing.preview?.isPlacement == true { editing.apply(); cancel() }
    }

    func freeze() { finishing?.cancel(); finishing = nil; input.cancel(); released = false }
    func cancel() { finishing?.cancel(); finishing = nil; input.cancel(); original = nil; candidate = nil; revision = nil; turns = 0; released = false }
    func waitUntilIdle() async { await input.waitUntilIdle(); await finishing?.value }
}
