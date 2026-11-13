import Analysis
import DataEditing
import Document
import Formats
import Foundation
import Meshing
import Minecraft
import Voxel
import WorldModel

extension EditingSession {
    package func terrainSettings() throws -> TerrainBrushSettings {
        let identifier = brushModel.terrainFill.trimmingCharacters(in: .whitespacesAndNewlines)
        return TerrainBrushSettings(
            operation: brushModel.brushOperation, amount: brushModel.terrainAmount, targetY: brushModel.terrainTargetY, levelMode: brushModel.terrainLevelMode,
            fill: identifier.isEmpty ? nil : try BlockCatalog.resolve(identifier), moveWithTerrain: brushModel.moveWithTerrain)
    }

    package func prepareTerrainStroke(_ stroke: BrushStroke, settings: TerrainBrushSettings) {
        guard let footprintBounds = stroke.bounds else { return }
        let minimum = documentBounds?.lower.y ?? height.minimum
        let maximum = documentBounds?.upper.y ?? height.maximum - 1
        let margin = settings.moveWithTerrain ? 16 : settings.operation == .smooth ? 1 : 0
        let region = BlockSelection(
            BlockPosition(
                x: max(documentBounds?.lower.x ?? WorldLimits.horizontal.lowerBound, footprintBounds.lower.x - margin), y: minimum,
                z: max(documentBounds?.lower.z ?? WorldLimits.horizontal.lowerBound, footprintBounds.lower.z - margin)),
            BlockPosition(
                x: min(documentBounds?.upper.x ?? WorldLimits.horizontal.upperBound, footprintBounds.upper.x + margin), y: maximum,
                z: min(documentBounds?.upper.z ?? WorldLimits.horizontal.upperBound, footprintBounds.upper.z + margin)))
        let footprint = terrainStrokeOutline?.footprint
        let guide = exportMaterials?.guide
        let catalog = exportMaterials?.blockCatalog
        let immediate = brushModel.applyImmediately
        let anchor = stroke.first
        do { try region.validateEdit() } catch {
            terrainStrokeOutline = nil
            fail(error)
            return
        }
        guard !busy else {
            terrainStrokeOutline = nil
            return
        }
        let files = files
        let label = "\(settings.operation.rawValue) terrain"
        statusModel.message =
            "Preparing \(settings.operation.rawValue.lowercased()) stroke · \(terrainStrokeOutline?.simplified == true ? "bounds outline" : "footprint") shows the requested area"
        operations.start(
            kind: .preparation, command: label, screen: structure == nil ? "World" : "Structure", revision: documentRevision,
            work: { document, id in
                let value = try await document.copy(region, id: id)
                return try await files.runCancellable { check in
                    let footprint = footprint ?? Set(stroke.cells.map { SIMD2($0.x, $0.z) })
                    return try TerrainBrush.build(
                        value, region: region, footprint: footprint, settings: settings, guide: guide, catalog: catalog?.get(), anchor: anchor, check: check)
                }
            }
        ) { [self] result in
            do {
                let result = try result.get()
                guard let value = result.value, let origin = result.origin else {
                    terrainStrokeOutline = nil
                    statusModel.message = "No terrain changed · \(result.summary)"
                    return
                }
                let proposal = EditProposal.edit(
                    RegionEdit(selection: value.selection(at: origin), pasting: value, patchingEntities: result.entityPatches),
                    label: label, brush: true)
                if !submit(proposal, immediately: immediate) || immediate { terrainStrokeOutline = nil }
                statusModel.message = "\(label) · \(result.summary)"
            } catch is CancellationError {
                gestureQueue.cancel()
                terrainStrokeOutline = nil
                statusModel.message = "Terrain stroke cancelled"
            } catch {
                gestureQueue.cancel()
                terrainStrokeOutline = nil
                fail(error, label, selection: region)
            }
        }
    }
}
