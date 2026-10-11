import PixelUI
import DataEditing
import DataUI
import Diagnostics
import Analysis
import Document
import Voxel
import Meshing
import MapsCore
import Minecraft
import Formats
import WorldFiles
import WorldModel
import AppKit
import Foundation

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
        guard let request = selectionRequest else { return }
        let materials = exportMaterials
        fileAction("Analyzing selection…",kind: .preparation) {
            let capture = try await self.document.readSelection(request)
            let analysis = try await self.files.runCancellable { check in
                let value = capture.value
                return try SelectionAnalysis.report(value,colors: materials?.paletteColors(value.palette) ?? [:],guide: materials?.guide,check: check)
            }
            guard !self.retired,!Task.isCancelled else { throw CancellationError() }
            let spatial = analysis.spatial
            var totals: [String: Int] = [:]
            for (identity,count) in spatial.materials {
                let name = identity.split(separator: "[").first.map(String.init) ?? identity
                let state = BlockState(name: name,properties: [:])
                if !state.isAir && !state.isOmitted { totals[name,default: 0] += count }
            }
            let ranked = totals.sorted { ($1.value,$0.key) < ($0.value,$1.key) }
            self.materialModel.usedMaterials = ranked.prefix(24).map(\.key)
            let materials = ranked.prefix(6).map { "\($0.key.minecraftPath) \($0.value.formatted())" }
            let lines = [analysis.structure.summary,
                "\(spatial.occupiedCells.formatted()) occupied blocks · \(spatial.connectedComponents.formatted()) parts joined by faces · \(spatial.enclosedAirVolumes.count.formatted()) enclosed air spaces · \(spatial.entityRoots) creatures · \(spatial.placement.enclosedOmittedVolumes.count) omitted pockets · \(spatial.placement.omittedDoorApproaches.count) missing door approaches"]
                + (materials.isEmpty ? [] : ["Most used: "+materials.joined(separator: " · ")])
                + analysis.structure.warnings.map { "Warning: "+$0 }
            self.materialModel.analysisSummary = lines.joined(separator: "\n")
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

    package func exportModel() {
        guard !busy,!retired else { return }
        if let virtual = virtualStructure,let materials = exportMaterials {
            FormatSavePanel.begin(dialogs: dialogs,name: selectionFileName,formats: SaveFormat.models,memory: .model,preferences: preferences,message: "Saves the virtual structure as a 3D model.") { [weak self] file in
                self?.fileAction("Exporting virtual model…") {
                    _ = try await self?.files.run { try ModelExport.write(virtual.value,materials: materials,to: file,strict: false,replacing: true) }
                }
            }
            return
        }
        guard let request = selectionRequest else { return }
        guard let materials = exportMaterials else { statusModel.fileMessage = "3D export needs Minecraft textures; choose a client in Resources"; return }
        Task { [self] in
            await selectionModel.information.wait()
            guard selectionRequest == request,!retired else { return }
            FormatSavePanel.begin(dialogs: dialogs,name: selectionFileName,formats: SaveFormat.models,memory: .model,preferences: preferences,
                              message: "Saves how the selected blocks look. Minecraft data such as chest contents stays in structure formats.") { [weak self] file in
            guard let self else { return }
            self.fileAction("Exporting 3D model…") {
                let capture = try await self.document.readSelection(request)
                let result = try await self.files.run {
                    try ModelExport.write(capture.value,materials: materials,to: file,strict: false,replacing: true)
                }
                self.statusModel.fileMessage = (["Exported \(file.lastPathComponent)"]+result.warnings).joined(separator: " · ")
            }
        }
        }
    }
}
