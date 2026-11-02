import Analysis
import Concurrency
import DataEditing
import Diagnostics
import Voxel
import Meshing
import Formats
import WorldModel
import Foundation

extension EditingSession {
    package func choosePointerTool(_ tool: PointerTool,terrain: Bool = false,keepingSelection: Bool = false,keepingPreview: Bool = false) {
        closeHistoryInspection()
        guard !busy,preview == nil || keepingPreview else { return }
        selectionModel.picking.cancel()
        if !keepingPreview { cancelStroke() }
        placement.stopStamping()
        if !keepingSelection,tool != .select,selectedEntity != nil,!focusRegion() { clear() }
        if brushModel.brushOperation != .paint { brushModel.lastTerrainOperation = brushModel.brushOperation }
        if tool == .paint { brushModel.brushOperation = terrain ? brushModel.lastTerrainOperation : .paint }
        brushModel.pointerTool = tool
        if !keepingPreview { hoverBrush(at: brushHoverPoint,surface: brushHoverSurface) }
    }

    package func beginStroke(_ ray: BlockRay) {
        guard !busy,brushModel.pointerTool != .select,preview == nil else { return }
        selectionModel.picking.cancel()
        cancelStroke()
        brushHoverWork.cancel(); brushHoverKey = nil; placement.hint = nil
        do {
            strokeTerrain = usesTerrainBrush ? try terrainSettings() : nil
        } catch { fail(error); return }
        stroke = BrushStroke(settings: brushSettings,height: height)
        strokeStates = [:]; strokeSurface = nil
        stroke?.limit = brushBounds
        strokeTool = brushModel.pointerTool; strokeReleased = false
        strokePreviewDirty = false
        brushModel.strokeActive = true
        enqueueStroke(ray)
    }

    package func sampleStroke(_ ray: BlockRay) {
        guard brushModel.strokeActive,!strokeReleased else { return }
        enqueueStroke(ray)
    }

    private func enqueueStroke(_ ray: BlockRay) {
        guard strokeSamples.append(ray) else {
            cancelStroke()
            fail(WorldError.invalid("The brush input queue is full; the stroke was cancelled without changing blocks"))
            return
        }
        strokePreviewDirty = strokePreviewDirty || strokePreviewWork.running || previewWork.running
        strokePreviewWork.cancel(); previewWork.cancel()
        guard !strokeInput.running else { return }
        strokeInput.start { [self] ticket in
            do {
                while strokeInput.accepts(ticket),let rays = strokeSamples.take() {
                    try await sampleStroke(rays,ticket: ticket)
                }
                guard strokeInput.accepts(ticket) else { return }
                updateStrokePreview()
            } catch is CancellationError {
            } catch {
                guard strokeInput.accepts(ticket) else { return }
                cancelStroke(); fail(error)
            }
        }
    }

    private func sampleStroke(_ rays: [BlockRay],ticket: OperationTicket) async throws {
        guard let current = stroke else { return }
        let document = document,bounds = brushBounds,mask = isolationMask
        var hits: [(BlockPosition,SurfacePlacement.Surface?,BrushEditInput)] = []
        for var ray in rays {
            try Task.checkCancellation()
            ray.stopsAtUnavailable = true
            if let mask {
                let visible = ray.visible
                ray.visible = { mask.contains($0) && (visible?($0) ?? true) }
            }
            ray.bounds = bounds
            let input = brushEditInput(for: strokeTool)
            ray.placementNames = input.placementNames
            let point: BlockPosition?
            var surface: SurfacePlacement.Surface?
            if input.targetsEntities {
                let target = try await ray.target { try await document.buildingColumn($0) }
                point = try input.point(from: target)
            } else if strokeTool == .paint,strokeTerrain == nil {
                let hit = try await ray.brushHit(placing: brushModel.placeBlocks,planeY: buildPlaneY,inside: bounds) { try await document.buildingColumn($0) }
                point = hit?.position; surface = hit?.placement
            } else { point = try await ray.pick { try await document.buildingColumn($0) } }
            guard strokeInput.accepts(ticket) else { return }
            if let point { hits.append((point,surface,input)) }
        }
        guard !hits.isEmpty else { return }
        let previousStates = strokeStates,previousSurface = strokeSurface,samples = hits
        let result = try await previewPool.runCancellable { check in
            var next = current,states = previousStates,surface = previousSurface,changed = false
            for (point,placement,input) in samples {
                try check()
                guard point != next.last || placement != surface else { continue }
                let repeated = point == next.last
                let additions = try next.append(point,check: check)
                changed = changed || !additions.isEmpty
                if input.place,!input.erase,input.material.mixture.isEmpty,let placement {
                    let base = try SurfacePlacement.state(input.material.identifier)
                    let state = try SurfacePlacement.state(input.material.identifier,on: placement)
                    if state != base || !states.isEmpty {
                        let touched = repeated ? Set(next.settings.offsets.map { point+$0 }).intersection(next.cells) : additions
                        for cell in touched where states[cell] != (state == base ? nil : state) {
                            states[cell] = state == base ? nil : state; changed = true
                        }
                    }
                }
                surface = placement
            }
            let outline = changed ? try BrushStrokeOutline.build(next.cells,check: check) : nil
            return (next,states,surface,outline,changed)
        }
        guard strokeInput.accepts(ticket) else { return }
        if let bounds,let painted = result.0.bounds,
           !bounds.contains(painted.lower) || !bounds.contains(painted.upper) {
            throw WorldError.invalid("Keep the brush inside the structure")
        }
        stroke = result.0; strokeStates = result.1; strokeSurface = result.2
        strokePreviewDirty = strokePreviewDirty || result.4
        if let outline = result.3 { terrainStrokeOutline = outline }
    }

    private func updateStrokePreview() {
        guard let stroke else { return }
        if let settings = strokeTerrain {
            let outline = terrainStrokeOutline
            statusModel.message = "\(settings.operation.rawValue) footprint · \(outline?.columns ?? 0) columns\(outline?.simplified == true ? " · bounds outline" : "") · Release to inspect"
            if strokeReleased { finishStrokePreview() }
            return
        }
        guard strokePreviewDirty else {
            if strokeReleased { finishStrokePreview() }
            return
        }
        strokePreviewDirty = false
        let generation = strokeInput.generation,overrides = strokeStates
        let input = brushEditInput(for: strokeTool),mask = isolationMask,limit = brushBounds
        strokePreviewWork.start { [self] ticket in
            do {
                let edit = try await prepareStrokePreview(stroke,overrides: overrides,input: input,limit: limit,mask: mask)
                guard strokePreviewWork.accepts(ticket),strokeInput.generation == generation,brushModel.strokeActive else { return }
                preview = edit.map { .edit($0,label: strokeTool == .erase ? "Erase stroke" : "Paint stroke",brush: true) }
                statusModel.message = "\(strokeTool == .erase ? "Erase" : "Paint") preview · \(edit?.cells?.count.formatted() ?? "0") blocks · Release to finish"
                if strokeReleased { finishStrokePreview() }
            } catch is CancellationError {
            } catch {
                guard strokePreviewWork.accepts(ticket),strokeInput.generation == generation else { return }
                cancelStroke(); fail(error)
            }
        }
    }

    package func releaseStroke(_ ray: BlockRay? = nil) {
        guard brushModel.strokeActive,!strokeReleased else { return }
        if let ray { sampleStroke(ray) }
        strokeReleased = true
        if !strokeInput.running,!strokePreviewWork.running { updateStrokePreview() }
    }

    package func cancelStroke() {
        cancelStructureStroke()
        guard brushModel.strokeActive || strokeInput.running || strokePreviewWork.running || terrainStrokeOutline != nil else { return }
        if terrainStrokeOutline != nil,preparing { operations.cancelPreparation() }
        strokeInput.cancel(); strokePreviewWork.cancel(); strokeSamples = BrushStrokeSamples()
        terrainStrokeOutline = nil
        stroke = nil; strokeStates = [:]; strokeSurface = nil; strokeTerrain = nil; brushModel.strokeActive = false; preview = nil
        statusModel.message = "Stroke cancelled"
    }

    package func waitForStroke() async {
        while strokeInput.running || strokePreviewWork.running {
            await strokeInput.wait(); await strokePreviewWork.wait()
        }
    }

    private func prepareStrokePreview(_ stroke: BrushStroke,overrides: [BlockPosition:BlockState],input: BrushEditInput,limit: BlockSelection?,mask: IsolationMask?) async throws -> RegionEdit? {
        guard let selection = stroke.bounds else { return nil }
        let edit: RegionEdit? = try await previewPool.runCancellable { check in
            let cells = mask.map { input.clipsToIsolation ? stroke.cells.filter($0.contains) : stroke.cells } ?? stroke.cells
            guard !cells.isEmpty else { return nil }
            return try input.edit(in: selection,cells: cells,overrides: overrides,allowed: {
                limit?.contains($0) != false && (!input.clipsToIsolation || mask?.contains($0) != false)
            },check: check)
        }
        guard let edit else { return nil }
        return try await completePaint(edit,input: input,limit: limit,mask: mask)
    }

    private func finishStrokePreview() {
        strokeSamples = BrushStrokeSamples()
        if let settings = strokeTerrain,let stroke {
            brushModel.strokeActive = false; self.stroke = nil; strokeTerrain = nil
            prepareTerrainStroke(stroke,settings: settings)
            return
        }
        brushModel.strokeActive = false; stroke = nil; strokeStates = [:]; strokeSurface = nil
        statusModel.message = preview == nil ? "No blocks under the brush" : "\(strokeTool == .erase ? "Erase" : "Paint") preview · Apply or Cancel"
        submitPreview(immediately: brushModel.applyImmediately)
    }

    package func proposeExtrude() {
        guard !busy,let selection else { return }
        let axis = transformAxis,distance = brushModel.extrudeDistance,shape = selectionModel.shape,cells = selectedCells,thickness = selectionModel.thickness
        prepareProposal("Extrude") { value,check in
            let filtered = try value.filtered(in: selection,shape: shape,cells: cells,thickness: thickness,check: check)
            let result = try filtered.extruded(axis: axis,distance: distance,check: check)
            var origin = SIMD3(selection.lower.x,selection.lower.y,selection.lower.z)
            origin[axis.index] += min(0,distance)
            let target = result.selection(at: BlockPosition(x: origin.x,y: origin.y,z: origin.z))
            try target.validateEdit()
            return .edit(RegionEdit(selection: target,state: BlockState.air,clipboard: result),label: "Extrude")
        }
    }

    package func selectSurface(above: Bool = false) {
        guard !busy,let selection else { return }
        prepareClipboard(above ? "Above surface" : "Surface") { value,check in
            let cells = try value.surfaceCells(in: selection,above: above,check: check)
            guard !cells.isEmpty else { throw WorldError.invalid(above ? "No empty cell above the surface fits inside the selection" : "The selection has no surface blocks") }
            return cells
        } receive: { cells in
            self.selectedCells = cells; self.preview = nil
            let count = cells.count.formatted()
            self.statusModel.message = above ? "Selected \(count) cells above the surface · Choose Fill to cover it" : "Selected \(count) surface blocks · Choose Fill or Erase"
        }
    }

    package func selectExposed() {
        guard !busy,let selection else { return }
        let low = selection.lower,high = selection.upper
        let grown = BlockSelection(BlockPosition(x: low.x-1,y: low.y-1,z: low.z-1),BlockPosition(x: high.x+1,y: high.y+1,z: high.z+1))
        let region = (try? grown.validateEdit()) == nil ? selection : grown,margin = region == grown ? SIMD3(1,1,1) : SIMD3<Int>.zero
        prepareClipboard("Exposed",region: region) { value,check in
            let cells = try value.exposedCells(in: selection,margin: margin,check: check)
            guard !cells.isEmpty else { throw WorldError.invalid("The selection has no blocks next to air") }
            return cells
        } receive: { cells in
            self.selectedCells = cells; self.preview = nil
            self.statusModel.message = "Selected \(cells.count.formatted()) blocks next to air · Choose Fill, Erase or Replace"
        }
    }
}
