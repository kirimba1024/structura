import Concurrency
import Document
import Meshing
import Voxel
import WorldModel
import Foundation
import Formats

package struct BrushHoverKey: Equatable {
    let point: BlockPosition
    let state: BlockState
    let settings: BrushSettings
    let bounds: BlockSelection?
    let filter: String
    let mixture: String
    let seed: Int
    let gradient: String
    let erase: Bool
    let place: Bool
    let revision: UInt64
}

extension EditingSession {
    package func hoverBrush(at point: BlockPosition?) {
        brushHoverPoint = point
        guard !retired,!busy,preview == nil,!brushModel.strokeActive,!isStamping,!usesTerrainBrush,
              brushModel.pointerTool != .select,let point,
              let state = try? BlockCatalog.resolve(materialModel.blockIdentifier) else {
            brushHoverWork.cancel()
            if brushHoverKey != nil { brushHoverKey = nil; if !isStamping { placement.hint = nil } }
            return
        }
        let erase = brushModel.pointerTool == .erase
        let key = BrushHoverKey(point: point,state: state,settings: brushSettings,bounds: brushBounds,filter: materialModel.filterExpression,
            mixture: materialModel.mixture,seed: materialModel.mixtureSeed,gradient: materialModel.gradient,erase: erase,place: brushModel.placeBlocks,revision: currentView.revision)
        guard key != brushHoverKey else { return }
        brushHoverKey = key
        let height = height,pool = previewPool,mask = isolationMask
        brushHoverWork.start(coalescing: true) { [self] ticket in
            do {
                let edit = try await pool.runCancellable { check in
                    var stroke = BrushStroke(settings: key.settings,height: height)
                    stroke.limit = key.bounds
                    try stroke.append(key.point,check: check)
                    guard let bounds = stroke.bounds else { return nil as RegionEdit? }
                    let cells = mask.map { erase || !key.place ? stroke.cells.filter($0.contains) : stroke.cells } ?? stroke.cells
                    guard !cells.isEmpty else { return nil }
                    return try RegionEdit(selection: bounds,state: erase ? .air : key.state,predicate: BlockExpression.predicate(key.filter),
                        pattern: erase ? nil : BlockExpression.pattern(key.mixture,seed: UInt64(bitPattern: Int64(key.seed)),gradient: BlockAxis(rawValue: key.gradient)),
                        cells: cells,expandsStructure: !erase && key.place)
                }
                guard brushHoverWork.accepts(ticket),brushHoverKey == key,preview == nil,!brushModel.strokeActive,!isStamping else { return }
                placement.hint = edit.map { .edit($0,label: erase ? "Erase preview" : "Paint preview",brush: true) }
            } catch is CancellationError {}
            catch { if brushHoverWork.accepts(ticket),brushHoverKey == key { placement.hint = nil; previewDetail = error.localizedDescription } }
        }
    }
}
