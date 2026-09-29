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
        fileAction("Analyzing selection…") {
            let value = try await self.document.copy(selection,id: UUID()),files = self.files
            let colors = self.exportMaterials?.paletteColors(value.palette) ?? [:]
            let report = try await files.run { try SpatialAnalysis.report(value,colors: colors) }
            var totals: [String: Int] = [:]
            for (identity,count) in report.materials {
                let name = identity.split(separator: "[").first.map(String.init) ?? identity
                let state = BlockState(name: name,properties: [:])
                if !state.isAir && !state.isOmitted { totals[name,default: 0] += count }
            }
            let ranked = totals.sorted { ($1.value,$0.key) < ($0.value,$1.key) }
            self.usedMaterials = ranked.prefix(24).map(\.key)
            let materials = ranked.prefix(6).map { "\($0.key.replacingOccurrences(of: "minecraft:",with: "")) \($0.value.formatted())" }
            self.analysisSummary = "\(report.occupiedCells.formatted()) occupied blocks · \(report.connectedComponents.formatted()) connected parts · \(report.enclosedAirVolumes.count.formatted()) enclosed air spaces · \(report.entityRoots) creatures · \(report.placement.enclosedOmittedVolumes.count) omitted pockets · \(report.placement.omittedDoorApproaches.count) missing door approaches"
                + (materials.isEmpty ? "" : "\nMost used: "+materials.joined(separator: " · "))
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

    func exportAssets() {
        guard let selection,let materials = exportMaterials else { return }
        let panel = NSSavePanel(); panel.nameFieldStringValue = "Selection assets"
        panel.message = "Create a folder with USDZ, textured OBJ, GLB and USD, geometry STL, PNG/WebP views, vector plans, renders and metrics. VOX is included when approximate export is enabled. Minecraft document data stays in your source."
        let strict = !approximateExport
        panel.begin { [weak self] response in
            guard response == .OK,let destination = panel.url,let self else { return }
            self.fileAction("Exporting selection assets…") {
                let value = try await self.document.copy(selection,id: UUID()),files = self.files
                try await files.run { try NativeExport.package(value,materials: materials,to: destination,strict: strict,set: .complete) }
                self.reportFile("Assets exported to \(destination.lastPathComponent)")
            }
        }
    }
}
