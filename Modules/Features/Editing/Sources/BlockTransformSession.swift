import Concurrency
import Document
import Foundation
import Observation
import Voxel
import WorldModel

@Observable @MainActor package final class BlockTransformSession {
    package init() {}

    fileprivate struct Expansion: Sendable {
        let axis: BlockAxis
        let distance: Int
    }
    private struct Request: Sendable {
        let transform: GridTransform
        var expansion: Expansion?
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
    private var history: [GridTransform] = [.identity]
    private var cursor = 0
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
        fileprivate let history: [GridTransform]
        fileprivate let cursor: Int
        fileprivate let expansion: Expansion?
        fileprivate let turns: Int
        fileprivate let failed: Bool
        package var isActive: Bool { reference != nil }
        package var isFailed: Bool { failed }
        package var estimatedBytes: Int {
            max(
                original.map { editorClipboardBytes($0.clipboard) } ?? 0, initial.map { editorClipboardBytes($0.clipboard) } ?? 0,
                candidate.map { editorClipboardBytes($0.clipboard) } ?? 0) * 3 + history.count * 256
        }
        package static func == (lhs: Self, rhs: Self) -> Bool {
            if lhs.reference == nil, rhs.reference == nil { return true }
            return lhs.id == rhs.id && lhs.requested == rhs.requested
                && lhs.expansion?.axis == rhs.expansion?.axis && lhs.expansion?.distance == rhs.expansion?.distance
        }
    }
    package var historyState: HistoryState {
        HistoryState(
            id: contextID, original: original, initial: initial, anchor: anchor, source: source, reference: reference, candidate: candidate,
            rendered: rendered, requested: requested, history: history, cursor: cursor, expansion: expansion, turns: turns, failed: failed)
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
        history = value.history
        cursor = value.cursor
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
    package var canUndo: Bool { reference != nil && expansion == nil && (cursor > 0 || requested != history[cursor]) }
    package var canRedo: Bool { reference != nil && expansion == nil && requested == history[cursor] && cursor + 1 < history.count }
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

    package func move(_ position: BlockPosition, in editing: EditingSession) {
        guard begin(in: editing), let reference else { return }
        let current = requested.origin(of: reference)
        render(requested.moved(by: SIMD3(position.x - current.x, position.y - current.y, position.z - current.z)), in: editing)
    }

    package func rotate(_ turns: Int, in editing: EditingSession) {
        guard begin(in: editing), let reference else { return }
        let origin = requested.origin(of: reference)
        rotate(to: .identity.rotated(around: .y, quarters: turns), in: editing)
        move(origin, in: editing)
        self.turns = turns
    }

    package func rotate(around axis: BlockAxis, quarters: Int, from baseline: GridOrientation, in editing: EditingSession) {
        rotate(to: baseline.rotated(around: axis, quarters: quarters), in: editing)
    }

    package func rotate(to orientation: GridOrientation, in editing: EditingSession) {
        guard begin(in: editing) else { return }
        change(orientation.composed(with: requested.orientation.inverse), around: pivot, in: editing)
    }

    package func turn(around axis: BlockAxis, quarters: Int, pivot: SIMD3<Double>? = nil, in editing: EditingSession) {
        guard begin(in: editing) else { return }
        change(.identity.rotated(around: axis, quarters: quarters), around: pivot ?? self.pivot, in: editing)
    }

    package func mirror(around axis: BlockAxis, in editing: EditingSession) {
        guard begin(in: editing), let reference else { return }
        let center = requested.point(reference.lower.vector + SIMD3<Double>(reference.dimensions) / 2)
        change(.identity.mirrored(around: axis), around: center, in: editing)
    }

    private func change(_ orientation: GridOrientation, around pivot: SIMD3<Double>?, in editing: EditingSession) {
        guard let pivot else { return }
        do { render(try requested.applying(orientation, around: pivot), in: editing) } catch { editing.statusModel.showActionError(error.localizedDescription) }
    }

    package func expand(along axis: BlockAxis, by distance: Int, in editing: EditingSession) {
        guard expansion != nil || editing.preview == nil && reference == nil, begin(in: editing, expanding: true), !editing.fileBusy else { return }
        expansion = Expansion(axis: axis, distance: distance)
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
            guard history.count < 257 || cursor < history.count - 1 else {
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
        reference = bounds
        contextID = UUID()
        revision = editing.documentRevision
        selectionVersion = editing.selectionModel.targetVersion
        return true
    }

    private func render(_ value: GridTransform, in editing: EditingSession) {
        let label = expansion != nil ? "Expand" : value.orientation.reflected ? "Mirror" : value.orientation == .identity ? "Move" : "Rotate"
        editing.beginPreviewHistoryChange(label)
        requested = value
        failed = false
        let expectedRevision = revision
        let version = selectionVersion
        let initial = initial
        let source = source
        let virtual = editing.virtualStructure
        editing.statusModel.message = expansion == nil ? "Preparing transform…" : "Preparing expansion…"
        input.send(Request(transform: value, expansion: expansion)) { [self, weak editing] request, _, ticket in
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
                            clipboard: read.value, origin: source.selection.lower, source: source,
                            blocks: source.entity == nil && (request.expansion != nil || editing.placement.blocks),
                            creatures: request.expansion != nil || source.entity != nil || editing.placement.creatures)
                    } else {
                        return
                    }
                    guard input.accepts(ticket), !editing.retired, editing.selectionModel.targetVersion == version else { return }
                    original = captured
                }
                guard let original, let reference else { return }
                let allowed = editing.allowedStates
                let cached = rendered?.orientation == request.transform.orientation ? candidate : nil
                let placed = try await editing.previewPool.runCancellable { check -> PlacementPlan? in
                    try check()
                    if let expansion = request.expansion {
                        return try PatternExpansion.placement(from: original, along: expansion.axis, by: expansion.distance, check: check)
                    }
                    var plan = cached ?? original
                    if cached == nil, request.transform.orientation != .identity {
                        plan = try plan.transformed(
                            BlockTransform(orientation: request.transform.orientation, allowLoss: !request.transform.orientation.reflected), allowed: allowed)
                    }
                    plan.origin = request.transform.origin(of: reference)
                    if original.source != nil {
                        let moved = plan.origin != original.origin + request.transform.orientation.originOffset(size: original.clipboard.size)
                        plan.actionLabel =
                            request.transform.orientation.reflected
                            ? "Mirror" : request.transform.orientation == .identity ? "Move" : moved ? "Move and rotate" : "Rotate"
                    }
                    return plan
                }
                guard input.accepts(ticket), !editing.retired, !editing.busy, editing.selectionModel.targetVersion == version,
                    await editing.document.revision == expectedRevision
                else { return }
                if let proposal = placed.map(EditProposal.placement) { _ = try proposal.validatedEdits() }
                candidate = placed
                rendered = request.transform
                let followsCursor = editing.placement.followsCursor
                editing.placement.freezePlacement()
                if original.source == nil {
                    editing.placement.followsCursor = followsCursor
                    if let placed {
                        let transformedAnchor = BlockTransform(orientation: request.transform.orientation).point(anchor, size: original.clipboard.size)
                        try editing.placement.transformStamp(clipboard: placed.clipboard, anchor: transformedAnchor)
                    }
                }
                publishing = true
                editing.replacePreview(placed.map(EditProposal.placement), accepting: editing.pendingNBTDraft)
                publishing = false
                editing.statusModel.message = request.expansion == nil ? "Transform preview · Apply to accept · Undo steps back" : "Expand · Release to finish"
            } catch {
                if input.accepts(ticket), !(error is CancellationError) {
                    failed = true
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
        if !input.running {
            accept(in: editing, immediately: immediate)
            return
        }
        released = true
        finishing = Task { [weak editing] in
            await input.waitUntilIdle()
            guard !Task.isCancelled, let editing, !editing.retired else { return }
            accept(in: editing, immediately: immediate)
            finishing = nil
        }
    }

    private func accept(in editing: EditingSession, immediately: Bool) {
        released = false
        guard !failed else { return }
        if expansion != nil {
            if immediately, candidate?.isExpansion == true { editing.apply() }
            cancel()
            return
        }
        recordStep()
        if immediately, original?.source != nil {
            editing.apply()
            cancel()
        }
    }

    private func recordStep() {
        if requested != history[cursor] {
            history.removeSubrange((cursor + 1)..<history.count)
            history.append(requested)
            cursor += 1
        }
    }

    @discardableResult package func navigate(_ offset: Int, in editing: EditingSession) -> Bool {
        guard !editing.busy, !editing.retired, offset < 0 ? canUndo : canRedo else { return false }
        freeze()
        if requested == history[cursor] || offset > 0 { cursor += offset }
        render(history[cursor], in: editing)
        return true
    }

    package func restore(_ checkpoint: GridTransform, in editing: EditingSession) {
        guard reference != nil else { return }
        freeze()
        render(checkpoint, in: editing)
    }

    package func freeze() {
        finishing?.cancel()
        finishing = nil
        input.cancel()
        released = false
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
        history = [.identity]
        cursor = 0
        turns = 0
        failed = false
        expansion = nil
    }

    package func waitUntilIdle() async {
        await input.waitUntilIdle()
        await finishing?.value
    }
}
