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

    init(_ files: FileCatalog<PlayerData>) throws {
        self.files = files
        drafts = try Dictionary(uniqueKeysWithValues: files.items.map { ($0.id,try PlayerDraft($0)) })
    }
}
