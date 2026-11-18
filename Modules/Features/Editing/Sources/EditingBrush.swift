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
    var previewDirty = false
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

    package func choosePointerTool(_ tool: PointerTool, terrain: Bool = false, keepingSelection: Bool = false, keepingPreview: Bool = false) {
        closeHistoryInspection()
        guard !busy, preview == nil || keepingPreview else { return }
        let sameTargetMode = tool == brushModel.pointerTool && (tool != .paint || terrain == usesTerrainBrush)
        selectionModel.picking.cancel()
        if !keepingPreview { cancelStroke() }
        placement.freezeStamping()
        if !keepingSelection, tool != .select, selectedEntity != nil, !focusRegion() { clear() }
        if brushModel.brushOperation != .paint { brushModel.lastTerrainOperation = brushModel.brushOperation }
        if tool == .paint { brushModel.brushOperation = terrain ? brushModel.lastTerrainOperation : .paint }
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
        strokeState.previewDirty = strokeState.previewDirty || strokePreviewWork.running || previewWork.running
        strokePreviewWork.cancel()
        previewWork.cancel()
        guard !strokeInput.running else { return }
        strokeInput.start { [self] ticket in
            do {
                while strokeInput.accepts(ticket), let rays = strokeSamples.take() {
                    try await sampleStroke(rays, ticket: ticket)
                }
                guard strokeInput.accepts(ticket) else { return }
                updateStrokePreview()
            } catch is CancellationError {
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
                let target = try await ray.target { try await document.buildingColumn($0) }
                point = try input.point(from: target)
            } else if strokeState.tool == .paint, strokeState.terrain == nil {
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
        let result = try await previewPool.runCancellable { check in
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
        if let bounds, let painted = result.0.bounds,
            !bounds.contains(painted.lower) || !bounds.contains(painted.upper)
        {
            throw WorldError.invalid("Keep the brush inside the structure")
        }
        strokeState.brush = result.0
        strokeState.states = result.1
        strokeState.surface = result.2
        strokeState.previewDirty = strokeState.previewDirty || result.4
        if let outline = result.3 { strokeOutline = outline }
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
            if strokeState.released { finishStrokePreview() }
            return
        }
        strokeState.previewDirty = false
        let generation = strokeInput.generation
        let overrides = strokeState.states
        let input = brushEditInput(for: strokeState.tool)
        let mask = isolationMask
        let limit = brushBounds
        strokePreviewWork.start { [self] ticket in
            do {
                let edit = try await prepareStrokePreview(stroke, overrides: overrides, input: input, limit: limit, mask: mask)
                guard strokePreviewWork.accepts(ticket), strokeInput.generation == generation, brushModel.strokeActive else { return }
                replacePreview(
                    edit.map { .edit($0, label: strokeState.tool == .erase ? "Erase stroke" : "Paint stroke", brush: true) }, accepting: pendingNBTDraft)
                let coverage = strokeOutline?.simplified == true ? " · bounds outline" : ""
                statusModel.message =
                    "\(strokeState.tool == .erase ? "Erase" : "Paint") preview · \(edit?.cells?.count.formatted() ?? "0") blocks\(coverage) · Release to finish"
                if strokeState.released { finishStrokePreview() }
            } catch is CancellationError {
            } catch {
                guard strokePreviewWork.accepts(ticket), strokeInput.generation == generation else { return }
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
        guard brushModel.strokeActive || placement.drawingStructureStroke || gestureQueue.pending else { return false }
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
        let immediately = strokeState.release == .immediate
        if strokeState.terrain == nil, previewWork.running, !immediately || presentedPreview?.render != nil {
            statusModel.message = "Preparing \(strokeState.tool.rawValue) preview…"
            return
        }
        finishPreparedStroke()
    }

    func finishPreparedStroke() {
        let current = strokeState
        strokeSamples = BrushStrokeSamples()
        strokeState = EditingStrokeState()
        brushModel.strokeActive = false
        if let settings = current.terrain, let stroke = current.brush {
            prepareTerrainStroke(stroke, settings: settings)
            return
        }
        if let failure = previewFailure {
            statusModel.message = "\(current.tool.rawValue) preview unavailable · " + failure
        } else {
            statusModel.message = preview == nil ? "No blocks under the brush" : "\(current.tool == .erase ? "Erase" : "Paint") preview · Apply or Cancel"
        }
        if current.release == .immediate { apply() }
    }

    package func prepareExtrusion() {
        guard let selection, selection.dimensions[brushModel.extrudeAxis.index] != 1,
            let axis = BlockAxis.allCases.first(where: { selection.dimensions[$0.index] == 1 })
        else { return }
        switch axis {
        case .x: brushModel.extrudeDirection = .east
        case .y: brushModel.extrudeDirection = .up
        case .z: brushModel.extrudeDirection = .south
        }
    }

    package var extrusionTarget: BlockSelection? {
        guard let selection, selection.dimensions[brushModel.extrudeAxis.index] == 1,
            (1...128).contains(brushModel.extrudeDistance)
        else { return nil }
        let delta = brushModel.extrudeDirection.vector &* SIMD3(repeating: brushModel.extrudeDistance)
        return selection.union(BlockSelection(selection.lower + delta, selection.upper + delta))
    }

    package var extrusionUnavailable: String? {
        if busy || fileBusy { return "Wait for the current operation to finish" }
        if preview != nil { return "Apply or cancel the current preview first" }
        if selection == nil || selectedEntity != nil || selectedGroup != nil || virtualStructure != nil { return "Select a layer of existing blocks first" }
        if !(1...128).contains(brushModel.extrudeDistance) { return "Choose an extension distance of 1–128 blocks" }
        guard let target = extrusionTarget else { return "Select a one-block-thick layer perpendicular to this direction" }
        do { try target.validateEdit() } catch { return error.localizedDescription }
        return nil
    }

    package func proposeExtrude() {
        guard extrusionUnavailable == nil, let selection else { return }
        let axis = brushModel.extrudeAxis
        let distance = brushModel.extrudeDistance * brushModel.extrudeDirection.vector[axis.index]
        let shape = selectionModel.shape
        let cells = selectedCells
        let thickness = selectionModel.thickness
        prepareProposal("Extend layer") { value, check in
            let filtered = try value.filtered(in: selection, shape: shape, cells: cells, thickness: thickness, check: check)
            let result = try filtered.extruded(axis: axis, distance: distance, check: check)
            var origin = SIMD3(selection.lower.x, selection.lower.y, selection.lower.z)
            origin[axis.index] += min(0, distance)
            let target = result.selection(at: BlockPosition(x: origin.x, y: origin.y, z: origin.z))
            try target.validateEdit()
            return .placement(PlacementPlan(clipboard: result, origin: target.lower, label: "Extend layer"))
        }
    }

    package func selectSurface(above: Bool = false) {
        guard !busy, let selection else { return }
        prepareClipboard(above ? "Above surface" : "Surface") { value, check in
            let cells = try value.surfaceCells(in: selection, above: above, check: check)
            guard !cells.isEmpty else {
                throw WorldError.invalid(above ? "No empty cell above the surface fits inside the selection" : "The selection has no surface blocks")
            }
            return cells
        } receive: { cells in
            self.selectedCells = cells
            self.replacePreview(nil, accepting: nil)
            let count = cells.count.formatted()
            self.statusModel.message =
                above ? "Selected \(count) cells above the surface · Choose Fill to cover it" : "Selected \(count) surface blocks · Choose Fill or Erase"
        }
    }

    package func selectExposed() {
        guard !busy, let selection else { return }
        let low = selection.lower
        let high = selection.upper
        let grown = BlockSelection(BlockPosition(x: low.x - 1, y: low.y - 1, z: low.z - 1), BlockPosition(x: high.x + 1, y: high.y + 1, z: high.z + 1))
        let region = (try? grown.validateEdit()) == nil ? selection : grown
        let margin = region == grown ? SIMD3(1, 1, 1) : SIMD3<Int>.zero
        prepareClipboard("Exposed", region: region) { value, check in
            let cells = try value.exposedCells(in: selection, margin: margin, check: check)
            guard !cells.isEmpty else { throw WorldError.invalid("The selection has no blocks next to air") }
            return cells
        } receive: { cells in
            self.selectedCells = cells
            self.replacePreview(nil, accepting: nil)
            self.statusModel.message = "Selected \(cells.count.formatted()) blocks next to air · Choose Fill, Erase or Replace"
        }
    }
}
