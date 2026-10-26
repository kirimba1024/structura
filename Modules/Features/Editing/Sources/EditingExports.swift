import DataEditing
import Diagnostics
import Analysis
import Document
import Voxel
import Meshing
import Minecraft
import Formats
import WorldFiles
import WorldModel
import Foundation

package struct SelectionAnalysisSnapshot: Sendable {
    package let request: SelectionRequest
    package let revision: UInt64
    let materialsFingerprint: Data?
    package let summary: String
    package let usedMaterials: [String]
}

extension EditingSession {
    package func preparePlacementClipboard(trimOnly: Bool) {
        prepareClipboard(trimOnly ? "Trimming" : "Preparing placement") { value,check in
            let result = try trimOnly ? PlacementCleanup.trim(value,check: check) : PlacementCleanup.cleanup(value,check: check)
            return result.value
        } receive: { clipboard in
            self.retainClipboard(clipboard)
            self.statusModel.message = trimOnly
                ? "Trimmed clipboard; choose a destination and Paste, or export it"
                : "Placement-ready clipboard: bedrock replaced with cobblestone, air included at door approaches. Paste to review before Apply, or export it."
        }
    }

    package func growStructure() {
        guard let selection else { return }
        acceptProposal(.growStructure(selection))
    }

    package func createColumns() {
        guard let selection else { return }
        acceptProposal(.createColumns(selection))
    }

    package func proposePreparation(largest: Bool) {
        guard let selection else { return }
        prepareProposal(largest ? "Keeping largest part" : "Preparing placement") { source,check in
            var result = try largest ? PlacementAnalysis.largestComponent(source,check: check) : PlacementAnalysis.prepare(source,check: check)
            result.entities = nil
            return .edit(RegionEdit(selection: selection,state: BlockState.air,clipboard: result),label: largest ? "Keep largest part" : "Prepare placement")
        }
    }

    package func filterSmallParts() {
        guard let selection else { return }
        prepareProposal("Removing small parts") { value,check in
            var result = try ComponentFilter.keeping(value,minimum: 8,check: check)
            result.entities = nil
            return .edit(RegionEdit(selection: selection,state: BlockState.air,clipboard: result),label: "Remove parts smaller than 8 blocks")
        }
    }

    package func analyzeSelection() {
        guard !retired,let request = selectionRequest,currentAnalysis == nil else { return }
        let materials = exportMaterials,version = selectionModel.targetVersion
        let fingerprint = materials?.fingerprint
        fileAction("Analyzing selection…",kind: .preparation) {
            guard !self.retired,!Task.isCancelled,self.selectionModel.targetVersion == version,self.selectionRequest == request else { throw CancellationError() }
            let capture = try await self.document.readSelection(request)
            let result = try await self.files.runCancellable { check in
                let value = capture.value
                let analysis = try SelectionAnalysis.report(value,colors: materials?.paletteColors(value.palette) ?? [:],guide: materials?.guide,check: check)
                let spatial = analysis.spatial
                var totals: [String: Int] = [:]
                for (identity,count) in spatial.materials {
                    let name = identity.split(separator: "[").first.map(String.init) ?? identity
                    let state = BlockState(name: name,properties: [:])
                    if !state.isAir && !state.isOmitted { totals[name,default: 0] += count }
                }
                let ranked = totals.sorted { ($1.value,$0.key) < ($0.value,$1.key) }
                let names = ranked.prefix(6).map { "\($0.key.minecraftPath) \($0.value.formatted())" }
                let lines = [analysis.structure.summary,
                    "\(spatial.occupiedCells.formatted()) occupied blocks · \(spatial.connectedComponents.formatted()) parts joined by faces · \(spatial.enclosedAirVolumes.count.formatted()) enclosed air spaces · \(spatial.entityRoots) creatures · \(spatial.placement.enclosedOmittedVolumes.count) omitted pockets · \(spatial.placement.omittedDoorApproaches.count) missing door approaches"]
                    + (names.isEmpty ? [] : ["Most used: "+names.joined(separator: " · ")])
                    + analysis.structure.warnings.map { "Warning: "+$0 }
                return SelectionAnalysisSnapshot(request: request,revision: capture.revision,materialsFingerprint: fingerprint,
                    summary: lines.joined(separator: "\n"),usedMaterials: ranked.prefix(24).map(\.key))
            }
            guard await self.document.matches(capture.dependencies,in: request.selection),!self.retired,!Task.isCancelled,
                  self.selectionModel.targetVersion == version,self.selectionRequest == request,self.documentRevision == capture.revision,
                  self.exportMaterials?.fingerprint == result.materialsFingerprint else { throw CancellationError() }
            self.selectionAnalysis = result
            self.statusModel.fileMessage = "Analysis complete; enclosed air spaces use six face neighbors"
        }
    }

    package func proposeMorphology(dilate: Bool) {
        guard let selection else { return }
        let radius = materialModel.morphologyRadius,chosen = materialModel.blockIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        prepareClipboard("Preparing shape") { value,check in
            var replacement = try SpatialAnalysis.morphology(value,radius: radius,dilate: dilate,material: BlockCatalog.resolve(chosen),check: check)
            replacement.entities = nil
            return EditProposal.edit(RegionEdit(selection: selection,state: BlockState.air,clipboard: replacement),label: dilate ? "Expand shape" : "Shrink shape")
        } receive: { proposal in
            self.acceptProposal(proposal)
            self.statusModel.fileMessage = "Shape ready; Apply accepts it as one Undo action"
        }
    }

}
