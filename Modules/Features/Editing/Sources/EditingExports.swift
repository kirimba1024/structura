import Analysis
import DataEditing
import Diagnostics
import Document
import Formats
import Foundation
import Meshing
import Minecraft
import Voxel
import WorldFiles
import WorldModel

package struct SelectionAnalysisSnapshot: Sendable {
    package let request: SelectionRequest
    package let revision: UInt64
    let materialsFingerprint: Data?
    package let summary: String
    package let usedMaterials: [String]
    package let analysis: SelectionAnalysisSummary
    package let materials: [SelectionMaterialAmount]
}

package struct SelectionMaterialAmount: Identifiable, Sendable {
    package let id: String
    package let count: Int
}

extension EditingSession {
    package func copyProtectedSpace(_ space: PlacementSpace) {
        guard let selection else { return }
        clipboardWillCopy?()
        prepareClipboard("Preparing " + space.rawValue) { source, check in
            try space.prepare(source, check: check)
        } receive: { result in
            self.retainClipboard(result.value, origin: selection.lower + result.offset)
            self.clipboardCopied?(result.value)
            self.statusModel.message = space.rawValue + " copied with explicit protected air. Paste to review before Apply, or export it."
        }
    }

    package func preparePlacementClipboard(trimOnly: Bool) {
        clipboardWillCopy?()
        prepareClipboard(trimOnly ? "Trimming" : "Preparing placement") { value, check in
            let result = try trimOnly ? PlacementCleanup.trim(value, check: check) : PlacementCleanup.cleanup(value, check: check)
            return result.value
        } receive: { clipboard in
            self.retainClipboard(clipboard)
            self.clipboardCopied?(clipboard)
            self.statusModel.message =
                trimOnly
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
        prepareProposal(largest ? "Keeping largest part" : "Preparing placement") { source, check in
            var result = try largest ? PlacementAnalysis.largestComponent(source, check: check) : PlacementCleanup.prepare(source, check: check)
            result.entities = nil
            return .edit(RegionEdit(selection: selection, pasting: result), label: largest ? "Keep largest part" : "Prepare placement")
        }
    }

    package func filterSmallParts() {
        guard let selection else { return }
        prepareProposal("Removing small parts") { value, check in
            var result = try ComponentFilter.keeping(value, minimum: 8, check: check)
            result.entities = nil
            return .edit(RegionEdit(selection: selection, pasting: result), label: "Remove parts smaller than 8 blocks")
        }
    }

    package func analyzeSelection() {
        guard !retired, let request = selectionRequest, currentAnalysis == nil else { return }
        let materials = exportMaterials
        let version = selectionModel.targetVersion
        let fingerprint = materials?.fingerprint
        fileAction("Analyzing selection…", kind: .preparation) {
            guard !self.retired, !Task.isCancelled, self.selectionModel.targetVersion == version, self.selectionRequest == request else {
                throw CancellationError()
            }
            let capture = try await self.document.readSelection(request)
            let result: SelectionAnalysisSnapshot
            do {
                result = try await self.files.runCancellable { check in
                    let value = capture.value
                    let analysis = try SelectionAnalysis.summary(
                        value, guide: materials?.guide, catalog: materials?.blockCatalog ?? BlockCatalog.shared, check: check)
                    let totals = analysis.structure.materials.filter { !BlockState(name: $0.key, properties: [:]).isOmitted }
                    let ranked = totals.sorted { ($1.value, $0.key) < ($0.value, $1.key) }
                    let names = ranked.prefix(6).map { "\($0.key.minecraftPath) \($0.value.formatted())" }
                    let lines =
                        [
                            analysis.structure.summary,
                            "\(analysis.structure.occupiedCells.formatted()) occupied blocks · \(analysis.connectedComponents.formatted()) parts joined by faces · \(analysis.enclosedAirSpaces.formatted()) enclosed air spaces · \(analysis.entityRoots) creatures · \(analysis.placement.enclosedOmittedVolumes.count) omitted pockets · \(analysis.placement.omittedDoorApproaches.count) missing door approaches",
                        ]
                        + (names.isEmpty ? [] : ["Most used: " + names.joined(separator: " · ")])
                        + analysis.structure.warnings.map { "Warning: " + $0 }
                    return SelectionAnalysisSnapshot(
                        request: request, revision: capture.revision, materialsFingerprint: fingerprint,
                        summary: lines.joined(separator: "\n"), usedMaterials: ranked.prefix(24).map(\.key), analysis: analysis,
                        materials: ranked.map { SelectionMaterialAmount(id: $0.key, count: $0.value) })
                }
            } catch {
                guard await self.document.matches(capture.dependencies, in: request.dependencyBounds), !self.retired, !Task.isCancelled,
                    self.selectionModel.targetVersion == version, self.selectionRequest == request, self.documentRevision == capture.revision,
                    self.exportMaterials?.identity == materials?.identity
                else { throw CancellationError() }
                throw error
            }
            guard await self.document.matches(capture.dependencies, in: request.dependencyBounds), !self.retired, !Task.isCancelled,
                self.selectionModel.targetVersion == version, self.selectionRequest == request, self.documentRevision == capture.revision,
                self.exportMaterials?.fingerprint == result.materialsFingerprint
            else { throw CancellationError() }
            self.selectionAnalysis = result
            self.statusModel.fileMessage = "Analysis complete; enclosed air spaces use six face neighbors"
        }
    }

    package func proposeMorphology(dilate: Bool) {
        guard let selection, selectedEntity == nil, selectedGroup == nil else { return }
        let radius = groundModel.morphologyRadius
        let chosen = groundModel.shapeMaterial.trimmingCharacters(in: .whitespacesAndNewlines)
        prepareClipboard("Preparing shape") { value, check in
            var replacement = try SpatialAnalysis.morphology(
                value, radius: radius, dilate: dilate, material: dilate ? BlockCatalog.resolve(chosen) : .air, check: check)
            replacement.entities = nil
            return EditProposal.edit(
                RegionEdit(selection: selection, pasting: replacement), label: dilate ? "Expand shape" : "Shrink shape")
        } receive: { proposal in
            self.acceptProposal(proposal)
            self.statusModel.fileMessage = "Shape ready; Apply accepts it as one Undo action"
        }
    }

}
