import Atlas
import Foundation
import WorldModel

extension DocumentSession {
    var atlasDisabledReason: String? {
        guard canNavigateWorkspace, !isLocalWorkspace, !workshop.isJigsawRoom, atlasWorld != nil else {
            return "World atlas is available in saved Java worlds"
        }
        guard client != nil else { return "Choose a Minecraft client in Resources before opening World atlas" }
        guard editing?.busy == false, editing?.fileBusy == false else { return "Wait for the current edit or file operation to finish" }
        return nil
    }

    func openAtlas(cache: URL? = nil, executable: URL? = nil) {
        guard atlasDisabledReason == nil, let world = atlasWorld, let client,
            let executable = executable ?? Bundle.main.executableURL
        else { return }
        if case .atlas = destination { return }
        guard
            let base = cache
                ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("Structura/WorldAtlas", isDirectory: true)
        else {
            issues.report("A cache folder for World atlas is unavailable", code: "atlas.preparation")
            return
        }
        atlasReturn = destination
        lightingShown = false
        showWorkspace(.atlas)
        atlas.issue = { [weak self] in self?.issues.report($0, code: "atlas.preparation") }
        atlas.open(WorldAtlasRequest(world: world, client: client, packs: resourcePacks, cache: base), executable: executable)
    }

    func closeAtlas(toScene: Bool = false) {
        guard case .atlas = destination else { return }
        atlas.cancel()
        maps.cancelPicking()
        let target = toScene ? WorkspaceDestination.scene(lastSceneTool) : atlasReturn ?? .scene(lastSceneTool)
        atlasReturn = nil
        showWorkspace(target)
    }

    func goToAtlasPoint(_ pointer: SIMD2<Double>) {
        guard case .atlas = destination, let point = atlas.surface(at: pointer) else {
            atlas.pointFailure = "Choose verified saved terrain before moving the camera"
            return
        }
        atlas.pointFailure = nil
        let revision = workspaceRevision
        let source = atlasWorld
        _ = maps.resolvePoint(point, projection: .top) { [weak self] result in
            guard let self, case .atlas = destination, workspaceRevision == revision, atlasWorld == source, atlas.canNavigate else { return }
            switch result {
            case .success(let point):
                guard let point else {
                    atlas.pointFailure = "No saved surface is available at this coordinate"
                    return
                }
                closeAtlas(toScene: true)
                moveCamera(to: point.vector + SIMD3(0.5, 2, 0.5))
                focusScene?()
            case .failure(let error):
                atlas.pointFailure = error.localizedDescription
                issues.report(error.localizedDescription, code: "atlas.navigation")
            }
        }
    }
}
