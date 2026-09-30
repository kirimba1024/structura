import AppKit
import Foundation

extension EditingSession {
    func preparePlacementClipboard(trimOnly: Bool) {
        prepareClipboard(trimOnly ? "Trimming" : "Preparing placement") { value in
            let result = try trimOnly ? PlacementCleanup.trim(value) : PlacementCleanup.cleanup(value)
            return FillPreview(selection: result.value.selection(at: result.offset),state: BlockFill.air,clipboard: result.value)
        } receive: { proposal in
            self.retainClipboard(proposal.clipboard)
            self.message = "Prepared clipboard; choose a destination and Paste, or export it"
        }
    }

    func growStructure() {
        guard let selection else { return }
        acceptProposal(FillPreview(selection: selection,state: BlockFill.air,growStructure: true,actionLabel: "Grow structure to selection"))
    }

    func createColumns() {
        guard let selection else { return }
        acceptProposal(FillPreview(selection: selection,state: BlockFill.air,createColumns: true,actionLabel: "Create empty columns"))
    }

    func proposePreparation(largest: Bool) {
        guard let selection else { return }
        prepareClipboard(largest ? "Keeping largest part" : "Preparing placement") { source in
            var result = try largest ? PlacementAnalysis.largestComponent(source) : PlacementAnalysis.prepare(source)
            result.entities = nil
            return FillPreview(selection: selection,state: BlockFill.air,clipboard: result,actionLabel: largest ? "Keep largest part" : "Prepare placement")
        }
    }

    func filterSmallParts() {
        guard let selection else { return }
        prepareClipboard("Removing small parts") { value in
            var result = try ComponentFilter.keeping(value,minimum: 8)
            result.entities = nil
            return FillPreview(selection: selection,state: BlockFill.air,clipboard: result,actionLabel: "Remove parts smaller than 8 blocks")
        }
    }

    func analyzeSelection() {
        guard let selection else { return }
        let shape = shape,cells = selectedCells,materials = exportMaterials,thickness = thickness
        fileAction("Analyzing selection…") {
            let raw = try await self.document.copy(selection,id: UUID())
            let analysis = try await self.files.run {
                let value = try raw.filtered(in: selection,shape: shape,cells: cells,thickness: thickness)
                return try SelectionAnalysis.report(value,colors: materials?.paletteColors(value.palette) ?? [:])
            }
            let spatial = analysis.spatial
            var totals: [String: Int] = [:]
            for (identity,count) in spatial.materials {
                let name = identity.split(separator: "[").first.map(String.init) ?? identity
                let state = BlockState(name: name,properties: [:])
                if !state.isAir && !state.isOmitted { totals[name,default: 0] += count }
            }
            let ranked = totals.sorted { ($1.value,$0.key) < ($0.value,$1.key) }
            self.usedMaterials = ranked.prefix(24).map(\.key)
            let materials = ranked.prefix(6).map { "\($0.key.replacingOccurrences(of: "minecraft:",with: "")) \($0.value.formatted())" }
            let lines = [analysis.structure.summary,
                "\(spatial.occupiedCells.formatted()) occupied blocks · \(spatial.connectedComponents.formatted()) connected parts · \(spatial.enclosedAirVolumes.count.formatted()) enclosed air spaces · \(spatial.entityRoots) creatures · \(spatial.placement.enclosedOmittedVolumes.count) omitted pockets · \(spatial.placement.omittedDoorApproaches.count) missing door approaches"]
                + (materials.isEmpty ? [] : ["Most used: "+materials.joined(separator: " · ")])
                + analysis.structure.warnings.map { "Warning: "+$0 }
            self.analysisSummary = lines.joined(separator: "\n")
            self.reportFile("Analysis complete; six face neighbors, air spaces bounded by the selection")
        }
    }

    func proposeMorphology(dilate: Bool) {
        guard let selection else { return }
        let radius = morphologyRadius,identifier = blockIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let chosen = identifier.isEmpty ? Self.materials[materialIndex].1.identifier : identifier
        fileAction("Preparing shape…") {
            let revision = await self.document.status().revision
            let value = try await self.document.copy(selection,id: UUID()),files = self.files
            var replacement = try await files.run {
                try SpatialAnalysis.morphology(value,radius: radius,dilate: dilate,material: BlockCatalog.resolve(chosen))
            }
            replacement.entities = nil
            guard await self.document.status().revision == revision else { throw WorldError.invalid("The selection changed while preparing; prepare the shape again") }
            self.acceptProposal(FillPreview(selection: selection,state: BlockFill.air,clipboard: replacement,actionLabel: dilate ? "Expand shape" : "Shrink shape"))
            self.reportFile("Shape ready; Apply accepts it as one Undo action")
        }
    }

    func exportModel() {
        guard !busy,let selection else { return }
        guard let materials = exportMaterials else { reportFile("3D export needs Minecraft textures; choose a client in Resources"); return }
        let shape = shape,cells = selectedCells,thickness = thickness
        FormatSavePanel.begin(name: "Selection",formats: SaveFormat.models,memory: "modelFormat",
                              message: "Saves how the selected blocks look. Minecraft data such as chest contents stays in structure formats.") { [weak self] file in
            guard let self else { return }
            self.fileAction("Exporting 3D model…") {
                let raw = try await self.document.copy(selection,id: UUID())
                let result = try await self.files.run {
                    try ModelExport.write(raw.filtered(in: selection,shape: shape,cells: cells,thickness: thickness),materials: materials,to: file,strict: false,replacing: true)
                }
                self.reportFile((["Exported \(file.lastPathComponent)"]+result.warnings).joined(separator: " · "))
            }
        }
    }
}
