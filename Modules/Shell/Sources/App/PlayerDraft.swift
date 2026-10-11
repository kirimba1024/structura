import Voxel
import Meshing
import Formats
import WorldFiles
import WorldModel
import Foundation

struct PlayerDraft: Sendable {
    var source: PlayerData
    var baseline: String
    var text: String
    var isDirty: Bool { text != baseline }

    init(_ player: PlayerData) throws {
        source = player
        baseline = try SNBT.encode(player.player)
        text = baseline
    }
}

struct PlayerCatalog: Sendable {
    let files: FileCatalog<PlayerData>
    let drafts: [String: PlayerDraft]

    init(_ input: FileCatalog<PlayerData>) {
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
