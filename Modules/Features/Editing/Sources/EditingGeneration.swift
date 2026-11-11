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
    }

    package var profile = GenerationProfile()
    package var seed = 0
    package private(set) var generator: StructureGenerator?
    package private(set) var previewID: UUID?
    package private(set) var summary = ""
    private var preparedProfile: GenerationProfile?
    private var preparedSeed: Int?
    @ObservationIgnored var operationID: UUID?

    package init() {}

    package var isCurrent: Bool { preparedProfile == profile && preparedSeed == seed }

    var snapshot: Snapshot? {
        guard let generator, let previewID, let profile = preparedProfile, let seed = preparedSeed else { return nil }
        return Snapshot(generator: generator, profile: profile, seed: seed, previewID: previewID, summary: summary)
    }

    func restore(_ value: Snapshot) {
        profile = value.profile
        seed = value.seed
        presented(value.generator, profile: value.profile, seed: value.seed, id: value.previewID, summary: value.summary)
    }

    func presented(_ generator: StructureGenerator, profile: GenerationProfile, seed: Int, id: UUID, summary: String) {
        self.generator = generator
        previewID = id
        self.summary = summary
        preparedProfile = profile
        preparedSeed = seed
    }
}

extension EditingSession {
    package var preparingGeneration: Bool { preparing && generationModel.operationID == operations.active?.id }
    package var hasGenerationPreview: Bool { preview != nil && generationModel.previewID == previewHistoryID }

    package func refreshGeneration() {
        guard hasGenerationPreview, !generationModel.isCurrent, let generator = generationModel.generator else { return }
        generateStructure(generator)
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
        let profile = generationModel.profile
        let seed = generationModel.seed
        let targetVersion = selectionModel.targetVersion
        let structureBounds = documentBounds
        let files = files
        prepareAction(generator.rawValue) { document, _ in
            let source = try await document.readSelection(request)
            let layout = try await files.runCancellable { check in try StructureGeneration.prepare(source.value, profile: profile, check: check) }
            let region = BlockSelection(request.selection.lower + layout.bounds.lower, request.selection.lower + layout.bounds.upper)
            try region.validateEdit()
            let contextRegion: BlockSelection
            if let bounds = structureBounds {
                contextRegion = BlockSelection(
                    BlockPosition(x: max(region.lower.x, bounds.lower.x), y: max(region.lower.y, bounds.lower.y), z: max(region.lower.z, bounds.lower.z)),
                    BlockPosition(x: min(region.upper.x, bounds.upper.x), y: min(region.upper.y, bounds.upper.y), z: min(region.upper.z, bounds.upper.z)))
            } else {
                contextRegion = region
            }
            let context = try await document.readSelection(SelectionRequest(selection: contextRegion))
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
            guard selectionModel.targetVersion == targetVersion, selectionRequest == request, virtualStructure == nil, profile == generationModel.profile,
                seed == generationModel.seed,
                preview == nil || hasGenerationPreview
            else { throw CancellationError() }
            let proposal = EditProposal.edit(result.edit(at: request.selection.lower), label: generator.rawValue)
            guard submit(proposal, immediately: false) else { return }
            generationModel.presented(generator, profile: profile, seed: seed, id: previewHistoryID, summary: result.summary)
            statusModel.message = generator.rawValue + " · " + result.summary + " · Apply or Cancel"
        }
        generationModel.operationID = operations.active?.id
    }
}
