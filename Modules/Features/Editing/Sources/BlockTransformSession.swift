import Concurrency
import Document
import Foundation
import Observation
import Voxel
import WorldModel

@Observable @MainActor package final class BlockTransformSession {
    package init() {}

    fileprivate struct Expansion: Equatable, Sendable {
        let axis: BlockAxis
        let distance: Int
    }
    private struct Contents: Sendable {
        let blocks: Bool
        let creatures: Bool
    }
    private struct Request: Sendable {
        let transform: GridTransform
        let expansion: Expansion?
        let contents: Contents?
    }
    private let input = InputQueue<Request>()
    private var original: PlacementPlan?
    private var contextID = UUID()
    private var initial: PlacementPlan?
    private var anchor = BlockPosition.zero
    private var source: SelectionRequest?
    private var reference: BlockSelection?
    private var revision: UInt64 = 0
    private var selectionVersion: UInt64 = 0
    private var candidate: PlacementPlan?
    private var rendered: GridTransform?
    private var requested = GridTransform.identity
    private var requestedContents: Contents?
    private var steps = 0
    private var lastStep = GridTransform.identity
    private var failed = false
    private var released = false
    private var expansion: Expansion?
    private var finishing: Task<Void, Never>?
    package struct HistoryState: Equatable {
        fileprivate let id: UUID
        fileprivate let original: PlacementPlan?
        fileprivate let initial: PlacementPlan?
        fileprivate let anchor: BlockPosition
        fileprivate let source: SelectionRequest?
        fileprivate let reference: BlockSelection?
        fileprivate let candidate: PlacementPlan?
        fileprivate let rendered: GridTransform?
        fileprivate let requested: GridTransform
        fileprivate let steps: Int
        fileprivate let lastStep: GridTransform
        fileprivate let expansion: Expansion?
        fileprivate let turns: Int
        fileprivate let failed: Bool
        package var isActive: Bool { reference != nil }
        package var isFailed: Bool { failed }
        package static func == (lhs: Self, rhs: Self) -> Bool {
            if lhs.reference == nil, rhs.reference == nil { return true }
            return lhs.id == rhs.id && lhs.requested == rhs.requested
                && lhs.expansion?.axis == rhs.expansion?.axis && lhs.expansion?.distance == rhs.expansion?.distance
        }
    }
    package var historyState: HistoryState {
        HistoryState(
            id: contextID, original: original, initial: initial, anchor: anchor, source: source, reference: reference, candidate: candidate,
            rendered: rendered, requested: requested, steps: steps, lastStep: lastStep, expansion: expansion, turns: turns, failed: failed)
    }
    package func restoreHistory(_ value: HistoryState, in editing: EditingSession) {
        freeze()
        contextID = value.id
        original = value.original
        initial = value.initial
        anchor = value.anchor
        source = value.source
        reference = value.reference
        candidate = value.candidate
        rendered = value.rendered
        requested = value.requested
        steps = value.steps
        lastStep = value.lastStep
        expansion = value.expansion
        turns = value.turns
        revision = editing.documentRevision
        selectionVersion = editing.selectionModel.targetVersion
        failed = value.failed
    }
    package private(set) var publishing = false
    package private(set) var turns = 0
    package var rotation: GridOrientation { requested.orientation }
    package var isRunning: Bool { input.running || released }
    package var active: Bool { reference != nil }
    package var canApply: Bool { !active || !isRunning && !failed && rendered == requested }
    package var isUnchanged: Bool { original?.source != nil && requested == .identity && expansion == nil && !isRunning }
    package var checkpoint: GridTransform? { reference == nil ? nil : requested }
    package var pivot: SIMD3<Double>? {
        reference.map { requested.point($0.lower.vector + GridOrientation.identity.pivot(size: $0.dimensions)) }
    }

    package func relocate(_ value: PlacementPlan) -> PlacementPlan {
        guard let reference else { return value }
        freeze()
        let current = requested.origin(of: reference)
        requested = requested.moved(by: SIMD3(value.origin.x - current.x, value.origin.y - current.y, value.origin.z - current.z))
        candidate = value
        rendered = requested
        failed = false
        return value
    }

    package func setContents(blocks: Bool, creatures: Bool) {
        freeze()
        rememberContents(Contents(blocks: blocks, creatures: creatures))
        candidate?.blocks = blocks
        candidate?.creatures = creatures
        failed = false
    }

    func prepareContents(blocks: Bool, creatures: Bool, in editing: EditingSession) -> Bool {
        guard !editing.busy, active, original != nil else { return false }
        freeze()
        requested = rendered ?? requested
        requestedContents = Contents(blocks: blocks, creatures: creatures)
        render(requested, in: editing)
        return true
    }

    private func rememberContents(_ contents: Contents) {
        original?.blocks = contents.blocks
        original?.creatures = contents.creatures
        initial?.blocks = contents.blocks
        initial?.creatures = contents.creatures
    }

    package func move(_ position: BlockPosition, in editing: EditingSession) {
        guard begin(in: editing), let reference else { return }
        let current = requested.origin(of: reference)
        guard position != current else { return }
        render(requested.moved(by: SIMD3(position.x - current.x, position.y - current.y, position.z - current.z)), in: editing)
    }

    package func rotate(_ turns: Int, in editing: EditingSession) {
        guard begin(in: editing) else { return }
        let orientation = GridOrientation.identity.rotated(around: .y, quarters: turns)
        change(orientation.composed(with: requested.orientation.inverse), keepingOrigin: source != nil, in: editing)
        self.turns = turns
    }

    package func rotate(around axis: BlockAxis, quarters: Int, from baseline: GridOrientation, in editing: EditingSession) {
        rotate(to: baseline.rotated(around: axis, quarters: quarters), in: editing)
    }

    package func rotate(to orientation: GridOrientation, in editing: EditingSession) {
        guard begin(in: editing) else { return }
        change(orientation.composed(with: requested.orientation.inverse), in: editing)
    }

    package func turn(around axis: BlockAxis, quarters: Int, pivot: SIMD3<Double>? = nil, in editing: EditingSession) {
        guard begin(in: editing) else { return }
        change(.identity.rotated(around: axis, quarters: quarters), around: pivot, in: editing)
    }

    package func mirror(around axis: BlockAxis, in editing: EditingSession) {
        guard begin(in: editing) else { return }
        change(.identity.mirrored(around: axis), in: editing)
    }

    package func transform(around axis: BlockAxis, mirror: Bool, quarters: Int, in editing: EditingSession) {
        if mirror { self.mirror(around: axis, in: editing) } else { turn(around: axis, quarters: quarters, in: editing) }
    }

    private func change(
        _ orientation: GridOrientation, around edge: SIMD3<Double>? = nil, keepingOrigin: Bool = false, in editing: EditingSession
    ) {
        guard let reference, orientation != .identity else { return }
        let pivot: SIMD3<Double>
        if let edge {
            pivot = edge
        } else if source == nil {
            pivot = requested.point(reference.lower.vector + anchor.vector + SIMD3(repeating: 0.5))
        } else {
            let local = orientation.reflected ? SIMD3<Double>(reference.dimensions) / 2 : GridOrientation.identity.pivot(size: reference.dimensions)
            pivot = requested.point(reference.lower.vector + local)
        }
        do {
            var result = try requested.applying(orientation, around: pivot)
            if keepingOrigin || edge == nil && source == nil && !editing.placement.followsCursor {
                let delta = requested.origin(of: reference) - result.origin(of: reference)
                result = result.moved(by: SIMD3(delta.x, delta.y, delta.z))
            }
            render(result, in: editing)
        } catch {
            editing.statusModel.showActionError(error.localizedDescription)
        }
    }

    package func expand(along axis: BlockAxis, by distance: Int, in editing: EditingSession) {
        let next = Expansion(axis: axis, distance: distance)
        guard !editing.fileBusy, next != expansion, expansion != nil || distance != 0 && editing.preview == nil && reference == nil,
            begin(in: editing, expanding: true)
        else { return }
        expansion = next
        render(requested, in: editing)
    }

    private func begin(in editing: EditingSession, expanding: Bool = false) -> Bool {
        guard !editing.busy, !editing.retired, !released, editing.preview == nil || editing.preview?.isPlacement == true else { return false }
        if let reason = editing.selectionCaptureUnavailable {
            editing.statusModel.showActionError(reason)
            return false
        }
        if let reference {
            guard revision == editing.documentRevision, selectionVersion == editing.selectionModel.targetVersion else {
                cancel()
                editing.statusModel.showActionError("The selection changed; start a new transform")
                return false
            }
            guard steps < 256 else {
                editing.statusModel.showActionError("Apply or cancel this preview before adding more transform steps")
                return false
            }
            if failed {
                requested = rendered ?? .identity
                failed = false
            }
            return reference.volume > 0
        }
        initial = editing.preview?.placement
        anchor = editing.placementAnchor
        source = initial == nil ? editing.selectionRequest : initial?.source
        let rootBounds = initial.map { BlockSelection($0.origin, $0.origin + ($0.clipboard.size &- SIMD3(repeating: 1))) }
        guard let bounds = rootBounds ?? source?.selection, expanding || source?.entity == nil
        else { return false }
        if initial == nil {
            _ = editing.placement.setContents(blocks: source?.entity == nil && editing.virtualStructure?.value.isEntityOnly != true, creatures: true)
        }
        reference = bounds
        contextID = UUID()
        revision = editing.documentRevision
        selectionVersion = editing.selectionModel.targetVersion
        return true
    }

    private func render(_ value: GridTransform, in editing: EditingSession) {
        let contents = requestedContents
        let label: String
        if contents != nil {
            label = "Placement contents"
        } else {
            let action: PlacementPlan.Action = expansion != nil ? .expand : PlacementPlan.Action(orientation: value.orientation)
            label = action.title
            editing.beginPreviewHistoryChange(label)
        }
        requested = value
        failed = false
        let expectedRevision = revision
        let version = selectionVersion
        let initial = initial
        let source = source
        let virtual = editing.virtualStructure
        editing.statusModel.message = contents != nil ? "Preparing placement contents…" : expansion == nil ? "Preparing transform…" : "Preparing expansion…"
        input.send(Request(transform: value, expansion: expansion, contents: contents)) { [self, weak editing] request, _, ticket in
            guard let editing, !editing.retired, !editing.busy else { return }
            do {
                guard await editing.document.revision == expectedRevision else {
                    throw WorldError.invalid("The document changed; cancel this preview and select again")
                }
                if original == nil {
                    let captured: PlacementPlan
                    if let initial {
                        captured = initial
                    } else if request.expansion != nil, let virtual, let source {
                        captured = PlacementPlan(
                            clipboard: virtual.value, origin: virtual.origin ?? source.selection.lower, blocks: !virtual.value.isEntityOnly)
                    } else if let source {
                        let read = try await editing.document.readSelection(source)
                        guard read.revision == expectedRevision else { throw WorldError.invalid("The document changed while capturing the selection") }
                        captured = PlacementPlan(
                            clipboard: read.value, origin: source.selection.lower, source: read,
                            blocks: source.entity == nil && (request.expansion != nil || editing.placement.blocks),
                            creatures: request.expansion != nil || source.entity != nil || editing.placement.creatures)
                    } else {
                        return
                    }
                    guard input.accepts(ticket), !editing.retired, editing.selectionModel.targetVersion == version else { return }
                    original = captured
                }
                guard let original, let reference else { return }
                let orientation = request.transform.orientation
                var placed: PlacementPlan?
                if let expansion = request.expansion {
                    placed = try await editing.previewPool.runCancellable { check in
                        try PatternExpansion.placement(from: original, along: expansion.axis, by: expansion.distance, check: check)
                    }
                } else {
                    let cached = request.contents == nil && rendered?.orientation == orientation ? candidate : nil
                    var plan = cached ?? original
                    if let contents = request.contents {
                        plan.blocks = contents.blocks
                        plan.creatures = contents.creatures
                    }
                    if cached == nil, orientation != .identity || plan.needsContents {
                        let allowed = editing.allowedStates
                        let input = plan
                        plan = try await editing.previewPool.runCancellable { check in
                            try input.transformed(
                                BlockTransform(orientation: orientation, allowLoss: !orientation.reflected), allowed: allowed, check: check)
                        }
                    }
                    plan.origin = request.transform.origin(of: reference)
                    if original.source != nil {
                        let moved = plan.origin != original.origin + orientation.originOffset(size: original.clipboard.size)
                        plan.action = PlacementPlan.Action(orientation: orientation, moved: moved)
                        plan.actionLabel = nil
                    }
                    placed = plan
                }
                guard input.accepts(ticket), !editing.retired, !editing.busy, editing.selectionModel.targetVersion == version,
                    await editing.document.revision == expectedRevision
                else { return }
                if request.expansion == nil, let placed { _ = try EditProposal.placement(placed).validatedEdits() }
                let followsCursor = editing.placement.followsCursor
                let cursor = editing.placement.pendingCursor
                editing.placement.freezePlacement()
                if original.source == nil {
                    editing.placement.followsCursor = followsCursor
                    if let placed {
                        let transformedAnchor = BlockTransform(orientation: request.transform.orientation).point(anchor, size: original.clipboard.size)
                        try editing.placement.transformStamp(
                            content: placed.content, anchor: transformedAnchor, blocks: request.contents?.blocks, creatures: request.contents?.creatures)
                        editing.placement.anchor = transformedAnchor
                    }
                }
                if let contents = request.contents {
                    if original.source != nil { _ = editing.placement.setContents(blocks: contents.blocks, creatures: contents.creatures) }
                    rememberContents(contents)
                    requestedContents = nil
                }
                candidate = placed
                rendered = request.transform
                publishing = true
                editing.replacePreview(placed.map(EditProposal.placement), accepting: editing.previewDataInput)
                publishing = false
                if original.source == nil, followsCursor, let cursor { editing.trackPlacement(cursor.ray) }
                editing.statusModel.message = request.expansion == nil ? "Transform preview · Apply or Cancel" : "Expand · Release to finish"
            } catch {
                if input.accepts(ticket), !(error is CancellationError) {
                    if request.contents != nil {
                        requestedContents = nil
                        requested = rendered ?? .identity
                    } else {
                        failed = true
                    }
                    editing.fail(WorldError.invalid(label + ": " + error.localizedDescription))
                }
            }
        }
    }

    package func finish(in editing: EditingSession, immediately: Bool? = nil) {
        let immediate = immediately ?? editing.brushModel.applyImmediately
        if !immediate, expansion == nil {
            recordStep()
            return
        }
        if !input.running, !editing.waitsForMovedStructurePreview {
            accept(in: editing, immediately: immediate)
            return
        }
        released = true
        finishing = Task { [weak editing] in
            await input.waitUntilIdle()
            guard !Task.isCancelled, let editing, !editing.retired else { return }
            if immediate, editing.waitsForMovedStructurePreview {
                try? await editing.previewWork.waitCancellable()
            }
            guard !Task.isCancelled, !editing.retired else { return }
            accept(in: editing, immediately: immediate)
            finishing = nil
        }
    }

    private func accept(in editing: EditingSession, immediately: Bool) {
        released = false
        if expansion != nil {
            if failed {
                editing.replacePreview(nil, accepting: nil)
                return
            }
            if candidate == nil {
                editing.statusModel.message = "Expansion is unchanged"
            } else if immediately {
                editing.apply()
            } else {
                editing.statusModel.message = "Expand preview · Apply or Cancel"
            }
            cancel()
            return
        }
        guard !failed else { return }
        recordStep()
        if immediately, original?.source != nil {
            editing.apply()
            cancel()
        }
    }

    private func recordStep() {
        if requested != lastStep {
            lastStep = requested
            steps += 1
        }
    }

    package func freeze() {
        let pending = input.running
        finishing?.cancel()
        finishing = nil
        input.cancel()
        released = false
        requestedContents = nil
        if pending { requested = rendered ?? .identity }
    }

    package func cancel() {
        freeze()
        original = nil
        initial = nil
        source = nil
        reference = nil
        candidate = nil
        rendered = nil
        requested = .identity
        steps = 0
        lastStep = .identity
        turns = 0
        failed = false
        expansion = nil
    }

    package func waitUntilIdle() async {
        await input.waitUntilIdle()
        await finishing?.value
    }
}
