import Foundation

extension EditingSession {
    func beginStroke(_ ray: BlockRay) {
        guard !busy,pointerTool != .select,preview == nil else { return }
        cancelStroke()
        stroke = BrushStroke(radius: brushRadius,round: roundBrush)
        strokeTool = pointerTool; strokeReleased = false
        strokeActive = true
        sampleStroke(ray)
    }

    func sampleStroke(_ ray: BlockRay) {
        guard strokeActive,!strokeReleased else { return }
        pendingRay = ray
        guard strokeTask == nil else { return }
        let ticket = strokeTicket
        strokeTask = Task {
            defer { if ticket == strokeTicket { strokeTask = nil } }
            do {
                while let ray = pendingRay,ticket == strokeTicket {
                    pendingRay = nil
                    let document = document
                    let point = try await ray.pick { try await document.column($0) }
                    guard ticket == strokeTicket,!Task.isCancelled else { return }
                    if let point,let current = stroke {
                        let sampled = try await previewPool.run { var next = current; try next.append(point); return next }
                        guard ticket == strokeTicket,!Task.isCancelled else { return }
                        stroke = sampled
                        if let bounds = await document.bounds,let painted = stroke?.bounds,
                           !bounds.contains(painted.lower) || !bounds.contains(painted.upper) {
                            throw WorldError.invalid("Keep the brush inside the structure")
                        }
                        updateStrokePreview()
                    }
                }
                if strokeReleased { finishStrokePreview() }
            } catch is CancellationError {
            } catch { cancelStroke(); fail(error) }
        }
    }

    func releaseStroke() {
        guard strokeActive else { return }
        strokeReleased = true
        if strokeTask == nil { finishStrokePreview() }
    }

    func cancelStroke() {
        guard strokeActive || strokeTask != nil else { return }
        strokeTicket += 1; strokeTask?.cancel(); strokeTask = nil; pendingRay = nil
        stroke = nil; strokeActive = false; preview = nil
        message = "Stroke cancelled"
    }

    private func updateStrokePreview() {
        guard let stroke,let selection = stroke.bounds else { return }
        do {
            let chosen = blockIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            let state = strokeTool == .erase ? BlockFill.air : chosen.isEmpty ? Self.materials[materialIndex].1 : try BlockCatalog.resolve(chosen)
            preview = try FillPreview(selection: selection,state: state,cells: stroke.cells,predicate: BlockPredicate.parse(filterExpression),
                pattern: strokeTool == .erase ? nil : BlockPattern.parse(mixture,seed: UInt64(bitPattern: Int64(mixtureSeed)),gradient: BlockAxis(rawValue: gradient)),actionLabel: strokeTool == .erase ? "Erase stroke" : "Paint stroke")
            message = "\(strokeTool == .erase ? "Erase" : "Paint") preview · \(stroke.cells.count.formatted()) blocks · Release to finish"
        } catch { cancelStroke(); fail(error) }
    }

    private func finishStrokePreview() {
        strokeActive = false; stroke = nil; pendingRay = nil
        message = preview == nil ? "No blocks under the brush" : "\(strokeTool == .erase ? "Erase" : "Paint") preview · Apply or Cancel"
    }

    func proposeExtrude() {
        guard !busy,let selection else { return }
        let axis = transformAxis,distance = extrudeDistance,shape = shape,cells = selectedCells,thickness = thickness
        prepareClipboard("Extrude") { value in
            let filtered = try value.filtered(in: selection,shape: shape,cells: cells,thickness: thickness)
            let result = try filtered.extruded(axis: axis,distance: distance)
            var origin = SIMD3(selection.lower.x,selection.lower.y,selection.lower.z)
            origin[axis.index] += min(0,distance)
            let target = result.selection(at: BlockPosition(x: origin.x,y: origin.y,z: origin.z))
            try target.validateEdit()
            return FillPreview(selection: target,state: BlockFill.air,clipboard: result,actionLabel: "Extrude")
        }
    }

    func selectSurface(above: Bool = false) {
        guard !busy,let selection else { return }
        prepareClipboard(above ? "Above surface" : "Surface") { value in
            let cells = value.surfaceCells(in: selection,above: above)
            guard !cells.isEmpty else { throw WorldError.invalid(above ? "No empty cell above the surface fits inside the selection" : "The selection has no surface blocks") }
            return FillPreview(selection: selection,state: BlockFill.air,cells: cells)
        } receive: { proposal in
            self.selectedCells = proposal.cells; self.preview = nil
            let count = proposal.cells?.count.formatted() ?? "0"
            self.message = above ? "Selected \(count) cells above the surface · Choose Fill to cover it" : "Selected \(count) surface blocks · Choose Fill or Erase"
        }
    }

    func selectExposed() {
        guard !busy,let selection else { return }
        let low = selection.lower,high = selection.upper
        let grown = BlockSelection(BlockPosition(x: low.x-1,y: low.y-1,z: low.z-1),BlockPosition(x: high.x+1,y: high.y+1,z: high.z+1))
        let region = (try? grown.validateEdit()) == nil ? selection : grown,margin = region == grown ? SIMD3(1,1,1) : SIMD3<Int>.zero
        prepareClipboard("Exposed",region: region) { value in
            let cells = value.exposedCells(in: selection,margin: margin)
            guard !cells.isEmpty else { throw WorldError.invalid("The selection has no blocks next to air") }
            return FillPreview(selection: selection,state: BlockFill.air,cells: cells)
        } receive: { proposal in
            self.selectedCells = proposal.cells; self.preview = nil
            self.message = "Selected \(proposal.cells?.count.formatted() ?? "0") blocks next to air · Choose Fill, Erase or Replace"
        }
    }
}
