import Voxel
import Meshing
import Formats
import WorldFiles
import WorldModel
import Foundation

package struct PlayerDraft: Sendable {
    package var source: PlayerData
    package var baseline: String
    package var text: String
    package var isDirty: Bool { text != baseline }

    package init(_ player: PlayerData) throws {
        source = player
        baseline = try SNBT.encode(player.player)
        text = baseline
    }
}

package struct PlayerCatalog: Sendable {
    package let files: FileCatalog<PlayerData>
    package let drafts: [String: PlayerDraft]

    package init(_ input: FileCatalog<PlayerData>) {
        var files = FileCatalog<PlayerData>(issues: input.issues)
        var drafts: [String: PlayerDraft] = [:]
        for player in input.items where drafts[player.id] == nil {
            do {
                drafts[player.id] = try PlayerDraft(player)
                files.items.append(player)
            } catch {
                files.issues.append(FileReadIssue(file: player.file,message: player.name+": "+error.localizedDescription))
            }
        }
        self.files = files
        self.drafts = drafts
    }
}
