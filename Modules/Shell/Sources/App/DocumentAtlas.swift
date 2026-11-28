import Atlas
import Foundation
import Maps
import MapsCore
import Meshing
import WorldModel

extension DocumentSession {
    var atlasShown: Bool {
        if case .atlas = destination { return true }
        return false
    }
    var atlasDisabledReason: String? {
        guard canNavigateWorkspace, !isLocalWorkspace, !workshop.isJigsawRoom, atlasWorld != nil else {
            return "World atlas is available in saved Java worlds"
        }
        guard client != nil else { return "Choose a Minecraft client in Resources before opening World atlas" }
        guard editing?.busy == false, editing?.fileBusy == false else { return "Wait for the current edit or file operation to finish" }
        return nil
    }

    func openAtlas(cache: URL? = nil, executable: URL? = nil) {
        let retained = cache == nil && executable == nil
        guard atlasDisabledReason == nil, let world = atlasWorld, let client,
            let executable = executable ?? Bundle.main.executableURL
        else { return }
        if case .atlas = destination {
            atlas.resume()
            return
        }
        guard
            let base = cache
                ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("Structura/WorldAtlas", isDirectory: true)
        else {
            issues.report("A cache folder for World atlas is unavailable", code: "atlas.preparation")
            return
        }
        atlasReturn = destination
        lastMapWasAtlas = true
        lightingShown = false
        showWorkspace(.atlas, preservingPreview: true)
        atlas.issue = { [weak self] in self?.issues.report($0, code: "atlas.preparation") }
        if retained, atlas.reopen(world: world, client: client, packs: resourcePacks) { return }
        atlas.open(WorldAtlasRequest(world: world, client: client, packs: resourcePacks, cache: base, interactive: true), executable: executable)
    }

    func selectLocalMap(_ mode: MapMode) {
        lastMapWasAtlas = false
        if atlasShown {
            atlas.pause()
            atlasReturn = nil
            showWorkspace(.map(nil), preservingPreview: true)
        }
        maps.chooseMode(mode)
    }

    func closeAtlas(toScene: Bool = true) {
        guard case .atlas = destination else { return }
        atlas.pause()
        maps.cancelPicking()
        let target = toScene ? WorkspaceDestination.scene : atlasReturn ?? .scene
        if case .map = target { lastMapWasAtlas = false }
        atlasReturn = nil
        showWorkspace(target, preservingPreview: true)
    }

    func goToAtlasPoint(_ pointer: SIMD2<Double>) {
        guard case .atlas = destination else { return }
        guard let point = atlas.point(at: pointer) else {
            maps.cancelPicking()
            atlas.pointFailure = atlas.canNavigate ? "No saved terrain is indexed at this coordinate" : "Saved areas are still being located"
            return
        }
        atlas.pointFailure = nil
        let revision = workspaceRevision
        let source = atlasWorld
        _ = maps.resolvePoint(point, projection: .top) { [weak self] result in
            guard let self, case .atlas = destination, workspaceRevision == revision, atlasWorld == source else { return }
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
