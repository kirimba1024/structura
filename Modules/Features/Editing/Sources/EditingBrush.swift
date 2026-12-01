import Analysis
import Concurrency
import DataEditing
import Diagnostics
import Document
import Formats
import Foundation
import Meshing
import Voxel
import WorldModel

struct EditingStrokeState {
    enum Release: Equatable { case preview, immediate }
    var release: Release?
    var released: Bool { release != nil }
    var brush: BrushStroke?
    var states: [BlockPosition: BlockState] = [:]
    var surface: SurfacePlacement.Surface?
    var tool = PointerTool.paint
    var terrain: TerrainBrushSettings?
    var resolvingSamples = false
    var previewDirty = false
}

package struct BrushStrokeFeedback {
    package let outline: BrushStrokeOutline?
    package let stampBounds: [BlockSelection]
    package let entities: EntityStrokePreview?
    var isEmpty: Bool { outline == nil && stampBounds.isEmpty && entities == nil }
}

extension EditingSession {
    package func restorePointerTool(_ tool: PointerTool) {
        guard !retired else { return }
        selectionModel.picking.cancel()
        brushHoverWork.cancel()
        brushHoverKey = nil
        placement.hint = nil
        brushModel.pointerTool = tool
    }

    package func choosePointerTool(_ tool: PointerTool, keepingSelection: Bool = false, keepingPreview: Bool = false) {
        closeHistoryInspection()
        guard !busy, preview == nil || keepingPreview else { return }
        let sameTargetMode = tool == brushModel.pointerTool
        selectionModel.picking.cancel()
        if !keepingPreview { cancelStroke() }
        placement.freezeStamping()
        if !keepingSelection, tool != .select, selectedEntity != nil, !focusRegion() { clear() }
        brushModel.pointerTool = tool
        if !keepingPreview { hoverBrush(at: sameTargetMode ? brushHoverPoint : nil, surface: brushHoverSurface) }
    }

    package func beginStroke(_ ray: BlockRay) {
        guard !retired, brushModel.pointerTool != .select else { return }
        if enqueueBrushGesture(ray, structure: false) { return }
        guard !busy, brushModel.pointerTool != .select, preview == nil else { return }
        selectionModel.picking.cancel()
        cancelStroke(preservingQueued: true)
        let hover = presentedPreview?.brushHover
        let preservesHover =
            hover != nil && hover == currentBrushHoverRequest && presentedPreview?.render != nil
            && presentedPreview?.generation == previewGeneration
        brushHoverWork.cancel()
        brushHoverKey = nil
        if preservesHover { _ = placement.takeHint() } else { placement.hint = nil }
        let terrain: TerrainBrushSettings?
        do {
            terrain = usesTerrainBrush ? try terrainSettings() : nil
        } catch {
            fail(error)
            return
        }
        var brush = BrushStroke(settings: brushSettings, height: height)
        brush.limit = brushBounds
        strokeState = EditingStrokeState(brush: brush, tool: brushModel.pointerTool, terrain: terrain)
        brushModel.strokeActive = true
        enqueueStroke(ray)
    }

    package func sampleStroke(_ ray: BlockRay) {
        if enqueueBrushSample(ray) { return }
        guard brushModel.strokeActive, !strokeState.released else { return }
        enqueueStroke(ray)
    }

    private func enqueueStroke(_ ray: BlockRay) {
        guard strokeSamples.append(ray) else {
            cancelStroke()
            fail(WorldError.invalid("The brush input queue is full; the stroke was cancelled without changing blocks"))
            return
        }
        guard !strokeInput.running else { return }
        strokeState.resolvingSamples = true
        strokeInput.start { [self] ticket in
            do {
                while strokeInput.accepts(ticket), let rays = strokeSamples.take() {
                    try await sampleStroke(rays, ticket: ticket)
                }
                guard strokeInput.accepts(ticket) else { return }
                strokeState.resolvingSamples = false
                updateStrokePreview()
            } catch is CancellationError {
                if strokeInput.accepts(ticket) { cancelStroke() }
            } catch {
                guard strokeInput.accepts(ticket) else { return }
                cancelStroke()
                fail(error)
            }
        }
    }

    private func sampleStroke(_ rays: [BlockRay], ticket: OperationTicket) async throws {
        guard let current = strokeState.brush else { return }
        let document = document
        let bounds = brushBounds
        let mask = isolationMask
        var hits: [(BlockPosition, SurfacePlacement.Surface?, BrushEditInput)] = []
        for var ray in rays {
            try Task.checkCancellation()
            ray.stopsAtUnavailable = true
            if let mask {
                let visible = ray.visible
                ray.visible = { mask.contains($0) && (visible?($0) ?? true) }
            }
            ray.bounds = bounds
            let input = brushEditInput(for: strokeState.tool)
            ray.placementNames = input.placementNames
            let point: BlockPosition?
            var surface: SurfacePlacement.Surface?
            if input.targetsEntities {
                ray.entityFilter = { input.targetsEntity($0) }
                let target = try await ray.target { try await document.buildingColumn($0) }
                point = try input.point(from: target)
            } else if strokeState.tool == .paint {
                let hit = try await ray.brushHit(placing: brushModel.placeBlocks, planeY: buildPlaneY, inside: bounds) { try await document.buildingColumn($0) }
                point = hit?.position
                surface = hit?.placement
            } else {
                point = try await ray.pick { try await document.buildingColumn($0) }
            }
            guard strokeInput.accepts(ticket) else { return }
            if let point { hits.append((point, surface, input)) }
        }
        if current.first == nil, let hover = presentedPreview?.brushHover {
            let first = hits.first.map { brushHoverRequest(at: $0.0, surface: $0.1) }
            if first != hover { presentPreview(nil) }
        }
        guard !hits.isEmpty else { return }
        let previousStates = strokeState.states
        let previousSurface = strokeState.surface
        let outlineShape: BrushStrokeOutline.Shape = strokeState.terrain == nil ? .volume : .surface
        let erasing = strokeState.tool == .erase || strokeState.terrain?.operation == .lower
        let samples = hits
        let (brush, states, surface, outline, changed) = try await previewPool.runCancellable { check in
            var next = current
            var states = previousStates
            var surface = previousSurface
            var changed = false
            for (point, placement, input) in samples {
                try check()
                guard point != next.last || placement != surface else { continue }
                let repeated = point == next.last
                let additions = try next.append(point, check: check)
                changed = changed || !additions.isEmpty
                if input.place, !input.erase, let placement {
                    let base = try SurfacePlacement.state(input.material.identifier)
                    let state = try SurfacePlacement.state(input.material.identifier, on: placement)
                    if state != base || !states.isEmpty {
                        let touched = repeated ? Set(next.settings.offsets.map { point + $0 }).intersection(next.cells) : additions
                        for cell in touched where states[cell] != (state == base ? nil : state) {
                            states[cell] = state == base ? nil : state
                            changed = true
                        }
                    }
                }
                surface = placement
            }
            let outline = changed ? try BrushStrokeOutline.build(next.cells, shape: outlineShape, erase: erasing, check: check) : nil
            return (next, states, surface, outline, changed)
        }
        guard strokeInput.accepts(ticket) else { return }
        if let bounds, let painted = brush.bounds,
            !bounds.contains(painted.lower) || !bounds.contains(painted.upper)
        {
            throw WorldError.invalid("Keep the brush inside the structure")
        }
        strokeState.brush = brush
        strokeState.states = states
        strokeState.surface = surface
        if changed {
            strokePreviewWork.cancel()
            previewWork.cancel()
            strokeState.previewDirty = strokeState.terrain == nil
            strokeOutline = outline
        }
    }

    private func updateStrokePreview() {
        guard let stroke = strokeState.brush else { return }
        if let settings = strokeState.terrain {
            let outline = strokeOutline
            statusModel.message =
                "\(settings.operation.rawValue) footprint · \(outline?.columns ?? 0) columns\(outline?.simplified == true ? " · bounds outline" : "") · Release to inspect"
            if strokeState.released { finishStrokePreview() }
            return
        }
        guard strokeState.previewDirty else {
            if strokeState.released, !strokePreviewWork.running { finishStrokePreview() }
            return
        }
        strokeState.previewDirty = false
        let overrides = strokeState.states
        let input = brushEditInput(for: strokeState.tool)
        let mask = isolationMask
        let limit = brushBounds
        strokePreviewWork.start { [self] ticket in
            do {
                let edit = try await prepareStrokePreview(stroke, overrides: overrides, input: input, limit: limit, mask: mask)
                guard strokePreviewWork.accepts(ticket) else { return }
                replacePreview(
                    edit.map { .edit($0, label: strokeState.tool == .erase ? "Erase stroke" : "Paint stroke", brush: true) }, accepting: previewDataInput)
                let coverage = strokeOutline?.simplified == true ? " · bounds outline" : ""
                statusModel.message =
                    "\(strokeState.tool == .erase ? "Erase" : "Paint") preview · \(edit?.cells?.count.formatted() ?? "0") blocks\(coverage) · Release to finish"
                if strokeState.release == .immediate, isolation == nil, presentedPreview?.render == nil {
                    finishPreparedStroke()
                } else if strokeState.released {
                    finishStrokePreview()
                }
            } catch is CancellationError {
            } catch {
                guard strokePreviewWork.accepts(ticket) else { return }
                cancelStroke()
                fail(error)
            }
        }
    }

    package func releaseStroke(_ ray: BlockRay? = nil) {
        if enqueueBrushSample(ray, releasing: true) { return }
        guard brushModel.strokeActive, !strokeState.released else { return }
        if let ray { sampleStroke(ray) }
        strokeState.release = brushModel.applyImmediately ? .immediate : .preview
        if !strokeInput.running, !strokePreviewWork.running { updateStrokePreview() }
    }

    @discardableResult package func cancelActiveStroke() -> Bool {
        guard brushModel.strokeActive || placement.drawingStructureStroke || waitsToApplyBrushPreview || gestureQueue.pending else { return false }
        cancelStroke()
        return true
    }

    package func cancelStroke(preservingQueued: Bool = false) {
        let pending = gestureQueue.pending
        if !preservingQueued { gestureQueue.cancel() }
        let structure = placement.drawingStructureStroke
        cancelStructureStroke()
        guard pending || structure || brushModel.strokeActive || strokeInput.running || strokePreviewWork.running || strokeOutline != nil else { return }
        if strokeOutline != nil, preparing { operations.cancelPreparation() }
        strokeInput.cancel()
        strokePreviewWork.cancel()
        strokeSamples = BrushStrokeSamples()
        strokeOutline = nil
        strokeState = EditingStrokeState()
        brushModel.strokeActive = false
        replacePreview(nil, accepting: nil)
        statusModel.message = "Stroke cancelled"
    }

    var canApplyReleasedStroke: Bool {
        strokeState.release == .preview && strokeState.terrain == nil && !strokeState.resolvingSamples
            && !strokeState.previewDirty && !strokePreviewWork.running && preview?.brush == true
    }

    package func waitForStroke() async {
        while strokeInput.running || strokePreviewWork.running {
            await strokeInput.wait()
            await strokePreviewWork.wait()
        }
    }

    func waitForReleasedStroke() async {
        await waitForStroke()
        if strokeState.released { await previewWork.wait() }
    }

    package var waitsToApplyBrushPreview: Bool {
        guard case .stamps = preview else { return false }
        return strokePreviewWork.running
    }

    func applyBrushPreviewWhenReady() {
        let generation = previewGeneration
        strokePreviewWork.start { [self] ticket in
            do { try await previewWork.waitCancellable() } catch {
                if strokePreviewWork.accepts(ticket) { gestureQueue.cancel() }
                return
            }
            guard strokePreviewWork.accepts(ticket) else { return }
            guard previewGeneration == generation, presentedPreview?.generation == generation, previewFailure == nil else {
                gestureQueue.cancel()
                return
            }
            if previewHasNoChanges {
                replacePreview(nil, accepting: nil)
                statusModel.message = "No blocks or entities changed"
                if gestureQueue.pending { drainBrushGestures() }
            } else {
                apply()
            }
        }
    }

    func waitForOperationAndBrushPreview() async {
        await operations.waitForAction()
        if waitsToApplyBrushPreview {
            await strokePreviewWork.wait()
            await operations.waitForAction()
        }
    }

    private func prepareStrokePreview(
        _ stroke: BrushStroke, overrides: [BlockPosition: BlockState], input: BrushEditInput, limit: BlockSelection?, mask: IsolationMask?
    ) async throws -> RegionEdit? {
        guard let selection = stroke.bounds else { return nil }
        let edit: RegionEdit? = try await previewPool.runCancellable { check in
            let cells = mask.map { input.clipsToIsolation ? stroke.cells.filter($0.contains) : stroke.cells } ?? stroke.cells
            guard !cells.isEmpty else { return nil }
            return try input.edit(
                in: selection, cells: cells, overrides: overrides,
                allowed: {
                    limit?.contains($0) != false && (!input.clipsToIsolation || mask?.contains($0) != false)
                }, check: check)
        }
        guard let edit else { return nil }
        return try await completePaint(edit, input: input, limit: limit, mask: mask)
    }

    private func finishStrokePreview() {
        guard !strokeState.resolvingSamples else { return }
        if strokeState.terrain == nil, previewWork.running, previewNeedsPreparation {
            statusModel.message = "Preparing \(strokeState.tool.rawValue) preview…"
            return
        }
        finishPreparedStroke()
    }

    func clearResolvedStrokeOutline() {
        guard !brushModel.strokeActive, let presentation = presentedPreview,
            presentation.render != nil || !presentation.proposal.brush || presentation.edit?.hasChanges != true || previewFailure != nil
        else { return }
        strokeOutline = nil
    }

    func finishPreparedStroke() {
        guard strokeState.released, !strokeState.resolvingSamples, !strokeState.previewDirty else { return }
        let current = strokeState
        strokeSamples = BrushStrokeSamples()
        strokeState = EditingStrokeState()
        brushModel.strokeActive = false
        if let settings = current.terrain, let stroke = current.brush {
            prepareTerrainStroke(stroke, settings: settings, immediately: current.release == .immediate)
            return
        }
        if preview == nil {
            strokeOutline = nil
        } else if presentedPreview?.generation == previewGeneration {
            clearResolvedStrokeOutline()
        }
        if previewHasNoChanges {
            replacePreview(nil, accepting: nil)
            statusModel.message = "No blocks or entities changed"
            if gestureQueue.pending { drainBrushGestures() }
            return
        }
        if let failure = previewFailure {
            statusModel.message = "\(current.tool.rawValue) preview unavailable · " + failure
        } else {
            let outline = strokeOutline != nil && presentedPreview?.edit?.hasChanges == true ? " · bounds outline" : ""
            statusModel.message =
                preview == nil ? "No blocks under the brush" : "\(current.tool == .erase ? "Erase" : "Paint") preview\(outline) · Apply or Cancel"
        }
        if current.release == .immediate { apply() }
    }

    package func selectSurface() {
        guard !busy, let selection else { return }
        let above = selectionModel.surfaceAbove
        prepareClipboard(above ? "Above surface" : "Surface", includingEntities: false) { value, check in
            let cells = try value.surfaceCells(in: selection, above: above, check: check)
            guard !cells.isEmpty else {
                throw WorldError.invalid(above ? "No empty cell above the surface fits inside the selection" : "The selection has no surface blocks")
            }
            return cells
        } receive: { cells in
            self.selectionModel.shape = .box
            self.selectionModel.thickness = 1
            self.selectedCells = cells
            self.replacePreview(nil, accepting: nil)
            let count = cells.count.formatted()
            self.statusModel.message =
                above
                ? "Selected \(count) cells above the surface · Use Replace selected blocks to fill them"
                : "Selected \(count) surface blocks · Use Replace selected blocks to change or clear them"
        }
    }

    package func selectExposed() {
        guard !busy, let selection else { return }
        prepareAction("Exposed") { document, id in
            let result = try await document.exposedBlocks(in: selection, id: id)
            let coverage = result.limited ? " · Some neighboring faces exceeded the selection budget" : ""
            guard !result.cells.isEmpty else {
                let message = result.limited ? "No blocks next to air in the checked area" : "The selection has no blocks next to air"
                throw WorldError.invalid(message + coverage)
            }
            return (result.cells, coverage)
        } receive: { cells, coverage in
            self.selectionModel.shape = .box
            self.selectionModel.thickness = 1
            self.selectedCells = cells
            self.replacePreview(nil, accepting: nil)
            let detail = coverage.isEmpty ? " · Use Replace selected blocks to change or clear them" : coverage
            self.statusModel.message = "Selected \(cells.count.formatted()) blocks next to air" + detail
        }
    }
}
