import Document
import Foundation
import Observation
import Voxel
import WorldModel

@Observable @MainActor package final class EditingGenerationModel {
    package struct Snapshot: Equatable {
        let generator: StructureGenerator
        let profile: GenerationProfile
        let seed: Int
        let previewID: UUID
        let summary: String
        let requestedGenerator: StructureGenerator
        let requestedProfile: GenerationProfile
        let requestedTerrainReach: Int
        let requestedSeed: Int
    }

    package var profile = GenerationProfile()
    package var domeTerrainReach = GenerationProfile().depth
    package var selectedGenerator = StructureGenerator.ground
    package var seed = 0
    package private(set) var generator: StructureGenerator?
    package private(set) var previewID: UUID?
    package private(set) var summary = ""
    private var preparedProfile: GenerationProfile?
    private var preparedSeed: Int?
    @ObservationIgnored var operationID: UUID?

    package init() {}

    package var isCurrent: Bool {
        guard generator == selectedGenerator, preparedSeed == seed, let preparedProfile,
            let prepared = try? preparedProfile.applicable(to: selectedGenerator),
            let requested = try? requestedProfile(for: selectedGenerator).applicable(to: selectedGenerator)
        else { return false }
        return prepared == requested
    }

    var snapshot: Snapshot? {
        guard let generator, let previewID, let profile = preparedProfile, let seed = preparedSeed else { return nil }
        return Snapshot(
            generator: generator, profile: profile, seed: seed, previewID: previewID, summary: summary,
            requestedGenerator: selectedGenerator, requestedProfile: self.profile, requestedTerrainReach: domeTerrainReach, requestedSeed: self.seed)
    }

    func restore(_ value: Snapshot) {
        presented(value.generator, profile: value.profile, seed: value.seed, id: value.previewID, summary: value.summary)
        profile = value.requestedProfile
        domeTerrainReach = value.requestedTerrainReach
        seed = value.requestedSeed
        selectedGenerator = value.requestedGenerator
    }

    func presented(_ generator: StructureGenerator, profile: GenerationProfile, seed: Int, id: UUID, summary: String) {
        selectedGenerator = generator
        self.generator = generator
        previewID = id
        self.summary = summary
        preparedProfile = profile
        preparedSeed = seed
    }

    func requestedProfile(for generator: StructureGenerator) -> GenerationProfile {
        var value = profile
        if generator == .dome { value.depth = domeTerrainReach }
        return value
    }
}

extension EditingSession {
    package var preparingGeneration: Bool { preparing && generationModel.operationID == operations.active?.id }
    package var hasGenerationPreview: Bool { preview != nil && generationModel.previewID == previewHistoryID }

    package func refreshGeneration() {
        guard hasGenerationPreview, !generationModel.isCurrent else { return }
        generateStructure(generationModel.selectedGenerator)
    }

    package func newGenerationVariation() {
        guard !busy, hasGenerationPreview else { return }
        generationModel.seed &+= 1
        refreshGeneration()
    }

    package func generateStructure(_ generator: StructureGenerator) {
        guard !busy, !fileBusy, !retired, selectedEntity == nil, virtualStructure == nil,
            preview == nil || hasGenerationPreview, let request = selectionRequest
        else { return }
        generationModel.selectedGenerator = generator
        let profile = generationModel.requestedProfile(for: generator)
        let seed = generationModel.seed
        let targetVersion = selectionModel.targetVersion
        let structureBounds = documentBounds
        let files = files
        prepareAction(generator.rawValue) { document, _ in
            try request.selection.validateEdit()
            let effectiveProfile = try profile.applicable(to: generator)
            let bounds = try StructureGeneration.contextBounds(for: request.selection.dimensions, profile: effectiveProfile)
            let region = BlockSelection(request.selection.lower + bounds.lower, request.selection.lower + bounds.upper)
            try region.validateRange()
            let contextRegion: BlockSelection
            if let bounds = structureBounds {
                contextRegion = BlockSelection(
                    BlockPosition(x: max(region.lower.x, bounds.lower.x), y: max(region.lower.y, bounds.lower.y), z: max(region.lower.z, bounds.lower.z)),
                    BlockPosition(x: min(region.upper.x, bounds.upper.x), y: min(region.upper.y, bounds.upper.y), z: min(region.upper.z, bounds.upper.z)))
            } else {
                contextRegion = region
            }
            try contextRegion.validateEdit()
            let source = try await document.readSelection(request)
            let layout = try await files.runCancellable { check in
                try StructureGeneration.prepare(source.value, profile: effectiveProfile, check: check)
            }
            let contextRequest = SelectionRequest(selection: contextRegion)
            let context = if request == contextRequest { source } else { try await document.readSelection(contextRequest) }
            let result = try await files.runCancellable { check in
                let environment = try layout.environment(
                    containing: context.value, at: contextRegion.lower - region.lower, exteriorIsAir: structureBounds != nil, check: check)
                return try layout.build(generator, seed: seed, environment: environment, check: check)
            }
            guard await document.matches(source.dependencies, in: request.selection),
                await document.matches(context.dependencies, in: contextRegion)
            else { throw CancellationError() }
            return result
        } receive: { [self] result in
            guard selectionModel.targetVersion == targetVersion, selectionRequest == request, virtualStructure == nil,
                seed == generationModel.seed, generator == generationModel.selectedGenerator,
                preview == nil || hasGenerationPreview,
                try profile.applicable(to: generator) == generationModel.requestedProfile(for: generator).applicable(to: generator)
            else { throw CancellationError() }
            let proposal = EditProposal.edit(result.edit(at: request.selection.lower), label: generator.rawValue)
            guard submit(proposal, immediately: false) else { return }
            generationModel.presented(generator, profile: profile, seed: seed, id: previewHistoryID, summary: result.summary)
            statusModel.message = generator.rawValue + " · " + result.summary + " · Apply or Cancel"
        }
        generationModel.operationID = operations.active?.id
    }
}
