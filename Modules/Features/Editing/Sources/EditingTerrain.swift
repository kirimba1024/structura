import Analysis
import PixelUI
import DataEditing
import DataUI
import Diagnostics
import Document
import Voxel
import Meshing
import MapsCore
import Minecraft
import Formats
import WorldModel
import Foundation

extension EditingSession {
    package func terrainSettings() throws -> TerrainBrushSettings {
        let identifier = brushModel.terrainFill.trimmingCharacters(in: .whitespacesAndNewlines)
        return TerrainBrushSettings(operation: brushModel.brushOperation,amount: brushModel.terrainAmount,targetY: brushModel.terrainTargetY,levelMode: brushModel.terrainLevelMode,
            fill: identifier.isEmpty ? nil : try BlockCatalog.resolve(identifier),moveWithTerrain: brushModel.moveWithTerrain)
    }

    package func prepareTerrainStroke(_ stroke: BrushStroke,settings: TerrainBrushSettings) {
        guard let footprintBounds = stroke.bounds else { return }
        let minimum = documentBounds?.lower.y ?? height.minimum,maximum = documentBounds?.upper.y ?? height.maximum-1
        let margin = settings.moveWithTerrain ? 16 : settings.operation == .smooth ? 1 : 0
        let region = BlockSelection(BlockPosition(x: max(documentBounds?.lower.x ?? WorldLimits.horizontal.lowerBound,footprintBounds.lower.x-margin),y: minimum,z: max(documentBounds?.lower.z ?? WorldLimits.horizontal.lowerBound,footprintBounds.lower.z-margin)),
            BlockPosition(x: min(documentBounds?.upper.x ?? WorldLimits.horizontal.upperBound,footprintBounds.upper.x+margin),y: maximum,z: min(documentBounds?.upper.z ?? WorldLimits.horizontal.upperBound,footprintBounds.upper.z+margin)))
        let footprint = Set(stroke.cells.map { SIMD2($0.x,$0.z) }),guide = exportMaterials?.guide,immediate = brushModel.applyImmediately
        do { try region.validateEdit() }
        catch { fail(error); return }
        prepareClipboard("Preparing \(settings.operation.rawValue.lowercased()) stroke",region: region) { value,check in
            try TerrainBrush.build(value,region: region,footprint: footprint,settings: settings,guide: guide,check: check)
        } receive: { result in
            guard let value = result.value,let origin = result.origin else { self.statusModel.message = "No terrain changed · \(result.summary)"; return }
            let label = "\(settings.operation.rawValue) terrain"
            let proposal = EditProposal.edit(RegionEdit(selection: value.selection(at: origin),state: BlockState.air,clipboard: value,entityPatches: result.entityPatches),label: label,brush: true)
            self.submit(proposal,immediately: immediate)
            self.statusModel.message = "\(label) · \(result.summary)"
        }
    }
}
