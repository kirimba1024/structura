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

package struct SelectionCompositionSnapshot: Sendable {
    package let request: SelectionRequest
    package let revision: UInt64
    package let virtualID: UUID?
    package let value: SelectionComposition
}

package struct SelectionAnalysisSnapshot: Sendable {
    package let request: SelectionRequest
    package let revision: UInt64
    package let composition: SelectionComposition
    package var virtualID: UUID? = nil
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

struct SelectionAnalysisInput: Equatable {
    let request: SelectionRequest
    let revision: UInt64
    let version: UInt64
    let virtualID: UUID?
    let materials: UUID?
    let fingerprint: Data?

    func sameContent(as other: Self?) -> Bool {
        guard let other else { return false }
        return request == other.request && revision == other.revision && version == other.version && virtualID == other.virtualID
            && fingerprint == other.fingerprint
    }
}

extension EditingSession {
    var analysisInput: SelectionAnalysisInput? {
        let request = virtualStructure.map { SelectionRequest(selection: $0.value.selection(at: .zero)) } ?? selectionRequest
        return request.map {
            SelectionAnalysisInput(
                request: $0, revision: virtualStructure == nil ? documentRevision : 0, version: selectionModel.targetVersion, virtualID: virtualStructure?.id,
                materials: exportMaterials?.identity, fingerprint: exportMaterials?.fingerprint)
        }
    }

    package func copyProtectedSpace(_ space: PlacementSpace) {
        prepareSelectionCopy(
            "Preparing " + space.rawValue,
            message: space.rawValue + " copied with explicit protected air. Paste to review before Apply, or export it."
        ) { source, check in
            try space.prepare(source, check: check)
        }
    }

    package func preparePlacementClipboard(trimOnly: Bool) {
        let message =
            trimOnly
            ? "Trimmed clipboard; choose a destination and Paste, or export it"
            : "Placement-ready clipboard: bedrock replaced with cobblestone, air included at door approaches. Paste to review before Apply, or export it."
        prepareSelectionCopy(trimOnly ? "Trimming" : "Preparing placement", message: message) { value, check in
            try trimOnly ? PlacementCleanup.trim(value, check: check) : PlacementCleanup.cleanup(value, check: check)
        }
    }

    private func prepareSelectionCopy(
        _ label: String, message: String,
        work: @escaping @Sendable (BlockClipboard, @Sendable () throws -> Void) throws -> TrimmedClipboard
    ) {
        guard !retired, !busy, preview == nil, let request = selectionRequest else { return }
        if let reason = selectionCaptureUnavailable {
            statusModel.showActionError(reason)
            return
        }
        clipboardWillCopy?()
        let ticket = beginClipboardRead()
        let files = files
        prepareAction(label, selection: request.selection) { document, id in
            let raw: BlockClipboard
            if request.isEntityTarget {
                raw = try await document.readSelection(request).value
            } else {
                raw = try await document.copy(request.selection, id: id)
            }
            return try await files.runCancellable { check in
                let captured =
                    try request.isEntityTarget
                    ? raw
                    : raw.filtered(in: request.selection, shape: request.shape, cells: request.cells, thickness: request.thickness, check: check)
                return try work(captured, check)
            }
        } receive: { [self] result in
            guard ticket == clipboardTicket else {
                statusModel.message = "The clipboard changed; its newer contents were kept"
                return
            }
            retainClipboard(result.value, origin: request.selection.lower + result.offset)
            clipboardCopied?(result.value)
            statusModel.message = message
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

    package func analyzeSelection(reportStatus: Bool = true, automatically: Bool = false) {
        guard !retired, !busy, !fileBusy, let input = analysisInput, currentAnalysis == nil else { return }
        if automatically, analysisAttempt == input { return }
        let request = input.request
        let virtual = virtualStructure
        let materials = exportMaterials
        let fingerprint = materials?.fingerprint
        analysisAttempt = input
        analysisFailure = nil
        analysisInProgress = true
        fileAction(
            "Analyzing selection…", kind: .preparation, updatesStatus: reportStatus, reportsFailure: reportStatus,
            completed: { [weak self] error in
                guard let self, self.analysisAttempt == input else { return }
                self.analysisInProgress = false
                self.analysisFailure = error is CancellationError ? nil : error?.localizedDescription
            }
        ) {
            guard !self.retired, !Task.isCancelled, input.sameContent(as: self.analysisInput) else { throw CancellationError() }
            var captured: CapturedSelection?
            let result: SelectionAnalysisSnapshot
            do {
                let capture: CapturedSelection
                if let virtual {
                    capture = CapturedSelection(revision: 0, value: virtual.value, dependencies: self.currentView.dependencies(in: request.dependencyBounds))
                } else {
                    capture = try await self.document.readSelection(request)
                }
                captured = capture
                let composition = try await self.files.runCancellable { check in try SelectionComposition(capture.value, check: check) }
                guard !self.retired, !Task.isCancelled, input.sameContent(as: self.analysisInput) else { throw CancellationError() }
                if virtual == nil, !(await self.document.matches(capture.dependencies, in: request.dependencyBounds)) { throw CancellationError() }
                self.selectionComposition = SelectionCompositionSnapshot(
                    request: request, revision: capture.revision, virtualID: virtual?.id, value: composition)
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
                        request: request, revision: capture.revision, composition: composition, virtualID: virtual?.id, materialsFingerprint: fingerprint,
                        summary: lines.joined(separator: "\n"), usedMaterials: ranked.prefix(24).map(\.key), analysis: analysis,
                        materials: ranked.map { SelectionMaterialAmount(id: $0.key, count: $0.value) })
                }
            } catch {
                guard !self.retired, !Task.isCancelled, self.analysisInput == input else { throw CancellationError() }
                if virtual == nil, let captured, !(await self.document.matches(captured.dependencies, in: request.dependencyBounds)) {
                    throw CancellationError()
                }
                throw error
            }
            guard !self.retired, !Task.isCancelled, input.sameContent(as: self.analysisInput), self.exportMaterials?.fingerprint == result.materialsFingerprint
            else { throw CancellationError() }
            if virtual == nil, let captured, !(await self.document.matches(captured.dependencies, in: request.dependencyBounds)) { throw CancellationError() }
            self.selectionAnalysis = result
            if reportStatus { self.statusModel.fileMessage = "Analysis complete; enclosed air spaces use six face neighbors" }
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
