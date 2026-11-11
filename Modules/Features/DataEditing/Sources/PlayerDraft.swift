import Formats
import Foundation
import WorldFiles
import WorldModel

package struct PlayerDraft: Sendable {
    package var source: PlayerData
    package var baseline: String
    package var text: String
    package var typeSource: NBT
    package var typeChanged = false
    package var incompleteSave = false
    package var isDirty: Bool { !text.utf8.elementsEqual(baseline.utf8) || typeChanged || incompleteSave }

    package init(_ player: PlayerData) throws {
        source = player
        baseline = try SNBT.encode(player.player)
        text = baseline
        typeSource = player.player
    }
}

package struct PlayerCatalog: Sendable {
    package let files: FileCatalog<PlayerData>
    package let profiles: [PlayerReference]
    package let drafts: [String: PlayerDraft]

    package init(_ input: FileCatalog<PlayerData>, profiles: [PlayerReference]? = nil) {
        var files = FileCatalog<PlayerData>(issues: input.issues)
        var drafts: [String: PlayerDraft] = [:]
        for player in input.items where drafts[player.id] == nil {
            do {
                drafts[player.id] = try PlayerDraft(player)
                files.items.append(player)
            } catch {
                files.issues.append(FileReadIssue(file: player.file, message: player.name + ": " + error.localizedDescription))
            }
        }
        self.files = files
        self.profiles = (profiles ?? files.items.map(PlayerReference.init)).map { reference in
            guard let player = drafts[reference.id]?.source else { return reference }
            return PlayerReference(
                id: reference.id, file: reference.file, world: reference.world, nested: reference.nested, cachedName: player.name, localID: reference.localID)
        }
        self.drafts = drafts
    }
}
