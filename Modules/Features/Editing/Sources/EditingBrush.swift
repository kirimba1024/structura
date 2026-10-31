import Analysis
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
        brushModel.strokeActive = true
        enqueueStroke(ray,ordered: true)
    }

    package func sampleStroke(_ ray: BlockRay) {
        guard brushModel.strokeActive,!strokeReleased else { return }
        enqueueStroke(ray)
    }

    private func enqueueStroke(_ ray: BlockRay,ordered: Bool = false) {
        strokeInput.send(ray,ordered: ordered) { [self] ray,_,ticket in
            do {
                let document = document
                var ray = ray
                ray.stopsAtUnavailable = true
                if let mask = isolationMask {
                    let visible = ray.visible
                    ray.visible = { mask.contains($0) && (visible?($0) ?? true) }
                }
                let bounds = brushBounds
                ray.bounds = bounds
                let point: BlockPosition?
                var surface: SurfacePlacement.Surface?
                let input = brushEditInput(for: strokeTool)
                ray.placementNames = input.placementNames
                if input.targetsEntities {
                    let target = try await ray.target { try await document.buildingColumn($0) }
                    point = try input.point(from: target)
                } else {
                    if strokeTool == .paint,strokeTerrain == nil {
                        let hit = try await ray.brushHit(placing: brushModel.placeBlocks,planeY: buildPlaneY,inside: bounds) { try await document.buildingColumn($0) }
                        point = hit?.position; surface = hit?.placement
                    } else { point = try await ray.pick { try await document.buildingColumn($0) } }
                }
                guard strokeInput.accepts(ticket),let point,let current = stroke else { return }
                guard point != current.last || surface != strokeSurface else { return }
                let terrain = strokeTerrain != nil
                let (sampled,outline) = try await previewPool.runCancellable { check in
                    var next = current
                    try next.append(point,check: check)
                    let outline = terrain && next.cells.count != current.cells.count ? try BrushStrokeOutline.build(next.cells,check: check) : nil
                    return (next,outline)
                }
                guard strokeInput.accepts(ticket) else { return }
                if let bounds,let painted = sampled.bounds,
                   !bounds.contains(painted.lower) || !bounds.contains(painted.upper) {
                    throw WorldError.invalid("Keep the brush inside the structure")
                }
                var statesChanged = false
                if input.place,!input.erase,input.material.mixture.isEmpty,let surface {
                    let base = try SurfacePlacement.state(input.material.identifier)
                    let state = try SurfacePlacement.state(input.material.identifier,on: surface)
                    if state != base || !strokeStates.isEmpty {
                        let touched = point == current.last
                            ? Set(current.settings.offsets.map { point+$0 }).intersection(sampled.cells)
                            : sampled.cells.subtracting(current.cells)
                        for cell in touched where strokeStates[cell] != (state == base ? nil : state) {
                            strokeStates[cell] = state == base ? nil : state; statesChanged = true
                        }
                    }
                }
                stroke = sampled; strokeSurface = surface
                if let outline { terrainStrokeOutline = outline }
                if sampled.cells.count != current.cells.count || statesChanged {
                    let edit = try await prepareStrokePreview()
                    guard strokeInput.accepts(ticket) else { return }
                    preview = edit.map { .edit($0,label: strokeTool == .erase ? "Erase stroke" : "Paint stroke",brush: true) }
                    if strokeTerrain == nil {
                        statusModel.message = "\(strokeTool == .erase ? "Erase" : "Paint") preview · \(edit?.cells?.count.formatted() ?? "0") blocks · Release to finish"
                    }
                }
            } catch is CancellationError {
            } catch {
                guard strokeInput.accepts(ticket) else { return }
                cancelStroke(); fail(error)
            }
        } finished: { [self] _ in
            if strokeReleased { finishStrokePreview() }
        }
    }

    package func releaseStroke(_ ray: BlockRay? = nil) {
        guard brushModel.strokeActive,!strokeReleased else { return }
        if let ray { sampleStroke(ray) }
        strokeReleased = true
        if !strokeInput.running { finishStrokePreview() }
    }

    package func cancelStroke() {
        cancelStructureStroke()
        guard brushModel.strokeActive || strokeInput.running || terrainStrokeOutline != nil else { return }
        if terrainStrokeOutline != nil,preparing { operations.cancelPreparation() }
        strokeInput.cancel()
        terrainStrokeOutline = nil
        stroke = nil; strokeStates = [:]; strokeSurface = nil; strokeTerrain = nil; brushModel.strokeActive = false; preview = nil
        statusModel.message = "Stroke cancelled"
    }

    package func waitForStroke() async { await strokeInput.waitUntilIdle() }

    private func prepareStrokePreview() async throws -> RegionEdit? {
        guard let stroke,let selection = stroke.bounds else { return nil }
        if let settings = strokeTerrain {
            let outline = terrainStrokeOutline
            statusModel.message = "\(settings.operation.rawValue) footprint · \(outline?.columns ?? 0) columns\(outline?.simplified == true ? " · bounds outline" : "") · Release to inspect"
            return nil
        }
        let input = brushEditInput(for: strokeTool),overrides = strokeStates,mask = isolationMask,limit = brushBounds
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
