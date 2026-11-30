import Document
import Foundation
import Meshing
import Voxel
import WorldModel

@MainActor package final class TrackpadRotationSession {
    package init() {}
    package var invalidated: (() -> Void)?
    package var aligned: (() -> Void)?
    package var motionEnabled = true {
        didSet {
            if motionEnabled != oldValue, preview != nil { invalidated?() }
        }
    }
    package private(set) var preview: PreparedPreview?
    package private(set) var degrees = 0.0
    package private(set) var active = false
    private var showsMotion: Bool { motionEnabled && preview != nil }
    private var ending = false
    private var sense = 1
    private var snapped = 0
    private var center = SIMD3<Double>.zero
    private var baseline = GridOrientation.identity
    private weak var editing: EditingSession?
    private var selectionVersion: UInt64 = 0
    private var revision: UInt64 = 0
    private var generation: UInt64 = 0
    private var preparing: Task<Void, Never>?
    private var finishing: Task<Void, Never>?

    deinit {
        preparing?.cancel()
        finishing?.cancel()
    }

    package func rotation(in editing: EditingSession) -> PreviewRotation? {
        guard active, self.editing === editing, !editing.retired else { return nil }
        guard ending || editing.selectionModel.targetVersion == selectionVersion && editing.documentRevision == revision else {
            cancel()
            return nil
        }
        return showsMotion ? PreviewRotation(center: center, radians: RotationSense.radians(degrees, around: .y)) : nil
    }

    @discardableResult package func update(_ delta: Double, camera: CameraSnapshot, counterclockwise: Int? = nil, in editing: EditingSession) -> Bool {
        guard delta.isFinite, abs(delta) <= 3600, !ending else { return false }
        let wasActive = active
        if !active {
            guard !editing.busy, !editing.retired, !editing.blockTransform.isRunning, editing.selectedEntity == nil,
                editing.rotationAxes.contains(.y), editing.preview == nil || editing.preview?.isPlacement == true,
                let bounds = editing.preview?.placement?.selection ?? editing.selection
            else { return false }
            self.editing = editing
            selectionVersion = editing.selectionModel.targetVersion
            revision = editing.documentRevision
            center = editing.blockTransform.pivot ?? bounds.lower.vector + GridOrientation.identity.pivot(size: bounds.dimensions)
            let toward = camera.orthographicSpan == nil ? camera.position - center : -SIMD3<Double>(camera.forward)
            sense = counterclockwise ?? RotationSense.counterclockwise(.y, toward: toward, previous: sense)
            baseline = editing.blockTransform.rotation
            active = true
            degrees = 0
            snapped = 0
            if motionEnabled { prepare(in: editing) }
        }
        guard self.editing === editing, !editing.retired, !editing.busy, editing.selectionModel.targetVersion == selectionVersion,
            editing.documentRevision == revision
        else {
            cancel()
            return false
        }
        let previous = degrees
        degrees = max(-360_000, min(360_000, previous + delta * Double(sense)))
        let next = Int((abs(degrees) + 1e-8) / 90) * (degrees < 0 ? -1 : 1)
        if next != snapped {
            snapped = next
            aligned?()
        }
        if !wasActive || showsMotion && degrees != previous { invalidated?() }
        return true
    }

    private func prepare(in editing: EditingSession) {
        let placed = editing.preview?.placement
        if let placed {
            guard placed.repeatCount == 1, placed.tail == nil, placed.blocks, placed.creatures, placed.includeAir, case .any = placed.predicate else { return }
        }
        let ticket = generation
        let request = editing.selectionRequest
        let source = placed == nil ? request : placed?.source
        let version = selectionVersion
        preparing = Task { [weak self, weak editing] in
            guard let self, let editing, let materials = editing.exportMaterials else { return }
            defer { if generation == ticket { preparing = nil } }
            do {
                let captured: CapturedSelection?
                if let source { captured = try await editing.document.readSelection(source) } else { captured = nil }
                try Task.checkCancellation()
                guard generation == ticket, active, !editing.retired, editing.selectionModel.targetVersion == version,
                    await editing.document.revision == revision
                else { return }
                guard let value = placed?.clipboard ?? captured?.value, let origin = placed?.origin ?? request?.selection.lower else { return }
                let plan = placed ?? PlacementPlan(clipboard: value, origin: origin, source: captured)
                let inputs = try await editing.previewPool.runCancellable { check in
                    try check()
                    guard value.indices.count <= PreviewGeometry.faceLimit else {
                        throw WorldError.invalid("Large rotation preview: bounds only above 131,072 cells")
                    }
                    let bounds = value.selection(at: origin)
                    let context = Set(BlockSelection(bounds.lower + SIMD3(repeating: -1), bounds.upper + SIMD3(repeating: 1)).columns)
                    return (try EditProposal.placement(plan).validatedEdits(), context)
                }
                let prepared = try await editing.document.prepareEdit(inputs.0, label: "Rotation preview", context: inputs.1)
                guard !Task.isCancelled, generation == ticket, active, !editing.retired, editing.selectionModel.targetVersion == version,
                    await editing.document.revision == revision, await editing.document.matches(prepared.edit)
                else { return }
                let geometry = try await editing.previewPool.runCancellable { check in
                    try PreviewGeometry.placement(
                        value, at: origin, removing: captured?.value, from: source?.selection.lower, materials: materials, context: prepared.after, check: check
                    )
                }
                guard !Task.isCancelled, generation == ticket, active, !editing.retired, editing.selectionModel.targetVersion == version,
                    await editing.document.revision == revision
                else { return }
                let render = try await editing.showPreview(geometry)
                guard !Task.isCancelled, generation == ticket, active, !editing.retired, editing.selectionModel.targetVersion == version,
                    await editing.document.matches(prepared.edit)
                else { return }
                preview = render
                if showsMotion { invalidated?() }
            } catch is CancellationError {
            } catch {
                if generation == ticket, active, !editing.retired, editing.selectionModel.targetVersion == version,
                    await editing.document.revision == revision
                {
                    editing.fail(error, "Rotation preview", selection: placed?.selection ?? request?.selection)
                }
            }
        }
    }

    package func finish(in editing: EditingSession) {
        guard active, self.editing === editing, !ending, !editing.retired, !editing.busy, editing.selectionModel.targetVersion == selectionVersion,
            editing.documentRevision == revision
        else {
            cancel()
            return
        }
        let turns = Int((degrees / 90).rounded())
        guard turns % 4 != 0 else {
            cancel()
            return
        }
        if turns != snapped { aligned?() }
        ending = true
        let target = Double(turns) * 90
        let redraw = showsMotion && degrees != target
        degrees = target
        editing.blockTransform.rotate(around: .y, quarters: turns, from: baseline, in: editing)
        editing.blockTransform.finish(in: editing)
        let ticket = generation
        finishing = Task { [weak self, weak editing] in
            guard let self, let editing else { return }
            await editing.blockTransform.waitUntilIdle()
            await editing.waitForAction()
            await editing.previewWork.wait()
            if generation == ticket { clear() }
        }
        if redraw { invalidated?() }
    }

    @discardableResult package func cancel() -> Bool {
        let wasActive = active && !ending
        clear()
        return wasActive
    }

    private func clear() {
        let wasActive = active
        generation &+= 1
        preparing?.cancel()
        preparing = nil
        finishing?.cancel()
        finishing = nil
        preview = nil
        active = false
        ending = false
        degrees = 0
        editing = nil
        if wasActive { invalidated?() }
    }

    package func waitForPreview() async { await preparing?.value }
    package func waitUntilIdle() async { await finishing?.value }
}
