import Analysis
import Diagnostics
import DataEditing
import Document
import Voxel
import Meshing
import Concurrency
import WorldModel
import Foundation
import Observation

@Observable @MainActor  package final class BlockTransformSession {
    package init() {}

    private struct Motion: Sendable {
        var position: BlockPosition?
        var positionRotation = GridRotation.identity
        var positionAnchored = false
        var rotation: GridRotation?
        var turns: Int?
        var anchored = false
        var expansion: SIMD2<Int>?
    }
    private let input = InputQueue<Motion>()
    private var desired = Motion()
    private var original: PlacementPlan?
    private var candidate: PlacementPlan?
    private var revision: UInt64?
    package private(set) var turns = 0
    package private(set) var rotation = GridRotation.identity
    private var anchored = false
    private var failed = false
    private var released = false
    private var finishing: Task<Void,Never>?
    package var isRunning: Bool { input.running || released }

    package var pivot: SIMD3<Double>? {
        guard let original,let candidate else { return nil }
        return candidate.origin.vector+rotation.pivot(size: original.clipboard.size)
    }

    package func relocate(_ value: PlacementPlan) -> PlacementPlan {
        guard let original else { return value }
        var placed = value
        name(&placed,from: original,rotation: rotation,anchored: anchored)
        candidate = placed
        failed = false
        freeze()
        return placed
    }

    package func move(_ position: BlockPosition,in editing: EditingSession) {
        update(position: position,in: editing)
    }
    package func rotate(_ turns: Int,in editing: EditingSession) {
        update(rotation: .identity.rotated(around: .y,quarters: turns),turns: turns,anchored: false,in: editing)
    }
    package func rotate(around axis: BlockAxis,quarters: Int,from baseline: GridRotation,in editing: EditingSession) {
        update(rotation: baseline.rotated(around: axis,quarters: quarters),anchored: true,in: editing)
    }
    package func rotate(to rotation: GridRotation,in editing: EditingSession) {
        update(rotation: rotation,anchored: true,in: editing)
    }
    package func expand(along axis: BlockAxis,by distance: Int,in editing: EditingSession) {
        update(expansion: SIMD2(axis.index,distance),in: editing)
    }

    private func update(position: BlockPosition? = nil,rotation: GridRotation? = nil,turns: Int? = nil,anchored: Bool? = nil,expansion: SIMD2<Int>? = nil,in editing: EditingSession) {
        guard !editing.busy,!editing.retired,expansion != nil || editing.selectedEntity == nil || editing.preview?.placement?.clipboard.isEntityOnly == false,
              !released,editing.preview == nil || editing.preview?.isPlacement == true else { return }
        if expansion != nil,desired.expansion == nil,editing.preview != nil { return }
        if expansion != nil,editing.fileBusy { return }
        if let reason = editing.selectionCaptureUnavailable { editing.statusModel.showActionError(reason); return }
        if editing.preview == nil,!input.running { cancel() }
        if let position {
            desired.position = position; desired.positionRotation = self.rotation; desired.positionAnchored = self.anchored
        }
        if let rotation { desired.rotation = rotation }
        if let anchored { desired.anchored = anchored }
        if let turns { desired.turns = turns }
        if let expansion { desired.expansion = expansion }
        editing.statusModel.message = expansion != nil ? "Preparing expansion…" : position != nil ? "Preparing move…" : "Preparing rotation…"
        input.send(desired) { [self,weak editing] motion,_,ticket in
            guard let editing,!editing.busy,!editing.retired else { return }
            let issues = editing.issues
            let activity = issues?.beginActivity(command: motion.expansion != nil ? "Expand" : motion.position == nil ? "Rotate" : "Move",screen: editing.structure == nil ? "World" : "Structure",revision: editing.documentRevision)
            defer { issues?.endActivity(activity) }
            do {
                let currentRevision = await editing.document.revision
                guard input.accepts(ticket) else { return }
                if editing.preview == nil || currentRevision != revision {
                    original = nil; candidate = nil; self.turns = 0; self.rotation = .identity; self.anchored = false
                }
                if original == nil,let placed = editing.preview?.placement {
                    original = placed; candidate = placed; revision = currentRevision
                }
                if original == nil {
                    guard let request = editing.selectionRequest,request.entity == nil || motion.expansion != nil else { return }
                    if motion.expansion != nil,let virtual = editing.virtualStructure {
                        original = PlacementPlan(clipboard: virtual.value,origin: virtual.origin ?? request.selection.lower,
                            blocks: !virtual.value.isEntityOnly,creatures: true)
                    } else {
                        let captured = try await editing.document.readSelection(request)
                        guard input.accepts(ticket),captured.revision == currentRevision,editing.selectionRequest == request,!editing.retired else { return }
                        original = PlacementPlan(clipboard: captured.value,origin: request.selection.lower,source: request,
                            blocks: request.entity == nil && (motion.expansion != nil || editing.placement.blocks),creatures: motion.expansion != nil || request.entity != nil || editing.placement.creatures)
                    }
                    candidate = original; revision = currentRevision
                }
                guard let original,var placed = candidate else { return }
                if let expansion = motion.expansion {
                    let repeated = try await editing.previewPool.runCancellable { check in
                        try check()
                        return try PatternExpansion.placement(from: original,along: BlockAxis.allCases[expansion.x],by: expansion.y)
                    }
                    guard input.accepts(ticket),!editing.retired,!editing.busy else { return }
                    candidate = repeated; failed = false
                    editing.placement.freezePlacement()
                    editing.keepPlacing = false
                    editing.preview = repeated.map(EditProposal.placement)
                    editing.statusModel.message = repeated.map { "Expand · \($0.repeatCount) copies · Release to finish" } ?? "Expand · Drag farther to repeat the pattern"
                    return
                }
                let nextRotation = motion.rotation ?? self.rotation
                let nextTurns = motion.turns ?? self.turns
                if nextRotation != self.rotation {
                    let allowed = editing.allowedStates
                    let clipboard = try await editing.previewPool.runCancellable { check in
                        var clipboard = original.clipboard
                        for axis in nextRotation.steps {
                            try check()
                            clipboard = try clipboard.transformed(BlockTransform(axis: axis,mirror: false),allowed: allowed)
                        }
                        return clipboard
                    }
                    placed.clipboard = clipboard
                }
                let offset = motion.anchored ? nextRotation.originOffset(size: original.clipboard.size) : .zero
                let reference = motion.positionAnchored ? motion.positionRotation.originOffset(size: original.clipboard.size) : .zero
                placed.origin = (motion.position ?? original.origin)+(offset &- reference)
                name(&placed,from: original,rotation: nextRotation,anchored: motion.anchored)
                let proposal = EditProposal.placement(placed)
                _ = try proposal.validatedEdits()
                guard input.accepts(ticket),!editing.retired,!editing.busy else { return }
                candidate = placed; self.turns = nextTurns; self.rotation = nextRotation; self.anchored = motion.anchored; failed = false
                editing.placement.freezePlacement()
                editing.preview = proposal
                editing.statusModel.message = "Move or rotate blocks · Release to finish"
            } catch {
                if input.accepts(ticket),!(error is CancellationError) { failed = true; editing.statusModel.showActionError(error.localizedDescription) }
            }
        }
    }

    private func name(_ placed: inout PlacementPlan,from original: PlacementPlan,rotation: GridRotation,anchored: Bool) {
        guard original.source != nil else { return }
        let offset = anchored ? rotation.originOffset(size: original.clipboard.size) : .zero
        let moved = placed.origin != original.origin+offset
        placed.actionLabel = rotation == .identity ? "Move" : moved ? "Move and rotate" : "Rotate"
    }

    package func finish(in editing: EditingSession,immediately: Bool? = nil) {
        let immediate = immediately ?? editing.brushModel.applyImmediately
        if !input.running { accept(in: editing,immediately: immediate); return }
        released = true
        finishing = Task { [weak editing] in
            await input.waitUntilIdle()
            guard !Task.isCancelled,let editing,!editing.retired else { cancel(); return }
            accept(in: editing,immediately: immediate)
            finishing = nil
        }
    }

    private func accept(in editing: EditingSession,immediately: Bool) {
        released = false
        guard !failed else { if desired.expansion != nil { cancel() }; return }
        if desired.expansion != nil {
            if immediately,candidate?.actionLabel == "Expand",editing.preview?.placement?.actionLabel == "Expand" { editing.apply() }
            cancel()
            return
        }
        if original?.source != nil,candidate?.origin == original?.origin,rotation == .identity { editing.preview = nil; cancel(); return }
        if immediately,original?.source != nil,editing.preview?.isPlacement == true { editing.apply(); cancel() }
    }

    package func freeze() {
        finishing?.cancel(); finishing = nil; input.cancel(); released = false
        desired = Motion(position: candidate?.origin,positionRotation: rotation,positionAnchored: anchored,rotation: rotation,turns: turns,anchored: anchored)
    }
    package func cancel() {
        freeze()
        original = nil; candidate = nil; revision = nil; turns = 0; rotation = .identity; anchored = false; failed = false; desired = Motion()
    }
    package func waitUntilIdle() async { await input.waitUntilIdle(); await finishing?.value }
}
